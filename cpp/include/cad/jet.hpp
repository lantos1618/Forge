#pragma once
#include "cad/assembly.hpp"
#include <vector>

namespace cad::jet {
// Fixed nozzle in world coordinates. Spread is the empirical radial growth
// per axial metre. Range is the downstream limit of the free jet in metres.
struct Outlet {
    Vec3 origin{}, axis{};
    double spread{}, range{};
};
struct Packet {
    Vec3 position{}, velocity{}; // m, m/s
    double mass{};               // kg
};
struct State {
    std::vector<Packet> packets;
    double emittedMass{}, hitMass{}, escapedMass{}; // cumulative kg
    double hitImpulse{}; // cumulative normal impulse, N s
};
} // namespace cad::jet
