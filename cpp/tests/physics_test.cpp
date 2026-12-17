#include "cad/physics.hpp"

#include <algorithm>
#include <cmath>
#include <fstream>
#include <iostream>
#include <limits>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
using namespace cad;
using namespace cad::physics;

constexpr double roundoff = 1e-11;
constexpr double historyError = 2e-6;
constexpr auto invalidResult = "Unexpected slide response";
constexpr auto invalidAccepted = "Slide accepted an invalid configuration or step";
constexpr auto passed = "Slide checks passed: free motion, oscillator, impact, friction, preload and release";
constexpr auto ticksColumn = "steps", gasColumn = "gas_N";
constexpr auto travelColumn = "travel_mm", speedColumn = "ram_speed_m_s";
constexpr auto traceReport = "Ram replay, force samples = ", releaseReport = ", release tick = ";
constexpr auto errorReport = ", max errors = ", travelUnits = " um, ", speedUnits = " m/s";
constexpr double tickSeconds = 112e-9;
constexpr int ticksPerUpdate = 16;
constexpr int expectedSamples = 44;
constexpr double millimetersPerMeter = 1000, micronsPerMeter = 1e6;
constexpr double tracePositionTolerance = 10e-6, traceVelocityTolerance = 0.01;

constexpr SlideJoint unitSlide{
    .mass = Mass{1}, .minLimit = Length{-1}, .maxLimit = Length{1},
};
constexpr SlideJoint ram{
    .mass = Mass{0.004429}, .minLimit = Length{0}, .maxLimit = Length{0.150},
    .springRate = Stiffness{10}, .springFreeLen = Length{-0.0005}, .damping = Damping{0.35},
};
constexpr SlideJoint cover{
    .mass = Mass{0.025}, .minLimit = Length{0}, .maxLimit = Length{0.020},
    .springRate = Stiffness{80}, .springFreeLen = Length{0.030}, .damping = Damping{0.35},
};

void check(bool ok) {
    if (!ok) throw std::runtime_error(invalidResult);
}
void near(double value, double expected, double tolerance = roundoff) {
    if (std::abs(value - expected) <= tolerance) return;
    std::cerr << value << " vs " << expected << '\n';
    throw std::runtime_error(invalidResult);
}
template<class F>
void rejects(F test) {
    try { test(); } catch (const std::invalid_argument&) { return; }
    throw std::runtime_error(invalidAccepted);
}

void freeAndSpringMotion() {
    Slide slider(unitSlide);
    const Time duration{0.1};
    const Velocity initialSpeed{0.4};
    slider.reset(Length{}, initialSpeed);
    const auto& state = slider.step(duration, Force{}, 16);
    near(state.position.si, duration.si * initialSpeed.si);
    near(state.velocity.si, initialSpeed.si);
    near(state.peakReactionForce.si, 0);

    // A unit mass under a Hooke spring, initially displaced and stationary.
    constexpr double omega = 10;
    constexpr double amplitude = 0.2;
    auto joint = unitSlide;
    joint.springRate = Stiffness{omega * omega * joint.mass.si};
    Slide oscillator(joint);
    const double exact = amplitude * std::cos(omega * duration.si);
    auto error = [&](int steps) {
        oscillator.reset(Length{amplitude});
        return std::abs(oscillator.step(duration, Force{}, steps).position.si - exact);
    };
    const double coarse = error(64);
    const double fine = error(256);
    check(fine < coarse / 3 && fine < 0.0003);
}

void impactAndReset() {
    auto joint = unitSlide;
    joint.restitution = 0.5;
    Slide slider(joint);
    const Time dt{0.1};
    const Velocity approach{2};
    for (double sign : {-1.0, 1.0}) {
        slider.reset(Length{sign * 0.9}, Velocity{sign * approach.si});
        const auto& hit = slider.step(dt, Force{});
        check(hit.contact == (sign > 0 ? Stop::upper : Stop::lower));
        near(hit.position.si, sign);
        near(hit.velocity.si, -sign * joint.restitution * approach.si);
        near(hit.stopForce.si * dt.si, joint.mass.si * (hit.velocity.si - sign * approach.si));
        const double peak = std::abs(hit.stopForce.si);
        const auto& away = slider.step(dt, Force{});
        check(away.contact == Stop::none);
        near(away.peakReactionForce.si, peak);
        near(away.stopForce.si, 0);
    }
    slider.reset(joint.maxLimit);
    near(slider.state().peakReactionForce.si, 0);
    const auto& held = slider.step(dt, Force{1}, 4);
    near(held.stopForce.si, -1);
    near(held.velocity.si, 0);
}

void frictionOnGuide() {
    auto joint = unitSlide;
    joint.axis = {0, 2, 0};
    joint.friction = 0.5;
    Slide slider(joint);
    const Time dt{0.01};
    slider.reset(Length{});
    const auto& stuck = slider.stepWorld(dt, {Force{}, Force{4}, Force{-10}});
    near(stuck.velocity.si, 0);
    near(stuck.frictionForce.si, -4);
    near(stuck.guideReaction.z.si, 10);
    near(stuck.peakReactionForce.si, 10);
    const auto& moving = slider.stepWorld(dt, {Force{}, Force{6}, Force{-10}});
    near(moving.velocity.si, dt.si);
    near(moving.frictionForce.si, -5);

    // Rotate the guide and double the mass. Transverse weight creates a
    // normal reaction and friction, axial weight adds to the drive.
    joint.mass = Mass{2};
    joint.axis = {0, 0, -1};
    Slide loaded(joint);
    loaded.reset(Length{});
    constexpr Vec3 gravity{0, -6, -8};
    const auto& response = loaded.step(dt, Force{2}, gravity, 2);
    near(response.guideReaction.y.si, 12);
    near(response.frictionForce.si, -6);
    near(response.velocity.si, 6 * dt.si);
}

