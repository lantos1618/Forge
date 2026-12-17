#pragma once

#include "cad/math.hpp"

#include <cstddef>
#include <vector>

namespace cad::resolver {

struct Quaternion {
    double w{1}, x{}, y{}, z{};
    static Quaternion fromRotationVector(Vec3 radians);
};

struct Pose {
    Vec3 translation{};      // metres, in world coordinates
    Quaternion rotation{};   // unit quaternion, local to world
    bool fixed{};
    Vec3 rotate(Vec3 local) const;
    Vec3 apply(Vec3 local) const { return translation + rotate(local); }
};

enum class Kind { flush, coplanar, point, concentric, distance };

struct Constraint {
    Kind kind{};
    std::size_t bodyA{}, bodyB{};
    Vec3 localPtA{}, localDirA{}, localPtB{}, localDirB{};
    double targetValue{}; // metres for distance
};

struct Result {
    bool converged{};
    int degreesOfFreedom{-1}; // local nullity of the Jacobian, -1 on failure
    double residualNorm{};
    int iterations{};
};

// Invalid inputs throw std::invalid_argument. Poses change only on convergence.
Result solve(std::vector<Pose>& poses, const std::vector<Constraint>& constraints,
             int maxIterations = 50, double tolerance = 1e-9);

} // namespace cad::resolver
