#pragma once

#include "cad/qev.hpp"
#include <cstdint>

namespace cad::air {

// Scalar-only buffer layouts shared with metal_valve.inc. SI units throughout.
struct ValveParams {
    float supply, ambient, gamma, pilotArea, ramArea, seatArea, annulus;
    float inletArea, ventArea, pilotLength, ramLength, deadVolume;
    float maxLipGap, lipStiffness, discharge, pilotTemperature, ramTemperature;
    float pilotRestVolume, ramRestVolume, cp, criticalRatio;
};
struct ValveState {
    float pilotForce, ramForce, pilotPressure, ramPressure, pilotMass, ramMass;
    float pilotTemperature, ramTemperature, pilotVolume, ramVolume;
    float pilotStiffness, ramStiffness, lipGap, lift;
    float pilotPressureTail, ramPressureTail, pilotMassTail, ramMassTail;
    std::uint32_t invalid;
};
struct ValveFlux {
    float mass, energy, momentum, inlet, vent, transfer;
};
static_assert(sizeof(ValveParams)==84 && sizeof(ValveState)==76 && sizeof(ValveFlux)==24);

inline ValveParams valveParams(const qev::Spec& v,const chamber::Spec& pilot,const chamber::Spec& ram) {
    constexpr double airR=287.05;
    constexpr double pi=std::numbers::pi;
    const auto area=[](double diameter) { return pi*diameter*diameter/4; };
    const double gamma=pilot.gamma;
    return {float(v.supply),float(pilot.backPressure),float(gamma),
            float(area(pilot.bore)),float(area(ram.bore)),float(area(v.exhaustBore)),
            float(area(pilot.bore)-area(v.exhaustBore)),float(area(v.inletBore)),float(area(v.ventBore)),
            float(pilot.initialLength),float(ram.initialLength),float(v.deadVolume),
            float(v.maxLipGap),float(v.lipStiffness),float(v.discharge),
            float(pilot.temperature),float(ram.temperature),
            float(area(pilot.bore)*pilot.initialLength),
            float(area(ram.bore)*ram.initialLength+v.deadVolume),float(airR*gamma/(gamma-1)),
            float(std::pow(2/(gamma+1),gamma/(gamma-1)))};
}

inline ValveState valveState(const qev::Valve& v) {
    // A host valve exposes its volumes. The first tick can recover the
    // previous lift from the pilot volume if no joint pose was supplied.
    constexpr float inferLift=-1;
    const auto tail=[](double value) { return float(value-double(float(value))); };
    const auto& a=v.pilot;
    const auto& b=v.cylinder;
    return {float(a.force),float(b.force),float(a.pressure),float(b.pressure),
            float(v.pilotMass),float(v.cylinderMass),float(a.temperature),float(b.temperature),
            float(a.volume),float(b.volume),float(a.stiffness),float(b.stiffness),
            float(v.lipGap),inferLift,tail(a.pressure),tail(b.pressure),tail(v.pilotMass),tail(v.cylinderMass),0};
}
} // namespace cad::air
