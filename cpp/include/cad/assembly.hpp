#pragma once

#include "cad/geom.hpp"
#include "cad/physics.hpp"
#include "cad/resolver.hpp"

#include <cstdint>
#include <vector>

namespace cad {

using BodyId = std::uint32_t;
using JointId = std::uint32_t;
enum class Axis { X, Y, Z, NegX, NegY, NegZ };
enum class Face { Left, Right, Back, Front, Bottom, Top };

struct Spring {
    Stiffness rate{};
    Length freeLength{};
};

struct SlideOptions {
    Axis axis{Axis::X};  // Local to the guide body.
    struct { Length min{}, max{}; } limits{};
    Damping damping{};
    Spring spring{};
};

struct Joint {
    enum class Kind { Fixed, Slide };
    Kind kind;
    BodyId bodyA, bodyB;
    SlideOptions options{};

    static Joint fixed(BodyId anchor, BodyId payload);
    static Joint slide(BodyId guide, BodyId moving, SlideOptions options);
};

// Faces denote support planes of one child's local bounds. The back plane
// is -Y, the bottom plane is -Z and the left plane is -X.
struct Mate {
    enum class Kind { Fix, Flush, Coplanar };
    Kind kind;
    BodyId bodyA{}, bodyB{};
    Face faceA{}, faceB{};
    std::size_t childA{}, childB{};

    static Mate fix(BodyId body);
    static Mate flush(BodyId a, Face fa, BodyId b, Face fb,
                      std::size_t childA = 0, std::size_t childB = 0);
    static Mate coplanar(BodyId a, Face fa, BodyId b, Face fb,
                         std::size_t childA = 0, std::size_t childB = 0);
};

class Assembly {
public:
    std::vector<resolver::Pose> poses;
    std::vector<resolver::Constraint> constraints;
    [[nodiscard]] double mass() const;            // kg
    [[nodiscard]] double mass(BodyId body) const; // kg including every solid in the group
    [[nodiscard]] const std::vector<Solid3D>& solids(BodyId body) const;
    [[nodiscard]] const Joint& joint(JointId id) const;

    // Resolves geometric mates only. The returned DOF count excludes the
    // effect of kinematic joints, which constrain subsequent dynamics.
    resolver::Result resolve();
    [[nodiscard]] physics::Slide slide(JointId id) const;

private:
    friend class AssemblyBuilder;
    struct Body {
        std::vector<Solid3D> children;
        double massKg;
    };
    std::vector<Body> bodies_;
    std::vector<Joint> joints_;
};

class AssemblyBuilder {
public:
    BodyId add(Solid3D solid);
    BodyId addGroup(std::vector<Solid3D> solids);
    void constrain(Mate mate);
    JointId addJoint(Joint joint);
    [[nodiscard]] Assembly build() const;
private:
    Assembly assembly_;
};

} // namespace cad
