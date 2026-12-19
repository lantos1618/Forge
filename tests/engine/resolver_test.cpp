#include "cad/resolver.hpp"

#include <cmath>
#include <iostream>
#include <limits>
#include <numbers>
#include <stdexcept>

namespace {
using cad::Vec3;
using namespace cad::resolver;
constexpr Vec3 x{1,0,0}, y{0,1,0}, z{0,0,1};
constexpr double tolerance = 1e-8;
constexpr double offset = 0.03;
constexpr Pose ground{.fixed=true};
constexpr Vec3 start{0.020,-0.032,0.052};
constexpr Constraint planeX{Kind::flush,0,1,offset*x,x,{},-x};
constexpr Constraint planeY{Kind::coplanar,0,1,{},y,{},y};
constexpr Constraint planeZ{Kind::flush,0,1,{},z,{},z};
constexpr Constraint origin{Kind::point,0,1};
constexpr Constraint radius{Kind::distance,0,1,{},{},{},{},offset};
constexpr Constraint coaxial{Kind::concentric,0,1,offset*y,2*x,{},-3*x};

void require(bool pass, const char* reason) {
    if (!pass) throw std::runtime_error(reason);
}

void report(Result r, int dof) {
    require(r.converged && r.degreesOfFreedom == dof && r.residualNorm < tolerance,
            "Unexpected convergence, residual or degrees of freedom");
}

template<class F> void rejects(F f) {
    try { f(); }
    catch (const std::invalid_argument&) { return; }
    throw std::runtime_error("Accepted invalid resolver input");
}

Pose skew() { return {start,Quaternion::fromRotationVector({0.27,-0.41,0.13})}; }

void planes() {
    std::vector<Pose> poses{ground,skew()};
    auto slider = solve(poses,{planeX,planeY,planeX});
    report(slider,1);
    require(cad::norm(poses[1].rotate(x)-x) < tolerance &&
            cad::norm(poses[1].rotate(y)-y) < tolerance,"Orientation recovery");
    require(std::abs(poses[1].translation.x-offset) < tolerance &&
            std::abs(poses[1].translation.y) < tolerance,"Slide normal position");
    require(poses[0].translation == Vec3{} && poses[0].rotate(x) == x,"Moved fixed pose");
    report(solve(poses,{planeX,planeY,planeZ}),0);
    require(cad::norm(poses[1].translation-offset*x) < tolerance,"Fully constrained position");
    poses[1] = skew();
    const auto full = solve(poses,{planeX,planeY,planeZ});
    report(full,0);
    require(full.iterations > 0,"Skipped LM updates");
    std::cout << "Assembly: " << full.iterations << " iterations, residual "
              << full.residualNorm << ", slide DOF " << slider.degreesOfFreedom << '\n';
    poses[1] = {};
    report(solve(poses,{{Kind::flush,0,1,{},x,{},y}}),3);
    require(cad::norm(cad::cross(poses[1].rotate(y),x)) < tolerance,"Perpendicular initial normals");

    // At a half-turn about the diagonal all three nearest plane signs are
    // negative. That reflection is impossible, but a valid rotation exists.
    const auto diagonal = (x+y+z) / std::sqrt(3.0);
    const Pose reflectedStart{start,Quaternion::fromRotationVector(std::numbers::pi*diagonal)};
    poses = {ground,reflectedStart};
    report(solve(poses,{planeX,planeY,planeZ}),0);
    require(cad::norm(poses[1].translation-offset*x) < tolerance,"Recovered mirrored plane triple");
    require(poses[0].rotate(x) == x,"Plane branch change moved fixed pose");
    poses = {reflectedStart,ground};
    report(solve(poses,{planeX,planeY,planeZ}),0);
    require(poses[1].rotate(x) == x,"Plane branch change moved fixed second pose");
}

void joints() {
    std::vector<Pose> poses{ground,skew()};
    report(solve(poses,{coaxial}),2);
    require(cad::norm(cad::cross(poses[1].translation-offset*y,x)) < tolerance,
            "Concentric offset");
    require(cad::norm(cad::cross(poses[1].rotate(x),x)) < tolerance,"Concentric axis");
    poses[1] = {};
    report(solve(poses,{radius}),5);
    require(std::abs(cad::norm(poses[1].translation)-offset) < tolerance,"Coincident distance start");
    auto zero = radius;
    zero.targetValue = 0;
    report(solve(poses,{zero}),3);
    poses[1] = skew();
    const Constraint a{Kind::point,0,1,offset*x,{},offset*x};
    const Constraint b{Kind::point,0,1,offset*y,{},offset*y};
    report(solve(poses,{origin,a,b}),0);
    require(cad::norm(poses[1].apply(offset*y)-offset*y) < tolerance,"Point mate with local anchor");
    poses = {skew(),{}};
    report(solve(poses,{origin,a,b}),6);
    require(cad::norm(poses[0].apply(offset*x)-poses[1].apply(offset*x)) < tolerance,
            "Unanchored pair");
    poses.push_back({});
    report(solve(poses,{origin,a,b}),12);
    report(solve(poses,{}),18);
    poses = {ground,ground};
    report(solve(poses,{origin}),0);
    require(!solve(poses,{radius}).converged,"Inconsistent fixed bodies");
}

void failures() {
    std::vector<Pose> poses{ground,skew()};
    const Pose initial = poses[1];
    auto conflict = planeX;
    conflict.localPtA = {};
    const auto failed = solve(poses,{planeX,conflict});
    require(!failed.converged && failed.degreesOfFreedom == -1 &&
            failed.residualNorm > tolerance,"Contradictory constraints");
    require(!solve(poses,{planeX,planeY,planeZ},1).converged,"Iteration limit");
    require(poses[1].translation == initial.translation && poses[1].rotate(x) == initial.rotate(x),
            "Failed solve changed poses");
    rejects([&]{ solve(poses,{{Kind::flush,0,1}}); });
    rejects([&]{ solve(poses,{{Kind::point,0,0}}); });
    rejects([&]{ solve(poses,{{Kind::point,0,2}}); });
    rejects([&]{ solve(poses,{{Kind::distance,0,1,{},{},{},{},-offset}}); });
    rejects([&]{ solve(poses,{},0); });
    rejects([&]{ solve(poses,{},5,std::numeric_limits<double>::quiet_NaN()); });
    poses[1].rotation = {0,0,0,0};
    rejects([&]{ solve(poses,{origin}); });
}
} // namespace

int main() {
    try {
        planes();
        joints();
        failures();
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
