#include "cad/mechanism.hpp"

#include <cmath>
#include <iostream>
#include <limits>
#include <source_location>
#include <stdexcept>

namespace {
using namespace cad;
using namespace cad::literals;
using namespace cad::mechanism;
constexpr Material metal{.density=2700_kg_m3, .friction=0.15};
constexpr auto side=20_mm, half=side/2;
constexpr double settle=0.30, distanceTolerance=30e-6, velocityTolerance=1e-3, angleTolerance=0.002;
constexpr double nanValue=std::numeric_limits<double>::quiet_NaN();
constexpr auto mismatch="Unexpected 3D mechanism result";
constexpr auto badInput="Accepted invalid mechanism input";
constexpr auto passed="Mechanism passed: 3D contact, cutouts, free fall, momentum, oblique hinge and slide, spring return";
constexpr Vec3 gravity{0,0,-9.81};

void check(bool condition, std::source_location where=std::source_location::current()) {
    if (condition) return;
    std::cerr << where.function_name() << " line " << where.line() << '\n';
    throw std::runtime_error(mismatch);
}
void near(double actual,double expected,double tolerance=distanceTolerance,
          std::source_location where=std::source_location::current()) {
    if (std::abs(actual-expected)<=tolerance) return;
    std::cerr << actual << " vs " << expected << '\n';
    check(false,where);
}
template<typename F> void rejects(F fn) {
    try { fn(); } catch (const std::invalid_argument&) { return; }
    throw std::runtime_error(badInput);
}
Solid3D cube(Length x={},Length y={},Length z={}) {
    return b::rect(side,side).extrude(side).material(metal).at(x,y,z-half);
}
BodyId ground(AssemblyBuilder& builder) {
    const auto base=builder.add(cube(-100_mm));
    builder.constrain(Mate::fix(base));
    return base;
}

void cutout() {
    // Three identical bodies fall together. One strikes the rim and another
    // passes through the hole with the same trajectory as the outside body.
    constexpr auto height=60_mm, rim=32_mm, outside=90_mm;
    constexpr double beforeHit=0.05, afterHit=0.13;
    AssemblyBuilder builder;
    const auto plate=b::rect(100_mm,100_mm).cut(b::rect(30_mm,30_mm)).extrude(6_mm).material(metal).on(-6_mm);
    const auto support=builder.addGroup({cube(-90_mm),plate});
    builder.constrain(Mate::fix(support));
    const auto through=builder.add(cube(0_mm,0_mm,height));
    const auto resting=builder.add(cube(rim,0_mm,height));
    const auto falling=builder.add(cube(outside,0_mm,height));
    System world(builder.build(),Config{.gravity=gravity});
    const auto& airborne=world.step(beforeHit);
    check(airborne.contacts.empty());
    near(airborne.bodies[falling].velocity.z,gravity.z*beforeHit,velocityTolerance);
    const auto& state=world.step(afterHit);
    const auto& body=state.bodies[resting];
    near(body.translation.z,(half-height).si);
    near(norm(body.velocity),0,velocityTolerance);
    near(norm(state.bodies[support].translation),0);
    near(state.bodies[through].translation.z,state.bodies[falling].translation.z);
    check(state.bodies[through].translation.z < -height.si);
    check(state.contacts.size()==1);
    const auto& c=state.contacts.front();
    check((c.a==support && c.childA==1 && c.b==resting && c.childB==0) ||
          (c.b==support && c.childB==1 && c.a==resting && c.childA==0));
    near(std::abs(c.normal.z),1,angleTolerance);
    near(c.point.z,0);
    world.reset();
    near(norm(world.state().bodies[resting].translation),0);
    check(world.state().contacts.empty());
}

void clearance(Length obstacleZ) {
    // The same X sweep must stop at the near face or pass below the obstacle.
    constexpr auto start=-40_mm, goal=35_mm;
    AssemblyBuilder builder;
    const auto anchor=ground(builder);
    const auto obstacle=builder.add(cube(0_mm,0_mm,obstacleZ));
    builder.constrain(Mate::fix(obstacle));
    const auto moving=builder.add(cube(start));
    const Link track{Kind::Slide,anchor,moving,{1,0,0},{},0,0.10};
    System world(builder.build(),Config{.joints={track}});
    world.grab(moving,{start.si,0,0});
    world.drag({goal.si,0,0});
    const auto& state=world.step(settle);
    const bool hit=obstacleZ<side;
    near(state.joints.front().position,((hit ? -side : goal)-start).si);
    check(state.contacts.empty()!=hit);
    if (hit) {
        const auto& contact=state.contacts.front();
        near(std::abs(contact.normal.x),1,angleTolerance);
        near(contact.point.x,-half.si);
    }
}

void momentum() {
    // No joints or contact list. A free body strikes a second one along Z.
    constexpr double launchTime=0.003, coast=0.05;
    AssemblyBuilder builder;
    const auto striker=builder.add(cube());
    const auto target=builder.add(cube(0_mm,0_mm,40_mm));
    System world(builder.build(),{});
    world.grab(striker,{});
    world.drag({0,0,0.035});
    const auto& start=world.step(launchTime);
    const auto speed=start.bodies[striker].velocity.z;
    check(speed>0 && start.contacts.empty());
    world.release();
    const auto& end=world.step(coast);
    check(end.bodies[target].velocity.z>0);
    near(end.bodies[striker].velocity.z+end.bodies[target].velocity.z,speed,velocityTolerance);
    check(end.bodies[striker].translation.z-end.bodies[target].translation.z<=side.si+distanceTolerance);
}

void inclinedSlide() {
    constexpr double limit=0.035, rate=200, damping=3;
    const Vec3 axis{0,1,1};
    const auto unit=axis/norm(axis);
    AssemblyBuilder builder;
    const auto anchor=ground(builder), moving=builder.add(cube());
    const Link track{Kind::Slide,anchor,moving,axis,{},0,limit,damping,rate};
    System world(builder.build(),Config{.joints={track}});
    world.grab(moving,{});
    world.drag(unit*0.030);
    const auto& held=world.step(settle);
    const auto spring=held.joints.front();
    check(spring.position>0.020 && spring.position<0.030);
    near(norm(held.bodies[moving].translation-unit*spring.position),0);
    near(spring.springForce,-rate*spring.position);
    world.drag(unit*0.050);
    near(world.step(settle).joints.front().position,limit);
    world.release();
    near(world.step(settle).joints.front().position,0);
}

void obliqueHinge() {
    constexpr double angle=0.35, limit=0.7;
    constexpr Vec3 pivot{0.020,0.010,0.030}, grip{0.020,0.010,0.080}, axis{1,1,0};
    const auto unit=axis/norm(axis);
    const auto goal=[&](double radians) {
        resolver::Pose transform{pivot,resolver::Quaternion::fromRotationVector(unit*radians)};
        return transform.apply(grip-pivot);
    };
    AssemblyBuilder builder;
    const auto anchor=ground(builder), moving=builder.add(cube(20_mm,10_mm,80_mm));
    const Link hinge{Kind::Hinge,anchor,moving,axis,pivot,-limit,limit};
    System world(builder.build(),Config{.joints={hinge}});
    world.grab(moving,grip);
    world.drag(goal(angle));
    const auto& state=world.step(settle);
    near(state.joints.front().position,angle,angleTolerance);
    const auto& pose=state.bodies[moving];
    const resolver::Pose transformed{pose.translation,pose.rotation};
    near(norm(transformed.apply(pivot)-pivot),0);
    near(norm(transformed.apply(grip)-goal(angle)),0);
    world.drag(goal(2*limit));
    near(world.step(settle).joints.front().position,limit,angleTolerance);
    world.reset();
    near(world.state().joints.front().position,0,angleTolerance);
    rejects([&] { world.grab(anchor,{}); });
    rejects([&] { world.drag({0,0,nanValue}); });
    rejects([&] { world.step(0); });
    rejects([&] { world.step(nanValue); });
    auto invalid=hinge;
    invalid.axis={};
    rejects([&] { System bad(builder.build(),Config{.joints={invalid}}); });
}
} // namespace

int main() {
    cutout();
    clearance(0_mm);
    clearance(24_mm);
    momentum();
    inclinedSlide();
    obliqueHinge();
    std::cout << passed << '\n';
}
