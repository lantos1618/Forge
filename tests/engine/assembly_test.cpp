#include "cad/assembly.hpp"

#include <cmath>
#include <iostream>
#include <stdexcept>

namespace {
using namespace cad;
using namespace cad::literals;
constexpr auto failed = "Unexpected assembly result";
constexpr auto passed = "Assembly checks passed";
constexpr double tolerance = 1e-8;
constexpr Material aluminum{.density = 2700_kg_m3, .youngsModulus = 68.9_GPa};
constexpr SlideOptions guide{
    .axis = Axis::X,
    .limits = {0_mm, 20_mm},
    .damping = 0.35_Ns_m,
    .spring = Spring{.rate = 80_N_m, .freeLength = 30_mm},
};
constexpr auto dt = 1_ms;
constexpr auto force = 45_N;

void check(bool ok) {
    if (!ok) throw std::runtime_error(failed);
}
void near(double observed, double expected) {
    check(std::abs(observed - expected) < tolerance);
}
template<typename Function>
void rejects(Function fn) {
    try { fn(); } catch (const std::logic_error&) { return; }
    throw std::runtime_error(failed);
}

void enclosure() {
    const auto frame = b::rect(80_mm, 50_mm).cut(b::rect(60_mm, 30_mm)).extrude(3_mm).material(aluminum);
    const auto plate = b::rect(60_mm, 30_mm).extrude(3_mm).material(aluminum);
    const auto handle = b::rect(10_mm, 6_mm).extrude(4_mm).material(aluminum).on(plate.top());
    const auto bracket = b::rect(10_mm, 10_mm).extrude(3_mm).material(aluminum);
    AssemblyBuilder builder;
    const auto base = builder.add(frame);
    const auto cover = builder.addGroup({plate, handle});
    const auto left = builder.add(bracket);
    builder.constrain(Mate::fix(base));
    builder.constrain(Mate::flush(left, Face::Back, base, Face::Front));
    builder.constrain(Mate::flush(left, Face::Left, base, Face::Left));
    builder.constrain(Mate::flush(left, Face::Bottom, base, Face::Bottom));
    builder.constrain(Mate::coplanar(cover, Face::Back, base, Face::Back));
    const auto id = builder.addJoint(Joint::slide(base, cover, guide));
    const auto fixed = builder.addJoint(Joint::fixed(base, left));
    auto assembly = builder.build();
    const auto result = assembly.resolve();
    check(result.converged && result.degreesOfFreedom == 3 && assembly.constraints.size() == 4);
    near(assembly.poses[left].translation.x, -0.035);
    near(assembly.poses[left].translation.y, 0.030);
    near(assembly.poses[cover].translation.y, -0.010);
    const double movingKg = plate.massProperties().mass + handle.massProperties().mass;
    near(assembly.mass(cover), movingKg);
    near(assembly.mass(), movingKg + frame.massProperties().mass + bracket.massProperties().mass);
    auto slide = assembly.slide(id);
    const auto& response = slide.step(dt, force);
    const auto k = guide.spring.rate.si;
    const double expected = dt.si * (force.si + k * guide.spring.freeLength.si) /
                            (movingKg + dt.si * (guide.damping.si + k * dt.si));
    near(response.velocity.si, expected);
    rejects([&] { (void)assembly.slide(fixed); });
}

void childPlanesAndPayloads() {
    const auto cube = b::rect(10_mm, 10_mm).extrude(10_mm).material(aluminum);
    const double kg = cube.massProperties().mass;
    AssemblyBuilder builder;
    const auto guideId = builder.add(cube);
    const auto body = builder.addGroup({cube, cube.on(10_mm)});
    const auto payload = builder.add(cube.at(10_mm, 0_mm));
    builder.constrain(Mate::fix(guideId));
    builder.constrain(Mate::flush(body, Face::Top, guideId, Face::Bottom, 1, 0));
    builder.addJoint(Joint::fixed(body, payload));
    builder.addJoint(Joint::fixed(payload, body));
    const auto id = builder.addJoint(Joint::slide(guideId, body, {
        .axis = Axis::NegY, .limits = {0_mm, 150_mm},
    }));
    auto assembly = builder.build();
    check(assembly.resolve().converged);
    near(assembly.poses[body].translation.z, -0.020);
    auto slide = assembly.slide(id);
    const auto& state = slide.stepWorld(dt, {1_N, -1_N, 0_N});
    near(state.velocity.si, dt.si / (3 * kg));
    near(state.guideReaction.x.si, -1);
    builder.addJoint(Joint::fixed(guideId, payload));
    rejects([&] { (void)builder.build().slide(id); });
    near(assembly.slide(id).state().position.si, 0);
}

void invalidReferences() {
    const auto part = b::rect(10_mm, 10_mm).extrude(10_mm).material(aluminum);
    AssemblyBuilder builder;
    rejects([&] { builder.addGroup({}); });
    const auto a = builder.add(part), b = builder.add(part);
    rejects([&] { builder.constrain(Mate::fix(b + 1)); });
    rejects([&] { builder.constrain(Mate::flush(a, Face::Top, b, Face::Bottom, 1)); });
    rejects([&] { builder.addJoint(Joint::fixed(a, a)); });
    rejects([&] { builder.addJoint(Joint::fixed(a, b + 1)); });
    const auto slide = builder.addJoint(Joint::slide(a, b, guide));
    rejects([&] { (void)builder.build().slide(slide); });
}
} // namespace

int main() {
    enclosure();
    childPlanesAndPayloads();
    invalidReferences();
    std::cout << passed << '\n';
}
