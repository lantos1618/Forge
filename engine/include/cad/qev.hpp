#pragma once
#include "cad/chamber.hpp"
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <limits>
#include <numbers>
#include <stdexcept>

namespace cad::qev {
// Two spatially uniform air volumes and a pressure-actuated one-way lip.
// SI throughout. The two indices identify the slides in the mechanism.
struct Spec {
    std::size_t pilot{}, cylinder{};
    double supply{}, inletBore{}, ventBore{}, exhaustBore{};
    double maxLipGap{}, lipStiffness{}, discharge{};
    double deadVolume{}; // fixed downstream annulus and connecting passages
};

// A local finite gas volume at the valve face. A missing boundary means
// discharge into the original, infinite atmospheric reservoir.
struct Port {
    double pressure{}, temperature{}, volume{}, fraction{1};
};
struct Flux {
    double mass{}, energy{}, momentum{}; // kg, J, outward axial N s
};

class Valve {
    static constexpr double airR=287.05; // J/(kg K)
    static constexpr double pi=std::numbers::pi;
    static constexpr double pressureRoundoff=32*std::numeric_limits<double>::epsilon();
    // Subdivide by acoustic port throughput and fractional piston sweep.
    static constexpr double maxTurnover=0.1, maxSweep=0.05;
    static constexpr unsigned substepLimit=1000000;
    static constexpr auto invalidSpec="Invalid quick exhaust valve geometry, gas, port or discharge coefficient";
    static constexpr auto invalidStep="Invalid quick exhaust valve travel or time step";
    static constexpr auto invalidState="Quick exhaust valve state outside representable range";
    static constexpr auto stiffStep="Quick exhaust valve needs a shorter time step";

    Spec spec;
    chamber::Spec p, c;
    double pilotArea, ramArea, seatArea, annulus, inletArea, ventArea;
    double cp, criticalRatio, lift{};
    static bool positive(double x) { return x>0 && std::isfinite(x); }
    static double area(double diameter) { return pi*diameter*diameter/4; }

    // At fixed volume, dP/dU = (gamma-1)/V. The ideal reservoirs have
    // infinite capacity and zero sensitivity to the exchanged energy.
    struct Cell {
        double pressure, temperature, mass{}, sensitivity{};
    };
    Cell sweep(Cell gas,double volume) const {
        const double sensitivity=(p.gamma-1)/volume;
        if (sensitivity!=gas.sensitivity) {
            // Exact -P dV work at constant mass between flow updates.
            const double ratio=sensitivity/gas.sensitivity;
            const double thermal=std::pow(ratio,p.gamma-1);
            gas.temperature*=thermal;
            gas.pressure*=thermal*ratio;
            gas.sensitivity=sensitivity;
        }
        return gas;
    }
    double gap(double dp) const {
        return std::clamp(dp*annulus/spec.lipStiffness,0.,spec.maxLipGap);
    }
    double curtain(double opening) const {
        return std::min(seatArea,pi*spec.exhaustBore*opening);
    }
    double lipArea(double dp) const {
        return std::min(annulus,pi*p.bore*gap(dp));
    }

    // Isentropic nozzle between stagnation states. Clamping the pressure
    // ratio at the sonic throat leaves the mass flux choked below it.
    double rate(double high,double low,double temperature,double port) const {
        const double ratio=std::max(criticalRatio,low/high);
        const double velocity=std::sqrt(2*cp*temperature*(1-std::pow(ratio,(p.gamma-1)/p.gamma)));
        const double density=high/(airR*temperature)*std::pow(ratio,1/p.gamma);
        return spec.discharge*port*density*velocity;
    }

