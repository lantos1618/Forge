#include "cad/optimize.hpp"

#include <algorithm>
#include <cmath>
#include <iostream>
#include <limits>
#include <stdexcept>

namespace {
using namespace cad::opt;
using Point = std::vector<double>;
constexpr double tolerance = 1e-6;
constexpr double fixed = 17, width = 100000, smallRange = 0.001;
constexpr double xTarget = 0.25, yTarget = 0.65;
constexpr int budgetSweep = 32;
constexpr auto failed = "Unexpected optimizer response";
constexpr auto passed = "Bounded Nelder-Mead checks passed";

void check(bool ok) {
    if (!ok) throw std::runtime_error(failed);
}
double square(double x) { return x * x; }

void scaledParameters() {
    int calls = 0;
    OptimizationSpec spec{
        .lower = {0, fixed, 0}, .upper = {width, fixed, smallRange},
        .initial = {width, fixed, 0},
        .penalizedObjective = [&](const Point& x) {
            ++calls;
            check(x.size() == 3 && x[1] == fixed);
            check(x[0] >= 0 && x[0] <= width && x[2] >= 0 && x[2] <= smallRange);
            return square(x[0] / width - xTarget) + square(x[2] / smallRange - yTarget);
        },
    };
    const auto result = optimizeNelderMead(spec);
    check(calls <= defaultEvaluationBudget && calls > 1);
    check(std::abs(result[0] / width - xTarget) < tolerance);
    check(std::abs(result[2] / smallRange - yTarget) < tolerance);
    spec.lower = spec.upper = spec.initial;
    calls = 0;
    check(optimizeNelderMead(spec) == spec.initial && calls == 1);
}

void constrainedMinimum() {
    for (const double direction : {-1.0, 1.0}) {
        const OptimizationSpec spec{
            .lower = {-1}, .upper = {1}, .initial = {0},
            .penalizedObjective = [&](const Point& x) {
                check(std::abs(x[0]) <= 1);
                return direction * x[0];
            },
        };
        check(optimizeNelderMead(spec)[0] == -direction);
    }
}

void deterministicBudget() {
    auto run = [](int budget, bool plateau) {
        std::vector<Point> trace;
        double best = std::numeric_limits<double>::infinity();
        Point expected;
        OptimizationSpec spec{
            .lower = {0, 0}, .upper = {1, 1}, .initial = {0, 0},
            .penalizedObjective = [&](const Point& x) {
                trace.push_back(x);
                const double value = plateau ? 1 : square(x[0] - xTarget) + square(x[1] - yTarget);
                if (value < best) {
                    expected = x;
                    best = value;
                }
                return value;
            },
        };
        const auto result = optimizeNelderMead(spec, budget);
        check(static_cast<int>(trace.size()) == budget);
        check(result == expected);
        return trace;
    };
    for (int budget = 1; budget <= budgetSweep; ++budget) {
        for (bool plateau : {true, false}) {
            check(run(budget, plateau) == run(budget, plateau));
        }
    }
}

void invalidInputs() {
    auto rejects = [](OptimizationSpec spec, int budget = defaultEvaluationBudget) {
        try { (void)optimizeNelderMead(spec, budget); }
        catch (const std::invalid_argument&) { return; }
        throw std::runtime_error(failed);
    };
    auto cost = [](const Point& x) { return x[0]; };
    const double nan = std::numeric_limits<double>::quiet_NaN();
    const double inf = std::numeric_limits<double>::infinity();
    rejects({{}, {}, {}, cost});
    rejects({{0}, {1}, {0}, {}});
    rejects({{0}, {1}, {0, 0}, cost});
    rejects({{1}, {0}, {0}, cost});
    rejects({{0}, {1}, {2}, cost});
    rejects({{0}, {1}, {0}, cost}, 0);
    rejects({{0}, {1}, {nan}, cost});
    rejects({{0}, {inf}, {0}, cost});
    for (double invalid : {inf, nan}) {
        try {
            (void)optimizeNelderMead({{0}, {1}, {0}, [&](const Point&) { return invalid; }});
        } catch (const std::domain_error&) { continue; }
        throw std::runtime_error(failed);
    }
}
} // namespace

int main() {
    scaledParameters();
    constrainedMinimum();
    deterministicBudget();
    invalidInputs();
    std::cout << passed << '\n';
}
