#include "../examples/native/enclosure.hpp"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string_view>

namespace {
using namespace cad;
using namespace cad::example;
using namespace cad::literals;
using Clock = std::chrono::steady_clock;
using Microseconds = std::chrono::duration<double,std::micro>;

constexpr int warmups = 3;
constexpr std::size_t samples = 25;
constexpr unsigned barResolution = 12;
constexpr Force barLoad = 150_N;
constexpr auto header = "workload,samples,p50_us,p95_us,checksum";
constexpr auto geometryRow = "enclosure_build_mass";
constexpr auto solverRow = "enclosure_resolve";
constexpr auto slideRow = "slide_1500x4";
constexpr auto barRow = "bar_tet4_1152";
constexpr auto pipelineRow = "enclosure_slide_stop_optimize";
constexpr auto failure = "Invalid benchmark output";
constexpr auto invalidGuide = "Enclosure requires one sliding degree of freedom";

template<class F> void measure(std::string_view workload, F operation) {
    std::array<double,samples> times{};
    double checksum = 0;
    for (int i=0; i<warmups; ++i)
        if (!std::isfinite(operation())) throw std::runtime_error(failure);
    for (auto& time : times) {
        const auto start = Clock::now();
        const double value = operation();
        const auto finish = Clock::now();
        if (!std::isfinite(value)) throw std::runtime_error(failure);
        checksum += value;
        time = Microseconds(finish-start).count();
    }
    std::sort(times.begin(),times.end());
    const auto percentile = [&](double p) {
        return times[static_cast<std::size_t>(std::ceil(p*samples))-1];
    };
    std::cout << workload << ',' << samples << ',' << percentile(0.50) << ','
              << percentile(0.95) << ',' << checksum << '\n';
}

void resolve(Assembly& model) {
    const auto result = model.resolve();
    if (!result.converged || result.degreesOfFreedom != 1) throw std::runtime_error(invalidGuide);
}

void benchmark() {
    std::cout << std::setprecision(12) << header << '\n';
    measure(geometryRow,[]{ return buildEnclosure().root.mass(); });

    auto model = buildEnclosure();
    const auto initial = model.root.poses;
    measure(solverRow,[&]{
        model.root.poses = initial;
        resolve(model.root);
        return norm(model.root.poses[model.leftBracket].translation)
             + norm(model.root.poses[model.cover].translation);
    });

    const auto slide = model.root.slide(model.coverSlide);
    measure(slideRow,[&]{ return runSlide(slide).peakReactionForce.si; });
    measure(barRow,[]{
        return fea::solveBar(barLength,barWidth,8_mm,aluminium6061,barLoad,barResolution).maxVonMises;
    });
    measure(pipelineRow,[]{
        auto design = buildEnclosure();
        resolve(design.root);
        const auto motion = runSlide(design.root.slide(design.coverSlide));
        return optimizeStop(motion.peakReactionForce).mass.si;
    });
}
} // namespace

int main() {
    try {
        benchmark();
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
