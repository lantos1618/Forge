#include "cad/air_solver.hpp"
#include "cad/exhaust.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <iostream>
#include <source_location>
#include <stdexcept>
#include <vector>

namespace {
using namespace cad;
using air::Domain;
constexpr auto failed="Unexpected free-air measurement";
constexpr auto passed="Air passed: quiescence, rotated outlet, signed mass and energy, wall impulse and release";
constexpr unsigned width=7, depth=7, plane=width*width, count=plane*depth;
constexpr unsigned centre=plane/2, axial=2, divider=2, propagationSteps=12;
constexpr BodyId casing=0, plate=1;
constexpr double mm=1e-3, spacing=mm, volume=spacing*spacing*spacing, bore=2.5*mm;
constexpr double bar=1e5, airR=287.05, temperature=293.15, gammaAir=1.4;
constexpr double density=bar/(airR*temperature), enthalpy=airR*temperature*gammaAir/(gammaAir-1);
constexpr double pulseMass=0.1*density*volume, pulseSpeed=200;
constexpr qev::Flux pulse{pulseMass,pulseMass*enthalpy,pulseMass*pulseSpeed};
constexpr qev::Flux withdrawal{-pulseMass,-pulseMass*enthalpy,0};
constexpr chamber::Spec chamberGas{bore,depth*spacing,bar,bar,gammaAir,temperature};
constexpr air::Outlet outlet{{7*mm,-11*mm,5*mm},{2,-2,1},spacing,width,depth};
constexpr Vec3 direction=outlet.axis/3;
constexpr double inletOffset=1.5*spacing, roundoff=2e-12, floatTolerance=2e-7;
constexpr double portRadius=3.5*mm, stemRadius=1.2*mm, head=5*mm, openArea=18*mm*mm;
constexpr double chargeVolume=20.e-6, chargePressure=3*bar, chargeK=700, interval=50.e-6;
constexpr double chargeMass=chargeVolume*chargePressure/(airR*chargeK);
constexpr double chargeEnergy=chargePressure*chargeVolume/(gammaAir-1);
constexpr double probeTolerance=1.e-7, reversalInterval=5.e-6, afterPulse=1.e-3;
enum Channel : unsigned { pressure, vx, vy, vz, rho, stride };

void check(bool ok,std::source_location where=std::source_location::current()) {
    if (ok) return;
    std::cerr<<where.function_name()<<" line "<<where.line()<<'\n';
    throw std::runtime_error(failed);
}
void near(double actual,double expected,double tolerance=roundoff,
          std::source_location where=std::source_location::current()) {
    check(std::abs(actual-expected)<=tolerance*std::abs(expected),where);
}
constexpr unsigned cell(unsigned z) { return centre+plane*z; }

struct Geometry {
    std::vector<BodyId> solid;
    std::vector<std::array<BodyId,3>> blocked;
    explicit Geometry(BodyId fill=air::fluid)
        :solid(count,fill),blocked(count,{air::fluid,air::fluid,air::fluid}) {}
};

// Reconstruct energy from the published float field, independently of
// the double-precision mass ledger. Fixed walls do no work.
double energy(const air::State& state) {
    double total=0;
    for (unsigned i=0;i<count;++i) {
        const auto f=state.field.data()+stride*i;
        const Vec3 velocity{f[vx],f[vy],f[vz]};
        total+=f[pressure]/(gammaAir-1)+0.5*f[rho]*dot(velocity,velocity);
    }
    return total*volume;
}

void restAndOrientation() {
    Domain air{outlet,bore,chamberGas};
    Geometry g;
    air.geometry(g.solid,g.blocked);
    air.begin();
    const auto& grid=air.state.grid;
    check(norm(grid.axes[axial]-direction)<roundoff);
    check(norm(cross(grid.axes[0],grid.axes[1])-direction)<roundoff);
    check(norm(air.center(centre)-(outlet.origin-direction*inletOffset))<roundoff*spacing);
    check(norm(air.center(centre+width)-air.center(centre)-grid.axes[1]*spacing)<roundoff*spacing);
    for (unsigned n=0;n<propagationSteps;++n) air.advance(air.stableStep(),{});
    const auto& rest=air.snapshot();
    check(!rest.active && !rest.peakSpeed && !rest.portMass && !rest.boundaryMass);
    near(rest.mass,count*density*volume);
    near(rest.outletPressure,bar);
    check(rest.field.size()==count*stride);
    for (unsigned i=0;i<count;++i) {
        const auto f=rest.field.data()+stride*i;
        near(f[pressure],bar,floatTolerance);
        near(f[rho],density,floatTolerance);
        check(!f[vx] && !f[vy] && !f[vz]);
    }
    // The first source pulse acts on stationary inlet gas. Its velocity
    // must point down the outlet in world space, including the negative Y.
    const double portMass=air.port().volume*density;
    air.advance(air.stableStep(),pulse);
    const auto f=air.snapshot().field.data()+stride*centre;
    const Vec3 v{f[vx],f[vy],f[vz]};
    const double speed=pulse.momentum/(portMass+pulse.mass);
    check(norm(v-direction*speed)<floatTolerance*speed);
    near(air.state.peakSpeed,speed);
}

void sealedDuct() {
    // A one-cell-wide duct has one inlet and a solid cap. Close a face
    // partway down it without occupying either adjacent gas cell.
    Geometry g{casing};
    for (unsigned z=0;z<depth-1;++z) g.solid[cell(z)]=air::fluid;
    g.blocked[cell(divider)][axial]=plate;
    Domain air{outlet,bore,chamberGas};
    air.geometry(g.solid,g.blocked);
    air.begin();
    near(air.port().volume,volume);
    check(air.port().fraction>0 && air.port().fraction<1);
    const double initial=(depth-1)*volume*bar/(gammaAir-1);
    const auto downstream=stride*cell(divider+1);
    air.advance(air.stableStep(),pulse);
    near(energy(air.snapshot()),initial+pulse.energy,floatTolerance);
    for (unsigned n=0;n<propagationSteps;++n) air.advance(air.stableStep(),{});
    const auto& sealed=air.snapshot();
    near(sealed.mass,sealed.initialMass+pulse.mass);
    near(sealed.portMass,pulse.mass);
    near(energy(sealed),initial+pulse.energy,floatTolerance);
    check(!sealed.boundaryMass && sealed.outletPressure>bar);
    check(air.exteriorPressurePa()==0);
    const auto cap=sealed.field.begin()+stride*cell(depth-1);
    check(std::all_of(cap,cap+stride,[](float value){return value==0;}));
    check(sealed.field[downstream+pressure]==bar && sealed.field[downstream+rho]>0);
    double impulse=0;
    for (const auto& wall:air.walls) if (wall.id==plate) impulse+=wall.impulse;
    check(impulse>0);

    g.blocked[cell(divider)][axial]=air::fluid;
    air.geometry(g.solid,g.blocked);
    air.begin();
    air.advance(air.stableStep(),{});
    check(air.snapshot().field[downstream+pressure]>bar);
    air.advance(air.stableStep(),withdrawal);
    const auto& final=air.snapshot();
    check(!final.portMass && !final.boundaryMass);
    near(final.mass,final.initialMass);
    near(energy(final),initial,floatTolerance);
}

void atmosphericExchange() {
    for (const auto source:{pulse,withdrawal}) {
        Domain air{outlet,bore,chamberGas};
        Geometry g;
        air.geometry(g.solid,g.blocked);
        air.begin();
        air.advance(air.stableStep(),source);
        for (unsigned n=0;n<propagationSteps;++n) air.advance(air.stableStep(),{});
        const auto& s=air.snapshot();
        near(s.portMass,source.mass);
        check(s.boundaryMass*source.mass>0);
        check(air.exteriorPressurePa()*source.mass>0);
        near(s.mass,s.initialMass+s.portMass-s.boundaryMass);
    }
}
void breathing() {
    using air::Exhaust;
    Exhaust port(portRadius,stemRadius,head), full(portRadius,stemRadius,head,Exhaust::GridMode::full);
    const auto quiet=port.step(interval,chargeMass,chargeEnergy,chargeVolume,0);
    check(quiet.probe.empty() && quiet.mass==chargeMass && quiet.energy==chargeEnergy);
    const auto blow=port.step(interval,chargeMass,chargeEnergy,chargeVolume,openArea);
    const auto reference=full.step(interval,chargeMass,chargeEnergy,chargeVolume,openArea);
    check(blow.mass<chargeMass && blow.energy<chargeEnergy && blow.outletPa>bar);
    check(blow.probe.size()>1 && std::abs(blow.probe.front())<probeTolerance && blow.probe.back()>0);
    check(blow.probe.size()==reference.probe.size());
    for (size_t i=0;i<blow.probe.size();++i) check(std::abs(blow.probe[i]-reference.probe[i])<probeTolerance);
    near(blow.mass,reference.mass);
    near(blow.energy,reference.energy);
    near(blow.outletPa,reference.outletPa);
    const auto& expanded=port.snapshot();
    const auto& direct=full.snapshot();
    check(expanded.cellUpdates<direct.cellUpdates);
    near(expanded.boundaryMass,direct.boundaryMass);
    near(expanded.portMass,chargeMass-blow.mass);
    near(expanded.mass,expanded.initialMass+expanded.portMass-expanded.boundaryMass);
    for (size_t i=0;i<direct.field.size();++i)
        check(std::abs(expanded.field[i]-direct.field[i])<=floatTolerance*(1+std::abs(direct.field[i])));
    // A cylinder at ambient pressure initially inhales from the pressurised
    // port. Test before the outgoing wave can depressurise it and reverse.
    constexpr double equalEnergy=bar*chargeVolume/(gammaAir-1);
    const auto back=port.step(reversalInterval,chargeMass,equalEnergy,chargeVolume,openArea);
    check(back.mass>chargeMass && back.energy>equalEnergy);
    const auto tail=port.step(afterPulse,back.mass,back.energy,chargeVolume,0);
    check(tail.mass==back.mass && tail.energy==back.energy && !tail.probe.empty());
    check(std::abs(tail.probe.back())<std::abs(tail.probe.front()));
}
} // namespace

int main() {
    restAndOrientation();
    sealedDuct();
    atmosphericExchange();
    breathing();
    std::cout<<passed<<'\n';
}
