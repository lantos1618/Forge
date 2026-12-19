#pragma once
#include <algorithm>
#include <cmath>
#include <numbers>
#include <stdexcept>

namespace cad::chamber {
// Closed, spatially uniform ideal gas with constant specific heats.
// All pressures are absolute. Positive slide travel expands the chamber.
struct Spec {
    double bore{}, initialLength{};     // m
    double pressure{}, backPressure{};  // Pa
    double gamma{}, temperature{};      // Cp/Cv, K
    double heatJ{}, heatDuration{};     // Prescribed heat input in J over s
};

class Gas {
    static constexpr auto invalidSpec="Invalid closed gas chamber geometry, pressure, temperature, heat or gamma";
    static constexpr auto invalidStep="Chamber needs a positive remaining length and a nonnegative time step";
    static constexpr auto invalidState="Closed gas chamber state outside representable range";
    static constexpr double circleArea=std::numbers::pi/4;
    Spec spec;
    double area{}, initialEnergy{}, heatedTime{}, weightedHeat{};

    static bool positive(double value) { return value>0 && std::isfinite(value); }
    static bool nonnegative(double value) { return value>=0 && std::isfinite(value); }
    static double smoothstep(double u) { return u*u*(3-2*u); }

public:
    double pressure{}, temperature{}, volume{}; // Pa, K, m³
    double force{}, stiffness{}, heatAdded{};   // N, N/m, J

    explicit Gas(Spec s):spec(s) {
        if (!positive(s.bore) || !positive(s.initialLength) || !positive(s.pressure) ||
            !nonnegative(s.backPressure) || !positive(s.gamma-1) || !positive(s.temperature) ||
            !nonnegative(s.heatJ) || !nonnegative(s.heatDuration) || (s.heatJ>0 && s.heatDuration==0))
            throw std::invalid_argument(invalidSpec);
        area=circleArea*s.bore*s.bore;
        volume=area*s.initialLength;
        initialEnergy=s.pressure*volume/(s.gamma-1);
        if (!positive(area) || !positive(volume) || !positive(initialEnergy))
            throw std::invalid_argument(invalidSpec);
        advance(0,0);
    }

    // Travel is measured from the design pose, not the preceding step.
    // U=PV/(gamma-1). The first law gives d(U r^(gamma-1))=r^(gamma-1)dQ,
    // where r=V/V0. Retaining this invariant avoids drift on adiabatic cycles.
    void advance(double travel,double dt) {
        const double length=spec.initialLength+travel;
        const double nextVolume=area*length;
        if (!nonnegative(dt) || !positive(length) || !positive(nextVolume))
            throw std::invalid_argument(invalidStep);

        const double exponent=spec.gamma-1;
        const double nextTime=std::min(spec.heatDuration,heatedTime+dt);
        double nextHeat=heatAdded, weighted=weightedHeat;
        if (dt>0 && heatAdded<spec.heatJ && nextTime>heatedTime) {
            const double u=nextTime/spec.heatDuration;
            nextHeat=std::clamp(spec.heatJ*smoothstep(u),heatAdded,spec.heatJ);
            // Integrate the pulse exactly in time. Apply its energy at the
            // midpoint of just the heated part of this linear piston sweep.
            const double fraction=std::min(1.,(spec.heatDuration-heatedTime)/dt);
            const double midVolume=std::lerp(volume,nextVolume,fraction/2);
            weighted+=(nextHeat-heatAdded)*std::pow(midVolume/(area*spec.initialLength),exponent);
        }

        const double inverseRatio=spec.initialLength/length;
        const double thermalRatio=(1+weighted/initialEnergy)*std::pow(inverseRatio,exponent);
        const double nextTemperature=spec.temperature*thermalRatio;
        const double nextPressure=spec.pressure*thermalRatio*inverseRatio;
        const double nextForce=(nextPressure-spec.backPressure)*area;
        const double nextStiffness=spec.gamma*nextPressure*area/length; // -dF/dx at fixed entropy
        if (!positive(nextPressure) || !positive(nextTemperature) ||
            !std::isfinite(nextForce) || !positive(nextStiffness))
            throw std::invalid_argument(invalidState);

        pressure=nextPressure;
        temperature=nextTemperature;
        volume=nextVolume;
        force=nextForce;
        stiffness=nextStiffness;
        heatAdded=nextHeat;
        heatedTime=nextTime;
        weightedHeat=weighted;
    }
};
} // namespace cad::chamber
