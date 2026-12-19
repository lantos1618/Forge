#include "cad/physics.hpp"

#include <algorithm>
#include <cmath>
#include <stdexcept>

namespace cad::physics {
namespace {
constexpr auto invalidJoint = "Invalid slide inertia, limits, material or axis";
constexpr auto invalidPose = "Slide reset must be finite and inside its stroke";
constexpr auto invalidStep = "Expected a finite force, positive time and positive substep count";
constexpr auto overflow = "Slide step exceeds the numeric range";

double magnitude(Vec3 v) { return std::hypot(v.x, v.y, v.z); }

bool nonnegative(double value) { return std::isfinite(value) && value >= 0; }
} // namespace

Slide::Slide(SlideJoint joint) : joint_(joint) {
    const double axisLength = magnitude(joint.axis);
    if (!std::isfinite(axisLength) || axisLength <= 0 ||
        !std::isfinite(joint.mass.si) || joint.mass.si <= 0 ||
        !std::isfinite(joint.minLimit.si) || !std::isfinite(joint.maxLimit.si) ||
        joint.minLimit.si > joint.maxLimit.si ||
        !std::isfinite(joint.springFreeLen.si) || !nonnegative(joint.springRate.si) ||
        !nonnegative(joint.damping.si) || !nonnegative(joint.friction) ||
        !nonnegative(joint.restitution) || joint.restitution > 1) {
        throw std::invalid_argument(invalidJoint);
    }
    joint_.axis = joint.axis / axisLength;
    reset(joint.minLimit);
}

void Slide::reset(Length position, Velocity velocity) {
    if (!std::isfinite(position.si) || !std::isfinite(velocity.si) ||
        position.si < joint_.minLimit.si || position.si > joint_.maxLimit.si) {
        throw std::invalid_argument(invalidPose);
    }
    const double spring = joint_.springRate.si * (joint_.springFreeLen.si - position.si);
    if (!std::isfinite(spring)) throw std::overflow_error(overflow);
    state_ = SlideState{.position = position, .velocity = velocity, .springForce = Force{spring}};
}

const SlideState& Slide::step(Time dt, Force axialForce, int substeps) {
    return integrate(dt, axialForce.si, {}, substeps);
}

const SlideState& Slide::step(Time dt, Force axialForce, Vec3 gravityMS2, int substeps) {
    const auto load = joint_.axis * axialForce.si + gravityMS2 * joint_.mass.si;
    return stepWorld(dt, {Force{load.x}, Force{load.y}, Force{load.z}}, substeps);
}

const SlideState& Slide::stepWorld(Time dt, Force3 external, int substeps) {
    const Vec3 load{external.x.si, external.y.si, external.z.si};
    const double axial = dot(load, joint_.axis);
    return integrate(dt, axial, joint_.axis * axial - load, substeps);
}

const SlideState& Slide::integrate(Time dt, double axial, Vec3 reaction, int substeps) {
    const double normal = magnitude(reaction);
    if (substeps <= 0 || !std::isfinite(dt.si) || dt.si <= 0 ||
        !std::isfinite(axial) || !std::isfinite(normal)) {
        throw std::invalid_argument(invalidStep);
    }
    const double h = dt.si / substeps;
    const double m = joint_.mass.si;
    const double k = joint_.springRate.si;
    const double rest = joint_.springFreeLen.si;
    const double c = joint_.damping.si;
    const double lower = joint_.minLimit.si;
    const double upper = joint_.maxLimit.si;
    const double effectiveMass = m + h * (c + h * k);
    const double maxFrictionImpulse = h * joint_.friction * normal;
    if (h == 0 || !std::isfinite(effectiveMass) || !std::isfinite(maxFrictionImpulse)) {
        throw std::overflow_error(overflow);
    }

    auto next = state_;
    next.guideReaction = {Force{reaction.x}, Force{reaction.y}, Force{reaction.z}};
    for (int i = 0; i < substeps; ++i) {
        const double x = next.position.si;
        const double v = next.velocity.si;
        // With the guide's other five DOFs eliminated the XPBD spring
        // multiplier is lambda = -h²[k(x_next - rest) + c v_next].
        // Solve that scalar constraint and the dry-friction impulse together.
        const double predicted = m * v + h * (axial + k * (rest - x));
        const double drag = -std::clamp(predicted, -maxFrictionImpulse, maxFrictionImpulse);
        const double freeSpeed = (predicted + drag) / effectiveMass;
        const double travel = freeSpeed * h;
        if (!std::isfinite(travel)) throw std::overflow_error(overflow);

        double correctedSpeed = freeSpeed;
        double finalSpeed = freeSpeed;
        double stopForce = 0;
        next.contact = Stop::none;
        if ((freeSpeed < 0 && travel <= lower - x) || (freeSpeed > 0 && travel >= upper - x)) {
            const double bound = freeSpeed < 0 ? lower : upper;
            next.contact = freeSpeed < 0 ? Stop::lower : Stop::upper;
            next.position = Length{bound};
            correctedSpeed = (bound - x) / h;
            // A resting body subject to sustained preload must not bounce.
            const bool impact = lower < upper && (bound != x || (freeSpeed > 0 ? v > 0 : v < 0));
            finalSpeed = impact ? -joint_.restitution * freeSpeed : 0;
            // Hard-limit XPBD multiplier / h² plus velocity-level impulse / h.
            // Evaluate in velocity units to avoid cancellation near a held stop.
            const double stopImpulse = effectiveMass * (correctedSpeed - freeSpeed)
                                     + m * (finalSpeed - correctedSpeed);
            stopForce = stopImpulse / h;
        } else {
            next.position = Length{std::clamp(x + travel, lower, upper)};
        }
        next.velocity = Velocity{finalSpeed};
        next.springForce = Force{k * (rest - next.position.si)};
        next.dampingForce = Force{-c * correctedSpeed};
        next.frictionForce = Force{drag / h};
        next.stopForce = Force{stopForce};
        const double support = normal == 0 ? std::abs(stopForce) : std::hypot(normal, stopForce);
        if (!std::isfinite(support) || !std::isfinite(next.springForce.si) ||
            !std::isfinite(next.dampingForce.si) || !std::isfinite(next.frictionForce.si)) {
            throw std::overflow_error(overflow);
        }
        next.peakReactionForce = Force{std::max(next.peakReactionForce.si, support)};
    }
    state_ = next;
    return state_;
}

} // namespace cad::physics