    enum class Path { Port, Lip };
    // Return transferred kg, or the instantaneous kg/s for a zero-time probe.
    // Use energy as the common transfer coordinate. Its equilibrium bound
    // prevents the square-root pressure law from overshooting and chattering.
    double exchange(Cell &a,Cell &b,double port,double dt,Path path=Path::Port,
                    Flux *exit=nullptr,double sign=1) const {
        const double dp=a.pressure-b.pressure;
        if (dp<0 && path==Path::Port) return -exchange(b,a,port,dt,path,exit,-sign);
        if (dp<=pressureRoundoff*a.pressure) return 0;
        if (path==Path::Lip) port=lipArea(dp);
        if (!port) return 0;
        const double flow=rate(a.pressure,b.pressure,a.temperature,port);
        if (!dt) return flow;
        const double equal=dp/(a.sensitivity+b.sensitivity);
        // Midpoint evaluation updates both the driving pressure and the
        // compliant lip area before committing the transfer.
        const double half=std::min(equal,dt*flow*cp*a.temperature)/2;
        const double high=a.pressure-half*a.sensitivity;
        const double low=b.pressure+half*b.sensitivity;
        const double temp=a.temperature*std::pow(high/a.pressure,(p.gamma-1)/p.gamma);
        if (path==Path::Lip) port=lipArea(high-low);
        const double energy=std::min(equal,dt*rate(high,low,temp,port)*cp*temp);

        // Outflow carries stagnation enthalpy. Integrating dU = Cp T dm
        // gives U/U0 = (m/m0)^gamma in a finite, adiabatic donor.
        double mass=energy/(cp*a.temperature);
        if (a.sensitivity>0) {
            const double fraction=energy*a.sensitivity/a.pressure;
            mass=-a.mass*std::expm1(std::log1p(-fraction)/p.gamma);
        }
        if (exit && mass>0) {
            exit->mass+=sign*mass;
            exit->energy+=sign*energy;
            // Inject the momentum at the throat. Total enthalpy includes
            // this kinetic energy. Further expansion happens on the grid.
            const double ratio=std::max(criticalRatio,low/high);
            const double kinetic=energy*(1-std::pow(ratio,(p.gamma-1)/p.gamma));
            exit->momentum+=sign*std::sqrt(2*mass*std::max(0.,kinetic));
        }
        auto add=[&](Cell &gas,double sign) {
            if (!gas.sensitivity) return;
            gas.mass+=sign*mass;
            gas.pressure+=sign*energy*gas.sensitivity;
            gas.temperature=(gas.pressure/gas.sensitivity)*(p.gamma-1)/(airR*gas.mass);
            if (!positive(gas.mass) || !positive(gas.temperature) || !positive(gas.pressure))
                throw std::invalid_argument(invalidState);
        };
        add(a,-1);
        add(b,1);
        return mass;
    }

    unsigned intervals(double nextPilot,double nextCylinder,double nextLift,double dt,bool supplying) const {
        const double minPilot=std::min(pilot.volume,nextPilot);
        const double minCylinder=std::min(cylinder.volume,nextCylinder);
        const double swept=std::max(std::abs(nextPilot-pilot.volume)/minPilot,
                                    std::abs(nextCylinder-cylinder.volume)/minCylinder);
        const double speed=std::sqrt(p.gamma*airR*std::max({pilot.temperature,cylinder.temperature,
                                                           p.temperature,c.temperature}));
        const double lip=std::min(annulus,pi*p.bore*spec.maxLipGap);
        const double pilotPorts=lip+(supplying ? inletArea : ventArea);
        const double cylinderPorts=lip+curtain(std::max(lift,nextLift));
        const double turnover=dt*speed*spec.discharge*std::max(pilotPorts/minPilot,cylinderPorts/minCylinder);
        const double count=std::ceil(std::max({1.,swept/maxSweep,turnover/maxTurnover}));
        if (!(count<=substepLimit)) throw std::invalid_argument(stiffStep);
        return static_cast<unsigned>(count);
    }

public:
    // The Gas objects expose the same measurements as a closed slide. Only
    // advance and restore update them. Positive fluxes run supply -> pilot,
    // pilot -> ambient, pilot -> cylinder, and cylinder -> outlet.
    chamber::Gas pilot, cylinder;
    double inletFlow{}, ventFlow{}, transferFlow{}, exhaustFlow{}; // mean kg/s (instantaneous if dt=0)
    double lipGap{}, pilotMass{}, cylinderMass{}; // m, kg, kg
    Flux flux{};

