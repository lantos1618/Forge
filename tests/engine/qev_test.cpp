#include "cad/qev.hpp"
#include <cmath>
#include <iostream>
#include <limits>
#include <numbers>
#include <source_location>
#include <stdexcept>

namespace {
using namespace cad;
using qev::Valve;

constexpr auto failed="Unexpected quick exhaust valve measurement";
constexpr auto badInput="Accepted invalid quick exhaust valve input";
constexpr auto passed="QEV passed: flow regimes, mass, energy, forces, lip, exhaust, reversal, convergence and switching";
constexpr double bar=1e5, mm=1e-3, ms=1e-3, airR=287.05, temperature=293.15;
constexpr double gammaAir=1.4, cp=airR*gammaAir/(gammaAir-1);
constexpr double pi=std::numbers::pi;
constexpr double step=0.1*ms, lift=2*mm, stroke=30*mm;
constexpr double roundoff=2e-12, derivativeTolerance=1e-6;
constexpr double nanValue=std::numeric_limits<double>::quiet_NaN();
constexpr chamber::Spec pilot{20*mm,9*mm,bar,bar,gammaAir,temperature};
constexpr chamber::Spec cylinder{16*mm,20*mm,bar,bar,gammaAir,temperature};
constexpr qev::Spec ports{
    .pilot=0,.cylinder=1,.supply=3*bar,.inletBore=3.175*mm,.ventBore=3.175*mm,.exhaustBore=10*mm,
    .maxLipGap=0.5*mm,.lipStiffness=20000,.discharge=0.7,.deadVolume=2e-6
};
constexpr double area(double d) { return pi*d*d/4; }
constexpr double pilotArea=area(pilot.bore), ramArea=area(cylinder.bore);
constexpr double seatArea=area(ports.exhaustBore), annulus=pilotArea-seatArea;

void check(bool ok,std::source_location where=std::source_location::current()) {
    if (ok) return;
    std::cerr<<where.function_name()<<" line "<<where.line()<<'\n';
    throw std::runtime_error(failed);
}
void near(double actual,double expected,double tolerance=roundoff,
          std::source_location where=std::source_location::current()) {
    if (std::abs(actual-expected)<=tolerance*std::abs(expected)) return;
    std::cerr<<actual<<" vs "<<expected<<'\n';
    check(false,where);
}
template<class F> void rejects(F f) {
    try { f(); } catch (const std::invalid_argument&) { return; }
    throw std::runtime_error(badInput);
}
double energy(const Valve &v) {
    return (v.pilot.pressure*v.pilot.volume+v.cylinder.pressure*v.cylinder.volume)/(gammaAir-1);
}
void advance(Valve &v,double x,double y,double dt,bool supply) {
    const double before=v.pilotMass, downstream=v.cylinderMass;
    v.advance(x,y,dt,supply);
    near(v.pilotMass,before+dt*(v.inletFlow-v.ventFlow-v.transferFlow));
    near(v.cylinderMass,downstream+dt*(v.transferFlow-v.exhaustFlow));
    near(v.pilot.pressure*v.pilot.volume,airR*v.pilotMass*v.pilot.temperature);
    near(v.cylinder.pressure*v.cylinder.volume,airR*v.cylinderMass*v.cylinder.temperature);
    check(v.pilotMass>0 && v.cylinderMass>0 && v.pilot.pressure>0 && v.cylinder.pressure>0);
    check(v.transferFlow>=0 && v.lipGap>=0 && v.lipGap<=ports.maxLipGap);
    check(supply ? v.ventFlow==0 : v.inletFlow==0);
}

double sonicFlux(double p,double t) {
    const double exponent=(gammaAir+1)/(2*(gammaAir-1));
    return p*std::sqrt(gammaAir/(airR*t))*std::pow(2/(gammaAir+1),exponent);
}
void orifices() {
    Valve v{ports,pilot,cylinder};
    advance(v,0,0,0,true);
    const double choked=ports.discharge*area(ports.inletBore)*sonicFlux(ports.supply,temperature);
    near(v.inletFlow,choked);
    check(v.transferFlow==0 && v.lipGap==0 && v.exhaustFlow==0);
    auto gas=pilot;
    gas.pressure=1.5*bar;
    v=Valve{ports,gas,cylinder};
    advance(v,0,0,0,true);
    near(v.inletFlow,choked);
    near(v.lipGap,ports.maxLipGap);

    gas.pressure=2.75*bar;
    v=Valve{ports,gas,cylinder};
    advance(v,0,0,0,true);
    const double ratio=gas.pressure/ports.supply;
    const double subsonic=std::sqrt(2*gammaAir/((gammaAir-1)*airR*temperature)*
        (std::pow(ratio,2/gammaAir)-std::pow(ratio,(1+gammaAir)/gammaAir)));
    near(v.inletFlow,ports.discharge*area(ports.inletBore)*ports.supply*subsonic);
    check(v.inletFlow<choked);

    gas.pressure=1.1*bar;
    v=Valve{ports,gas,cylinder};
    near(v.lipGap,(gas.pressure-bar)*annulus/ports.lipStiffness);
    check(v.transferFlow>0);
    gas.pressure=4*bar;
    v=Valve{ports,gas,cylinder};
    advance(v,0,0,step,true);
    check(v.inletFlow<0);
    gas.pressure=bar/2;
    v=Valve{ports,gas,cylinder};
    advance(v,-lift,stroke,0,false);
    // Both are below ambient, but the expanded cylinder is lower still.
    check(v.ventFlow<0 && v.exhaustFlow<0 && v.transferFlow>0);
    const double old=energy(v);
    advance(v,-lift,stroke,step,false);
    near(energy(v),old-step*cp*temperature*(v.ventFlow+v.exhaustFlow));
}

void chargeAndVent() {
    Valve v{ports,pilot,cylinder};
    near(v.cylinder.volume,ramArea*cylinder.initialLength+ports.deadVolume);
    check(v.pilot.force==0 && v.cylinder.force==0);
    const double initial=energy(v), mass=v.pilotMass+v.cylinderMass;
    advance(v,0,0,step,true);
    check(v.pilot.force>0 && v.cylinder.force>0 && v.transferFlow>0 && v.exhaustFlow==0);
    constexpr double chargeTime=30*ms, fillTolerance=1e-4;
    advance(v,0,0,chargeTime,true);
    near(energy(v),initial+cp*temperature*(v.pilotMass+v.cylinderMass-mass));
    near(v.cylinder.pressure,ports.supply,fillTolerance);
    near(v.pilot.pressure,ports.supply,fillTolerance);
    near(v.pilot.force,(v.pilot.pressure-bar)*seatArea+(v.pilot.pressure-v.cylinder.pressure)*annulus);
    near(v.cylinder.force,(v.cylinder.pressure-bar)*ramArea);

    // The pilot vents first. The downstream gas stays trapped until the
    // pilot force changes sign and the mechanism actually lifts the seat.
    const double trapped=v.cylinderMass, pressure=v.pilot.pressure, before=v.pilotMass;
    advance(v,0,0,5*step,false);
    check(v.ventFlow>0 && !v.transferFlow && !v.exhaustFlow && !v.lipGap);
    check(v.cylinderMass==trapped && v.pilot.force<0);
    near(v.pilot.pressure/pressure,std::pow(v.pilotMass/before,gammaAir));
    for (double opening:{lift/2,lift,2*lift}) {
        auto probe=v;
        advance(probe,-opening,0,0,false);
        const double curtain=std::min(seatArea,pi*ports.exhaustBore*opening);
        near(probe.exhaustFlow,ports.discharge*curtain*sonicFlux(probe.cylinder.pressure,probe.cylinder.temperature));
    }
    advance(v,-lift,0,step,false);
    check(v.exhaustFlow>v.ventFlow && v.cylinderMass<trapped);
    constexpr double settle=12*ms;
    advance(v,-lift,0,settle,false);
    near(v.cylinder.pressure,bar);
    near(v.pilot.pressure,bar);
    advance(v,-lift,0,settle,false);
    check(!v.ventFlow && !v.transferFlow && !v.exhaustFlow);
}

void volumeWork() {
    Valve v{ports,pilot,cylinder};
    const auto start=v;
    advance(v,-lift,stroke,0,false);
    near(v.pilot.volume,start.pilot.volume-pilotArea*lift);
    near(v.cylinder.volume,start.cylinder.volume+ramArea*stroke+annulus*lift);
    near(v.pilot.pressure,bar*std::pow(start.pilot.volume/v.pilot.volume,gammaAir));
    near(v.cylinder.pressure,bar*std::pow(start.cylinder.volume/v.cylinder.volume,gammaAir));
    // Net gas force equals minus the energy gradient including ambient work.
    constexpr double delta=1e-8;
    auto potential=[&](double x,double y) {
        auto perturbed=v;
        advance(perturbed,x,y,0,false);
        return energy(perturbed)+bar*(perturbed.pilot.volume+perturbed.cylinder.volume);
    };
    near(v.pilot.force,(potential(-lift-delta,stroke)-potential(-lift+delta,stroke))/(2*delta),derivativeTolerance);
    near(v.cylinder.force,(potential(-lift,stroke-delta)-potential(-lift,stroke+delta))/(2*delta),derivativeTolerance);
    advance(v,0,0,0,false);
    near(energy(v),energy(start));
}

void convergence() {
    // During early charging the inlet remains choked and the lip opens
    // continuously. Halving the step should quarter the pressure error.
    constexpr double duration=ms, expectedRatio=4, ratioTolerance=0.15, coarseTolerance=0.005;
    constexpr int intervals=128;
    auto charge=[](int count) {
        Valve v{ports,pilot,cylinder};
        for (int i=0;i<count;++i) advance(v,0,0,duration/count,true);
        return v.pilot.pressure;
    };
    const double a=charge(intervals), b=charge(intervals*2), c=charge(intervals*4);
    near((a-b)/(b-c),expectedRatio,ratioTolerance);
    near(charge(1),c,coarseTolerance);
}

void cycling() {
    constexpr int steps=400, switchSteps=27;
    constexpr double pilotPhase=0.17, ramPhase=0.08;
    auto input=ports;
    for (double supply:{3*bar,60*bar,300*bar}) {
        input.supply=supply;
        Valve v{input,pilot,cylinder};
        for (int i=0;i<steps;++i) {
            const double x=-lift*(1-std::cos(pilotPhase*i))/2;
            const double y=stroke*(1-std::cos(ramPhase*i))/2;
            advance(v,x,y,step,(i/switchSteps)%2==0);
        }
    }
}

void invalid() {
    using qev::Spec;
    for (auto field:{&Spec::supply,&Spec::inletBore,&Spec::ventBore,&Spec::exhaustBore,
                     &Spec::maxLipGap,&Spec::lipStiffness,&Spec::discharge,&Spec::deadVolume}) {
        for (double x:{-1.,nanValue}) {
            auto s=ports;
            s.*field=x;
            rejects([&]{ (void)Valve{s,pilot,cylinder}; });
        }
    }
    auto s=ports;
    s.exhaustBore=pilot.bore;
    rejects([&]{ (void)Valve{s,pilot,cylinder}; });
    s=ports;
    s.cylinder=s.pilot;
    rejects([&]{ (void)Valve{s,pilot,cylinder}; });
    s=ports;
    s.discharge=2;
    rejects([&]{ (void)Valve{s,pilot,cylinder}; });
    auto gas=cylinder;
    gas.gamma=1.6;
    rejects([&]{ (void)Valve{ports,pilot,gas}; });
    gas=cylinder;
    gas.backPressure=2*bar;
    rejects([&]{ (void)Valve{ports,pilot,gas}; });
    gas=cylinder;
    gas.heatJ=1;
    gas.heatDuration=step;
    rejects([&]{ (void)Valve{ports,pilot,gas}; });
    Valve v{ports,pilot,cylinder};
    rejects([&]{ v.advance(-pilot.initialLength,0,step,false); });
    rejects([&]{ v.advance(0,-cylinder.initialLength,step,false); });
    rejects([&]{ v.advance(0,0,-step,false); });
    rejects([&]{ v.advance(0,0,std::numeric_limits<double>::denorm_min(),false); });
    rejects([&]{ v.advance(nanValue,0,step,false); });
    rejects([&]{ v.advance(0,nanValue,step,false); });
    rejects([&]{ v.advance(0,0,nanValue,false); });
    check(v.pilot.pressure==bar && v.cylinder.pressure==bar);
}
} // namespace

int main() {
    orifices();
    chargeAndVent();
    volumeWork();
    convergence();
    cycling();
    invalid();
    std::cout<<passed<<'\n';
}
