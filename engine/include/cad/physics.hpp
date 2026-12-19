#pragma once

#include "cad/math.hpp"
#include "cad/units.hpp"

namespace cad::physics {

// Fixed guide, one relative translation. The axis is normalized at construction.
// springFreeLen is the signed slide coordinate where the spring is relaxed.
struct SlideJoint {
    Mass mass{};
    Length minLimit{}, maxLimit{};
    Stiffness springRate{};
    Length springFreeLen{};
    Damping damping{};
    double restitution{};
    double friction{};
    Vec3 axis{1, 0, 0};
};

struct Force3 {
    Force x{}, y{}, z{};
};

enum class Stop { none, lower, upper };

struct SlideState {
    Length position{};
    Velocity velocity{};
    Force springForce{}, dampingForce{}, frictionForce{}, stopForce{};
    Force3 guideReaction{}; // World-space force exerted on the moving body by the transverse lock.
    Stop contact{Stop::none};
    Force peakReactionForce{}; // Maximum magnitude of transverse lock and hard stop since reset.
};

class Slide {
public:
    explicit Slide(SlideJoint joint);
    void reset(Length position, Velocity velocity = {});
    [[nodiscard]] const SlideState& state() const noexcept { return state_; }

    // Holds the applied force constant across substeps. Reported forces refer
    // to the last substep, except for the peak accumulated since reset.
    const SlideState& step(Time dt, Force axialForce, int substeps = 1);
    const SlideState& step(Time dt, Force axialForce, Vec3 gravityMS2, int substeps = 1);
    const SlideState& stepWorld(Time dt, Force3 external, int substeps = 1);

private:
    SlideJoint joint_;
    SlideState state_;
    const SlideState& integrate(Time dt, double axial, Vec3 reaction, int substeps);
};

} // namespace cad::physics