    Valve(Spec s,chamber::Spec pilotGas,chamber::Spec cylinderGas)
        :spec(s), p(pilotGas), c(cylinderGas), pilotArea(area(p.bore)), ramArea(area(c.bore)),
         seatArea(area(s.exhaustBore)), annulus(pilotArea-seatArea),
         inletArea(area(s.inletBore)), ventArea(area(s.ventBore)), pilot(p), cylinder(c) {
        if (s.pilot==s.cylinder || !positive(s.supply) || !positive(s.inletBore) ||
            !positive(s.ventBore) || !positive(s.exhaustBore) || !positive(annulus) ||
            !positive(s.maxLipGap) || s.maxLipGap>=p.bore/2 || !positive(s.lipStiffness) ||
            !positive(s.discharge) || s.discharge>1 || !(s.deadVolume>=0 && std::isfinite(s.deadVolume)) ||
            !positive(inletArea) || !positive(ventArea) || !positive(seatArea) ||
            !positive(p.backPressure) || p.backPressure!=c.backPressure || p.gamma!=c.gamma ||
            p.heatJ || c.heatJ)
            throw std::invalid_argument(invalidSpec);
        cp=airR*p.gamma/(p.gamma-1);
        criticalRatio=std::pow(2/(p.gamma+1),p.gamma/(p.gamma-1));
        cylinder.volume+=s.deadVolume;
        pilotMass=p.pressure*pilot.volume/(airR*p.temperature);
        cylinderMass=c.pressure*cylinder.volume/(airR*c.temperature);
        if (!positive(cp) || !positive(criticalRatio) || !positive(pilotMass) || !positive(cylinderMass))
            throw std::invalid_argument(invalidSpec);
        advance(0,0,0,false);
    }

    void setSupplyPressure(double pressure) {
        if (!positive(pressure) || pressure<p.backPressure) throw std::invalid_argument(invalidSpec);
        spec.supply=pressure;
    }

    void pressureLoad(double nozzlePressure) {
        // The seat disk feels the local nozzle pressure, even when closed.
        pilot.force=(pilot.pressure-p.backPressure)*pilotArea-(cylinder.pressure-p.backPressure)*annulus
            -(nozzlePressure-p.backPressure)*seatArea;
    }

    struct PredictedGas {
        double volume, pressure, mass;
    };
    // Apply adiabatic work only for displacement corrected by contacts.
    // Compare volumes in the accelerator's precision on BOTH sides, so
    // resubmitting an unchanged world cannot pump energy into a chamber.
    void restore(double pilotTravel,double ramTravel,PredictedGas a,PredictedGas b,double nozzle) {
        lift=std::max(0.,-pilotTravel);
        const auto correct=[&](chamber::Gas& gas,const PredictedGas& predicted,double volume) {
            if (!positive(volume) || !positive(predicted.mass) ||
                !positive(predicted.pressure) || !positive(predicted.volume))
                throw std::runtime_error(invalidState);
            const double ratio=predicted.volume/double(float(volume));
            gas.volume=volume;
            gas.pressure=predicted.pressure*(ratio==1 ? 1 : std::pow(ratio,p.gamma));
            gas.temperature=gas.pressure*volume/(airR*predicted.mass);
            if (!positive(gas.temperature)) throw std::runtime_error(invalidState);
        };
        correct(pilot,a,pilotArea*(p.initialLength-lift));
        correct(cylinder,b,ramArea*(c.initialLength+ramTravel)+spec.deadVolume+annulus*lift);
        pilotMass=a.mass;
        cylinderMass=b.mass;
        flux={};
        updateLoads(nozzle);
    }

