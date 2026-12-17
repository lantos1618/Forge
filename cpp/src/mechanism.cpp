#include "cad/mechanism.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <optional>
#include <stdexcept>

namespace cad::mechanism {
namespace {
constexpr double maxFrame = 10;                 // s, bound work on invalid input
constexpr double maxStep = 0.00025;            // s
constexpr double maxGrabPhase = 0.15;          // natural frequency × step
constexpr double maxSweepAngle = 0.005;        // rad, bound linearization error
constexpr double maxRadiusFraction = 0.25;     // linear travel near the patch
constexpr double overlapTolerance = 1e-8;      // m, mesh roundoff at setup
constexpr double slipTolerance = 1e-10;        // m/s
constexpr int maxAttempts = 500000;
constexpr int frictionIterations = 30;
constexpr auto badConfig = "Invalid hinge, follower, slide or contact configuration";
constexpr auto overlap = "Follower overlaps the carriage at the design pose";
constexpr auto badPoint = "Expected a finite grab point";
constexpr auto badStep = "Step duration must be positive and at most ten seconds";
constexpr auto failed = "Mechanism step exceeds the integration range";

bool finite(Point p) { return std::isfinite(p.x) && std::isfinite(p.y); }
Point operator-(Point a, Point b) { return {a.x-b.x,a.y-b.y}; }
Point operator+(Point a, Point b) { return {a.x+b.x,a.y+b.y}; }
Point operator*(Point a, double b) { return {a.x*b,a.y*b}; }
double length(Point a) { return std::hypot(a.x,a.y); }
double cross(Point r, Point f) { return r.x*f.y - r.y*f.x; }
Point rotate(Point a, double angle) {
    const double c=std::cos(angle), s=std::sin(angle);
    return {a.x*c-a.y*s,a.x*s+a.y*c};
}

// Generalized coordinates are hinge angle and slide displacement. A positive
// impulse pushes the carriage along n and the lever oppositely at the patch.
struct Pair { double hinge, slide; };
double dot(Pair a, Pair b) { return a.hinge*b.hinge+a.slide*b.slide; }
struct Patch { double gap; Pair normal, tangent; };

Patch patch(const Config& c, const State& s) {
    const auto arm=rotate(c.roller-c.pivot,s.angle);
    const auto center=c.pivot+arm-Point{s.travel,0};
    const Point closest{std::clamp(center.x,c.boxMin.x,c.boxMax.x),
                        std::clamp(center.y,c.boxMin.y,c.boxMax.y)};
    const auto delta=closest-center;
    const double distance=length(delta);
    if (distance==0) {
        // Only possible at invalid setup or when the Z ranges are disjoint.
        const double depth=std::min({center.x-c.boxMin.x,c.boxMax.x-center.x,
                                    center.y-c.boxMin.y,c.boxMax.y-center.y});
        return {-c.radius-depth,{},{}};
    }
    const auto n=delta*(1/distance);
    const Point t{-n.y,n.x};
    return {distance-c.radius, {-cross(arm,n),n.x}, {-cross(arm+n*c.radius,t),t.x}};
}

struct Coordinates {
    Pair free, lower, upper, effectiveMass;
    Pair velocity(Pair slope={}, double impulse=0) const {
        return {std::clamp(free.hinge+slope.hinge*impulse,lower.hinge,upper.hinge),
                std::clamp(free.slide+slope.slide*impulse,lower.slide,upper.slide)};
    }
};
struct Result {
    Pair velocity;
    double normalImpulse{}, hingeImpulse{};
};

// With tangent impulse = ratio × normal impulse, the joint-limited closing
// speed is piecewise linear in the normal impulse. Each joint has just two
// breakpoints. Solving on these intervals respects even a blocked carriage
// without losing the reaction back into the hinge.
std::optional<Result> impulse(const Coordinates& q, Patch p, double target, double ratio) {
    const Pair row{p.normal.hinge+ratio*p.tangent.hinge,p.normal.slide+ratio*p.tangent.slide};
    const Pair slope{row.hinge/q.effectiveMass.hinge,row.slide/q.effectiveMass.slide};
    std::array<double,4> boundaries{};
    auto end=boundaries.begin();
    auto add=[&](double value, double direction, double lower, double upper) {
        if (direction==0) return;
        for (double bound : {lower,upper}) {
            const double at=(bound-value)/direction;
            if (at>0 && std::isfinite(at)) *end++=at;
        }
    };
    add(q.free.hinge,slope.hinge,q.lower.hinge,q.upper.hinge);
    add(q.free.slide,slope.slide,q.lower.slide,q.upper.slide);
    std::sort(boundaries.begin(),end);
    double lo=0, lowSpeed=dot(p.normal,q.velocity());
    for (auto it=boundaries.begin();it!=end;++it) {
        const double hi=*it;
        const double highSpeed=dot(p.normal,q.velocity(slope,hi));
        if (highSpeed>=target) {
            const double lambda=lo+(hi-lo)*(target-lowSpeed)/(highSpeed-lowSpeed);
            return Result{q.velocity(slope,lambda),lambda,row.hinge*lambda};
        }
        lo=hi;
        lowSpeed=highSpeed;
    }
    return {};
}

Result solve(const Coordinates& q, Patch p, const Config& c, double target) {
    // An open gap allows closing motion until contact within this step. A
    // separating velocity never generates a normal or a friction impulse.
    const auto free=q.velocity();
    if (!c.contactEnabled || dot(p.normal,free)>=target) return {free};
    auto normal=impulse(q,p,target,0);
    if (!normal) throw std::overflow_error(failed);
    const double slip=dot(p.tangent,normal->velocity);
    if (c.friction==0 || std::abs(slip)<slipTolerance) return *normal;

    // Try sliding on the boundary of the Coulomb cone. If that would
    // reverse slip or jam the pair, solve for sticking inside the cone.
    double lo=0, hi=-std::copysign(c.friction,slip);
    for (int iteration=0;iteration<frictionIterations;++iteration) {
        const double ratio=iteration==0 ? hi : (lo+hi)/2;
        const auto trial=impulse(q,p,target,ratio);
        if (!trial) { hi=ratio; continue; }
        const double next=dot(p.tangent,trial->velocity);
        if (std::abs(next)<slipTolerance) return *trial;
        if (next*slip>0) {
            if (iteration==0) return *trial;
            lo=ratio;
            normal=trial;
        } else hi=ratio;
    }
    return *normal;
}

double pointerTorque(const Config& c, const State& s, Point local, Point target) {
    const auto arm=rotate(local,s.angle);
    const auto error=target-(c.pivot+arm);
    const double reach=length(arm);
    // A bounded Cartesian spring and critical damping at the grabbed point.
    // A radial pull through the pivot has no moment arm.
    const double distance=length(error);
    const double stiffness=distance*c.grabStiffness>c.grabMaxForce ? c.grabMaxForce/distance : c.grabStiffness;
    const double damping=2*reach*std::sqrt(c.inertia*c.grabStiffness);
    const double bound=reach*c.grabMaxForce;
    return std::clamp(stiffness*cross(arm,error)-damping*s.angularVelocity,-bound,bound);
}

Coordinates predict(const Config& c, const State& s, double grab, double h) {
    // Backward Euler for spring and viscous loads. Fold their velocity
    // derivatives into the mass before solving the two contact rows.
    const Pair mass{c.inertia+h*c.hingeDamping,c.mass+h*(c.slideDamping+h*c.springRate)};
    return {{(c.inertia*s.angularVelocity+h*grab)/mass.hinge,
             (c.mass*s.velocity+h*s.springForce)/mass.slide},
            {(c.minAngle-s.angle)/h,(c.minTravel-s.travel)/h},
            {(c.maxAngle-s.angle)/h,(c.maxTravel-s.travel)/h},mass};
}
} // namespace

System::System(Config c) : config_(c) {
    for (double value : {c.radius,c.inertia,c.mass,c.minAngle,c.maxAngle,c.minTravel,c.maxTravel,
                         c.springRate,c.restTravel,c.slideDamping,c.hingeDamping,c.friction,
                         c.grabStiffness,c.grabMaxForce}) {
        if (!std::isfinite(value)) throw std::invalid_argument(badConfig);
    }
    if (!finite(c.pivot) || !finite(c.roller) || !finite(c.boxMin) || !finite(c.boxMax) ||
        c.boxMin.x>=c.boxMax.x || c.boxMin.y>=c.boxMax.y || c.radius<=0 ||
        c.mass<=0 || c.inertia<=0 || c.minAngle>0 || c.maxAngle<0 ||
        c.minTravel>0 || c.maxTravel<0 || c.springRate<0 || c.slideDamping<0 ||
        c.hingeDamping<0 || c.friction<0 || c.grabStiffness<=0 || c.grabMaxForce<=0)
        throw std::invalid_argument(badConfig);
    reset();
    if (!std::isfinite(state_.gap) || !std::isfinite(state_.springForce))
        throw std::invalid_argument(badConfig);
    if (c.contactEnabled && state_.gap < -overlapTolerance) throw std::invalid_argument(overlap);
}

void System::reset() {
    held_=false;
    state_={};
    state_.springForce=config_.springRate*config_.restTravel;
    state_.gap=patch(config_,state_).gap;
}

void System::grab(Point world) {
    if (!finite(world)) throw std::invalid_argument(badPoint);
    localGrab_=rotate(world-config_.pivot,-state_.angle);
    target_=world;
    held_=true;
}
void System::drag(Point target) {
    if (!finite(target)) throw std::invalid_argument(badPoint);
    target_=target;
}
void System::release() {
    held_=false;
    state_.grabTorque=0;
}

State System::step(double seconds) {
    if (!std::isfinite(seconds) || seconds<=0 || seconds>maxFrame)
        throw std::invalid_argument(badStep);
    const auto& c=config_;
    const double arm=length(c.roller-c.pivot);
    const double frequency=held_ ? length(localGrab_)*std::sqrt(c.grabStiffness/c.inertia) : 0;
    const double dt=frequency>0 ? std::min(maxStep,maxGrabPhase/frequency) : maxStep;
    State s=state_;
    auto contact=patch(c,s);
    double normal=0, hinge=0, grab=0, left=seconds;
    int attempts=0;
    while (left>0) {
        const double torque=held_ ? pointerTorque(c,s,localGrab_,target_) : 0;
        // Don't leave a roundoff-sized final step after a long batch.
        double h=left<=dt ? left : std::min(dt,left/2);
        for (;;) {
            if (++attempts>maxAttempts || !(h>0)) throw std::overflow_error(failed);
            const auto q=predict(c,s,torque,h);
            auto response=solve(q,contact,c,-std::max(0.,contact.gap)/h);
            auto predictPose=[&] {
                State next=s;
                next.angularVelocity=response.velocity.hinge;
                next.velocity=response.velocity.slide;
                next.angle=std::clamp(s.angle+h*next.angularVelocity,c.minAngle,c.maxAngle);
                next.travel=std::clamp(s.travel+h*next.velocity,c.minTravel,c.maxTravel);
                return next;
            };
            auto next=predictPose();
            auto end=patch(c,next);
            // A rotating pin can curve into the box even if its tangent
            // clears it. Tighten the normal speed using the actual end gap,
            // then recompute BOTH impulses. Never snap either pose to fit.
            if (c.contactEnabled && end.gap < -overlapTolerance) {
                const double corrected=dot(contact.normal,response.velocity)-end.gap/h;
                response=solve(q,contact,c,corrected);
                next=predictPose();
                end=patch(c,next);
            }
            const double rotation=std::abs(next.angularVelocity)*h, sweep=arm*rotation+std::abs(next.velocity)*h;
            if (c.contactEnabled && (end.gap < -overlapTolerance || rotation>maxSweepAngle ||
                sweep>std::max(contact.gap,c.radius*maxRadiusFraction))) {
                h/=2;
                continue;
            }
            s=next;
            contact=end;
            s.springForce=c.springRate*(c.restTravel-s.travel);
            normal+=response.normalImpulse;
            hinge+=response.hingeImpulse;
            grab+=torque*h;
            left-=h;
            break;
        }
    }
    s.contactForce=normal/seconds;
    s.contactTorque=hinge/seconds;
    s.grabTorque=grab/seconds;
    s.gap=contact.gap;
    for (double value : {s.angle,s.angularVelocity,s.travel,s.velocity,s.springForce,
                         s.contactForce,s.contactTorque,s.grabTorque,s.gap})
        if (!std::isfinite(value)) throw std::overflow_error(failed);
    return state_=s;
}
} // namespace cad::mechanism
