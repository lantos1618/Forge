#include "cad/mechanism.hpp"

#include <cmath>
#include <iostream>
#include <limits>
#include <stdexcept>

namespace {
using namespace cad::mechanism;
constexpr Config rig{
    .pivot={0,0}, .roller={0,0.052}, .boxMin={0.009,0.0345}, .boxMax={0.034,0.0595},
    .radius=0.006, .inertia=0.00008, .mass=0.024, .minAngle=-0.73, .maxAngle=0.1,
    .minTravel=0, .maxTravel=0.030, .springRate=220, .restTravel=0,
    .slideDamping=2.7, .hingeDamping=0.0018, .friction=0.1,
};
constexpr Point grip{0,0.09}, target{0.06,0.07};
constexpr double settleTime=0.20, observationTime=0.02, firstReturn=0.01;
constexpr double initialGap=0.003, blockedTravel=0.010, smallMove=0.001;
constexpr double outOfPath=0.08, volumeOverlap=0.005;
constexpr double offsetPivot=0.040, raisedFace=0.080;
constexpr double stressPull=1, zero=1e-10, geometricTolerance=1e-8;
constexpr double forceTolerance=1e-5, torqueTolerance=1e-6;
constexpr double releaseTolerance=2e-5;
constexpr int coarseSteps=40, mediumSteps=80, fineSteps=160;
constexpr auto mismatch="Unexpected coupled hinge/slide response";
constexpr auto badInput="Accepted invalid mechanism input";
constexpr auto passed="Mechanism passed: clearance, contact, force balance, release, limits and convergence";
constexpr auto nanValue=std::numeric_limits<double>::quiet_NaN();

void check(bool ok) { if (!ok) throw std::runtime_error(mismatch); }
void near(double actual, double expected, double tolerance=zero) {
    if (std::abs(actual-expected)<=tolerance) return;
    std::cerr << actual << " vs " << expected << '\n';
    throw std::runtime_error(mismatch);
}
template<typename F> void rejects(F f) {
    try { f(); } catch (const std::invalid_argument&) { return; }
    throw std::runtime_error(badInput);
}
State hold(System& mechanism, Point goal=target) {
    mechanism.grab(grip);
    mechanism.drag(goal);
    mechanism.step(settleTime);
    return mechanism.step(observationTime);
}

void separated() {
    System free(rig);
    near(free.state().gap,initialGap);
    const auto small=hold(free,{smallMove,grip.y});
    check(small.angle<0 && small.gap>0);
    near(small.contactForce,0);
    near(small.travel,0);

    // The same pointer path must miss a face shifted beyond the sweep.
    auto c=rig;
    c.boxMin.y+=outOfPath;
    c.boxMax.y+=outOfPath;
    System miss(c);
    const auto lifted=hold(miss);
    check(lifted.angle<small.angle);
    near(lifted.travel,0);
    near(lifted.contactForce,0);

    // Disjoint 3D bodies can overlap in XY, including at startup.
    c=rig;
    c.boxMin.x=volumeOverlap;
    rejects([&] { System invalid(c); });
    c.contactEnabled=false;
    System separatePlanes(c);
    const auto away=hold(separatePlanes);
    near(away.travel,0);
    near(away.contactForce,0);
    near(away.angle,lifted.angle);
}

void loaded() {
    System drive(rig);
    const auto s=hold(drive);
    check(s.angle<0 && s.travel>0 && s.travel<rig.maxTravel && s.contactForce>0);
    near(s.gap,0,geometricTolerance);
    near(s.travel+initialGap,-rig.roller.y*std::sin(s.angle),geometricTolerance);
    near(s.springForce,-rig.springRate*s.travel);
    near(s.contactForce,-s.springForce,forceTolerance);
    near(s.contactTorque,-s.grabTorque,torqueTolerance);

    // With no tangential friction the hinge impulse must have exactly
    // the opposite linear force's moment about the pivot.
    auto smooth=rig;
    smooth.friction=0;
    System frictionless(smooth);
    const auto balanced=hold(frictionless);
    near(balanced.contactTorque,balanced.contactForce*rig.roller.y*std::cos(balanced.angle),torqueTolerance);

    auto stiff=rig;
    stiff.springRate*=2;
    System harder(stiff);
    const auto stiffResult=hold(harder);
    check(stiffResult.travel<s.travel && stiffResult.contactForce>s.contactForce);

    drive.release();
    const auto moving=drive.step(firstReturn);
    check(moving.travel>0 && moving.travel<s.travel && moving.velocity<0 && moving.angularVelocity>0);
    near(moving.grabTorque,0);
    drive.step(settleTime);
    const auto returned=drive.step(observationTime);
    near(returned.travel,0);
    near(returned.springForce,0);
    near(returned.contactForce,0);
    check(returned.gap>0);
    drive.reset();
    near(drive.state().angle,0);
    near(drive.state().gap,initialGap);
}

void blockedAndRapid() {
    auto c=rig;
    c.maxTravel=blockedTravel;
    System jam(c);
    const auto held=hold(jam,{stressPull,grip.y});
    near(held.travel,c.maxTravel);
    near(held.gap,0,geometricTolerance);
    check(held.contactForce>-held.springForce && held.angle>c.minAngle);
    near(held.grabTorque,-held.contactTorque,torqueTolerance);

    // A rapid reversal separates the contact. It cannot pull the carriage.
    jam.drag({-stressPull,grip.y});
    const auto reversed=jam.step(firstReturn);
    check(reversed.gap>0 && reversed.contactForce>=0 && reversed.travel>0);
    const auto end=jam.step(settleTime);
    near(end.angle,c.maxAngle);
    near(end.travel,0);

    // No moment arm, no torque, even with a pointer far from the model.
    jam.reset();
    jam.grab(c.pivot);
    jam.drag(target);
    near(jam.step(observationTime).angle,0);

    // With the hinge to the right of the pin, its arc turns into the
    // carriage faster than the linearized tangential velocity predicts.
    auto offset=rig;
    offset.pivot.x=offsetPivot;
    offset.boxMax.y=raisedFace;
    System curved(offset);
    curved.grab({offsetPivot,grip.y});
    curved.drag({target.x+offsetPivot,target.y});
    const auto hit=curved.step(observationTime);
    check(hit.travel>0 && hit.contactForce>0 && hit.gap>=-geometricTolerance);
}

void convergence() {
    auto c=rig;
    c.friction=0;
    System compressed(c);
    hold(compressed);
    compressed.release();
    auto at=[&](int count) {
        auto trial=compressed;
        for (int i=0;i<count;++i) trial.step(firstReturn/count);
        return trial.state().travel;
    };
    const double coarse=at(coarseSteps), middle=at(mediumSteps), fine=at(fineSteps);
    check(std::abs(middle-fine)<std::abs(coarse-middle));
    near(middle,fine,releaseTolerance);
}

void invalid() {
    auto c=rig;
    c.inertia=0;
    rejects([&] { System invalid(c); });
    c=rig;
    c.friction=-1;
    rejects([&] { System invalid(c); });
    System valid(rig);
    rejects([&] { valid.grab({nanValue,0}); });
    rejects([&] { valid.step(0); });
    rejects([&] { valid.step(nanValue); });
    near(valid.state().gap,initialGap);
}
} // namespace

int main() {
    separated();
    loaded();
    blockedAndRapid();
    convergence();
    invalid();
    std::cout << passed << '\n';
}
