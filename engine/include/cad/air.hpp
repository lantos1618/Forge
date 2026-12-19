#pragma once
#include "cad/assembly.hpp"
#include <array>
#include <limits>
#include <string>
#include <vector>

namespace cad::air {
inline constexpr double gasConstant=287.05; // J/(kg K), shared by transport and cell diagnostics
inline constexpr auto cpuBackend="cpu", metalBackend="metal", cpuDevice="CPU";
inline constexpr auto coupledBackend="coupled";
inline constexpr BodyId fluid=std::numeric_limits<BodyId>::max();
// World-space outlet centre, direction, cell size (SI), and cell counts.
struct Outlet {
    Vec3 origin{}, axis{};
    double spacing{};
    unsigned width{}, depth{};
    bool adaptive{};
};
struct Grid {
    unsigned width{}, depth{};
    double spacing{};
    Vec3 first{}; // world-space centre of the first cell
    std::array<Vec3,3> axes{};
};
struct State {
    Grid grid;
    std::string backend{cpuBackend}, device{cpuDevice};
    std::size_t transportSteps{}, submissions{};
    std::size_t rigidSteps{}, chamberSteps{}, contactSteps{};
    bool adaptive{};
    std::size_t leafCells{}, coarseCells{}, cellUpdates{}, uniformUpdates{}, remeshes{};
    double controllerSeconds{}, transportSeconds{}, bodySeconds{};
    double gpuSeconds{}; // summed Metal execution intervals, excluding CPU wait overhead
    // x-fastest. Each cell holds absolute Pa, world vx/vy/vz (m/s),
    // and kg/m^3. Solid cells have zero density and pressure.
    std::vector<float> field;
    double ambient{}, outletPressure{}, peakPressure{};
    double portMass{}, boundaryMass{}, mass{}, initialMass{}, peakSpeed{};
    bool active{};
};
} // namespace cad::air