    // Absolute displacements from the seated design pose. The mechanism
    // supplies the stroke limits. Negative pilot travel opens the exhaust.
    void advance(double pilotTravel,double ramTravel,double dt,bool supplying,const Port* port=nullptr) {
        if (!std::isfinite(pilotTravel) || !(dt>=0 && std::isfinite(dt)))
            throw std::invalid_argument(invalidStep);
        const double nextLift=std::max(0.,-pilotTravel);
        const double nextPilot=pilotArea*(p.initialLength-nextLift);
        const double length=c.initialLength+ramTravel;
        const double nextCylinder=ramArea*length+spec.deadVolume+annulus*nextLift;
        if (!positive(length) || !positive(nextPilot) || !positive(nextCylinder))
            throw std::invalid_argument(invalidStep);
        Cell a{pilot.pressure,pilot.temperature,pilotMass,(p.gamma-1)/pilot.volume};
        Cell b{cylinder.pressure,cylinder.temperature,cylinderMass,(p.gamma-1)/cylinder.volume};
        // Reservoir temperatures are their respective initial gas temperatures.
        Cell feed{spec.supply,p.temperature}, ambient{p.backPressure,c.temperature};
        auto downstream=ambient;
        if (port) {
            if (!positive(port->pressure) || !positive(port->temperature) ||
                !positive(port->volume) || !(port->fraction>=0 && port->fraction<=1))
                throw std::invalid_argument(invalidState);
            downstream={port->pressure,port->temperature,
                port->volume*port->pressure/(airR*port->temperature),(p.gamma-1)/port->volume};
        }
        const unsigned count=dt ? intervals(nextPilot,nextCylinder,nextLift,dt,supplying) : 1;
        const double h=dt/count;
        if (dt>0 && h/2==0) throw std::invalid_argument(invalidStep);
        double in=0, vent=0, transfer=0, out=0;
        flux={};
        for (unsigned i=0;i<count;++i) {
            const double t=dt ? (i+0.5)/count : 1;
            a=sweep(a,std::lerp(pilot.volume,nextPilot,t));
            b=sweep(b,std::lerp(cylinder.volume,nextCylinder,t));
            const double exhaust=curtain(std::lerp(lift,nextLift,t))*(port ? port->fraction : 1.);
            auto boundaries=[&] {
                if (supplying) in+=exchange(feed,a,inletArea,h/2);
                else vent+=exchange(a,ambient,ventArea,h/2);
                out+=exchange(b,downstream,exhaust,h/2,Path::Port,&flux);
            };
            // Symmetric splitting: half port step, full internal exchange,
            // half port step. Both volumes see the same transfer.
            boundaries();
            transfer+=exchange(a,b,0,h,Path::Lip);
            if (dt) boundaries();
        }
        a=sweep(a,nextPilot);
        b=sweep(b,nextCylinder);
        if (!positive(a.pressure) || !positive(b.pressure) ||
            !positive(a.temperature) || !positive(b.temperature))
            throw std::invalid_argument(invalidState);

        lift=nextLift;
        pilot.volume=nextPilot;
        cylinder.volume=nextCylinder;
        pilot.pressure=a.pressure;
        cylinder.pressure=b.pressure;
        pilot.temperature=a.temperature;
        cylinder.temperature=b.temperature;
        pilotMass=a.mass;
        cylinderMass=b.mass;
        const double duration=dt ? dt : 1;
        inletFlow=in/duration;
        ventFlow=vent/duration;
        transferFlow=transfer/duration;
        exhaustFlow=out/duration;
        updateLoads(downstream.pressure);
    }
private:
    void updateLoads(double nozzle) {
        lipGap=gap(pilot.pressure-cylinder.pressure);
        pressureLoad(nozzle);
        cylinder.force=(cylinder.pressure-c.backPressure)*ramArea;
        pilot.stiffness=p.gamma*(pilot.pressure*pilotArea*pilotArea/pilot.volume+
                                 cylinder.pressure*annulus*annulus/cylinder.volume);
        cylinder.stiffness=c.gamma*cylinder.pressure*ramArea*ramArea/cylinder.volume;
    }
};
} // namespace cad::qev