void replayAndCover() {
    Slide actuator(ram);
    actuator.reset(ram.maxLimit);
    const Time dt{0.000459};
    const auto& held = actuator.step(dt, Force{1.835}, 8);
    near(held.springForce.si, -1.505);
    near(held.stopForce.si, -0.330);
    near(held.position.si, ram.maxLimit.si);
    const auto& released = actuator.step(dt, Force{1.478}, 8);
    check(released.contact == Stop::none && released.velocity.si < 0);
    near(released.stopForce.si, 0);
    near(released.position.si, ram.maxLimit.si, historyError);

    Slide slide(cover);
    constexpr Time step{0.001};
    constexpr Force drive{45};
    constexpr Length release{0.018};
    constexpr int frames = 1500, substeps = 4;
    bool powered = true;
    for (int frame = 0; frame < frames; ++frame) {
        const auto& s = slide.step(step, powered ? drive : Force{}, substeps);
        if (s.position.si >= release.si) powered = false;
        check(s.position.si >= cover.minLimit.si && s.position.si <= cover.maxLimit.si);
    }
    check(!powered && slide.state().peakReactionForce.si > drive.si);
    near(slide.state().position.si, cover.maxLimit.si);
    near(slide.state().stopForce.si, -0.8);
}

// The light-ram handoff contains only unquoted numeric fields. Force history
// starts after extension. Initialize once, then compare every recorded state
// against the response to a piecewise-linear interpolation of gas_N.
std::vector<std::string> columns(std::string line) {
    if (line.ends_with('\r')) line.pop_back();
    std::istringstream row(line);
    std::vector<std::string> parsed;
    for (std::string item; std::getline(row, item, ',');) parsed.push_back(item);
    return parsed;
}

void replayTrace(const char* path) {
    std::ifstream input(path);
    std::string line;
    check(bool(std::getline(input, line)));
    const auto header = columns(line);
    auto column = [&](const char* key) {
        const auto it = std::find(header.begin(), header.end(), key);
        check(it != header.end());
        return static_cast<std::size_t>(it - header.begin());
    };
    const auto ticks = column(ticksColumn), gas = column(gasColumn);
    const auto travel = column(travelColumn), speed = column(speedColumn);
    Slide slide(ram);
    int previousTick = 0, samples = 0, predictedRelease = 0, measuredRelease = 0;
    double previousForce = 0, positionError = 0, speedError = 0;
    while (std::getline(input, line)) {
        const auto row = columns(line);
        if (row.at(gas).empty()) {
            check(samples == 0);
            continue;
        }
        const int tick = std::stoi(row.at(ticks));
        const double force = std::stod(row.at(gas));
        const double position = std::stod(row.at(travel)) / millimetersPerMeter;
        const double velocity = std::stod(row.at(speed));
        check(tick > previousTick && std::isfinite(position) && std::isfinite(velocity));
        if (samples == 0) {
            slide.reset(Length{position}, Velocity{velocity});
        } else {
            check((tick - previousTick) % ticksPerUpdate == 0);
            const int steps = (tick - previousTick) / ticksPerUpdate;
            for (int i = 0; i < steps; ++i) {
                const double load = std::lerp(previousForce, force, (i + 0.5) / steps);
                slide.step(Time{ticksPerUpdate * tickSeconds}, Force{load});
            }
            const auto& s = slide.state();
            if (!predictedRelease && s.velocity.si < 0) predictedRelease = tick;
            if (!measuredRelease && velocity < 0) measuredRelease = tick;
            positionError = std::max(positionError, std::abs(position - s.position.si));
            speedError = std::max(speedError, std::abs(velocity - s.velocity.si));
        }
        previousForce = force;
        previousTick = tick;
        ++samples;
    }
    std::cout << traceReport << samples << releaseReport << predictedRelease << errorReport
              << positionError * micronsPerMeter << travelUnits << speedError << speedUnits << '\n';
    check(samples == expectedSamples && predictedRelease && predictedRelease == measuredRelease);
    check(positionError <= tracePositionTolerance && speedError <= traceVelocityTolerance);
}

void inputChecks() {
    auto bad = unitSlide;
    bad.mass = Mass{};
    rejects([&] { Slide invalid(bad); });
    bad = unitSlide;
    bad.axis = {};
    rejects([&] { Slide invalid(bad); });
    Slide slider(unitSlide);
    rejects([&] { slider.reset(Length{2}); });
    rejects([&] { slider.step(Time{1}, Force{}, 0); });
    rejects([&] { slider.step(Time{}, Force{}); });
    rejects([&] { slider.step(Time{1}, Force{std::numeric_limits<double>::quiet_NaN()}); });
    near(slider.state().position.si, unitSlide.minLimit.si);
}
} // namespace

int main(int argc, char** argv) {
    freeAndSpringMotion();
    impactAndReset();
    frictionOnGuide();
    replayAndCover();
    inputChecks();
    if (argc == 2) replayTrace(argv[1]);
    std::cout << passed << '\n';
}
