#pragma once

#include "cad/ir.hpp"
#include "cad/math.hpp"
#include "cad/units.hpp"

#include <array>
#include <cstddef>
#include <cstdint>
#include <unordered_map>
#include <vector>

namespace cad::fea {

using Index = std::uint32_t;
using Tag = TagId;
using Tri = std::array<Index, 3>;
struct Tet4 { std::array<Index, 4> n; };

struct TetMesh {
    std::vector<Vec3> nodes; // metres
    std::vector<Tet4> elements;
    std::unordered_map<Tag, std::vector<Index>> taggedNodes;
    std::unordered_map<Tag, std::vector<Tri>> taggedFaces; // outward winding
};

struct BoundaryCondition {
    enum class Kind { FixXYZ, FixX, FixY, FixZ, Force, Pressure, Gravity };
    Kind kind;
    Tag targetTag{};
    Vec3 direction{};    // normalized internally for force or acceleration
    double magnitude{}; // signed N, Pa (positive inward), or m/s²
};

struct Options {
    double tolerance = 1e-9;
    std::size_t maxIterations = 5000;
    double targetSafetyFactor = 1.0;
};

struct Result {
    bool passed{};
    double safetyFactor{};
    double maxVonMises{};     // Pa, unsmoothed
    double maxDisplacement{}; // m
    double endDisplacement{}; // m, signed average over the loaded end in solveBar
    double relativeResidual{};
    std::size_t iterations{}, nodeCount{}, elementCount{};
    Index nx{}, ny{}, nz{};   // solveBar cell counts, with X fastest in node arrays
    std::vector<Vec3> displacement;
    std::vector<double> elementVonMises, nodalVonMises, nodalAxialStress;
};

// Isotropic, homogeneous, linear static elasticity. Throws on invalid input,
// missing supports, solver breakdown or failure to meet the residual tolerance.
Result solveLinearStatic(const TetMesh&, const Material&,
                         const std::vector<BoundaryCondition>&, Options = {});

enum class BarLoad { Axial, Cantilever };
// Uniform traction on the +X end. Axial applies +X force and permits Poisson
// contraction. Cantilever clamps the entire -X face and applies -Z force.
// Dimensions in m. endDisplacement is the signed X or Z component respectively.
Result solveBar(double length, double width, double height, const Material&,
                double forceN, unsigned resolution = 4, BarLoad = BarLoad::Axial);

inline Result solveBar(Length length, Length width, Length height, const Material& material,
                       Force force, unsigned resolution = 4, BarLoad load = BarLoad::Axial) {
    return solveBar(length.si,width.si,height.si,material,force.si,resolution,load);
}

} // namespace cad::fea
