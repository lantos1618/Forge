#include "cad/optimize.hpp"

#include <algorithm>
#include <cmath>
#include <stdexcept>
#include <utility>

namespace cad::opt {
namespace {
constexpr double initialFraction = 0.05;
constexpr double reflection = 1.0, expansion = 2.0, contraction = 0.5, shrink = 0.5;
constexpr double relativeTolerance = 1e-8;
constexpr auto invalidSpec = "Expected matching bounds, a feasible initial point, an objective and a positive budget";
constexpr auto invalidCost = "Optimizer objective returned a non-finite cost";

using Point = std::vector<double>;
struct Vertex {
    Point x;
    double cost;
};

bool cheaper(const Vertex& lhs, const Vertex& rhs) { return lhs.cost < rhs.cost; }

std::vector<std::size_t> activeControls(const OptimizationSpec& spec, int budget) {
    const auto n = spec.initial.size();
    if (n == 0 || spec.lower.size() != n || spec.upper.size() != n ||
        !spec.penalizedObjective || budget <= 0) {
        throw std::invalid_argument(invalidSpec);
    }
    std::vector<std::size_t> active;
    for (std::size_t i = 0; i < n; ++i) {
        const double lo = spec.lower[i], hi = spec.upper[i], x = spec.initial[i];
        if (!std::isfinite(hi - lo) || !std::isfinite(x) || x < lo || x > hi) {
            throw std::invalid_argument(invalidSpec);
        }
        if (lo < hi) active.push_back(i);
    }
    return active;
}
} // namespace

std::vector<double> optimizeNelderMead(const OptimizationSpec& spec, int maxEvals) {
    const auto active = activeControls(spec, maxEvals);
    const auto dimensions = active.size();
    int remaining = maxEvals;
    Vertex best{};
    auto evaluate = [&](Point x) {
        const double cost = spec.penalizedObjective(x);
        if (!std::isfinite(cost)) throw std::domain_error(invalidCost);
        Vertex v{std::move(x), cost};
        if (remaining == maxEvals || cheaper(v, best)) best = v;
        --remaining;
        return v;
    };
    std::vector<Vertex> simplex{evaluate(spec.initial)};
    for (const auto i : active) {
        if (!remaining) return best.x;
        auto x = spec.initial;
        const double lo = spec.lower[i], hi = spec.upper[i], width = hi - lo;
        const double target = x[i] - lo < hi - x[i] ? hi : lo;
        const double offset = std::copysign(initialFraction * width, target - x[i]);
        const double shifted = std::clamp(x[i] + offset, lo, hi);
        x[i] = shifted == x[i] ? std::nextafter(x[i], target) : shifted;
        simplex.push_back(evaluate(std::move(x)));
    }

    auto trial = [&](const Point& center, const Point& from, double factor) {
        auto x = center;
        for (const auto i : active) {
            // When the whole retained face lies on a bound, simply clipping
            // an outward reflection loses this direction permanently. Keep
            // an inward half step along this coordinate of the moving vertex.
            const bool onBound = center[i] == spec.lower[i] || center[i] == spec.upper[i];
            const double scale = factor < 0 && onBound ? contraction : factor;
            const double candidate = center[i] + scale * (from[i] - center[i]);
            x[i] = std::clamp(candidate, spec.lower[i], spec.upper[i]);
        }
        return evaluate(std::move(x));
    };

    while (remaining && dimensions) {
        std::stable_sort(simplex.begin(), simplex.end(), cheaper);
        auto& worst = simplex.back();
        const auto& first = simplex.front();
        Point center = first.x;
        double diameter = 0;
        for (const auto i : active) {
            const double width = spec.upper[i] - spec.lower[i];
            for (std::size_t j = 1; j <= dimensions; ++j) {
                diameter = std::max(diameter, std::abs(simplex[j].x[i] - first.x[i]) / width);
                if (j < dimensions) {
                    center[i] = std::lerp(center[i], simplex[j].x[i], 1.0 / (j + 1));
                }
            }
        }
        if (diameter <= relativeTolerance) break;

        auto reflected = trial(center, worst.x, -reflection);
        if (!remaining) break;
        if (cheaper(reflected, first)) {
            auto expanded = trial(center, reflected.x, expansion);
            worst = cheaper(expanded, reflected) ? std::move(expanded) : std::move(reflected);
        } else if (cheaper(reflected, simplex[dimensions - 1])) {
            worst = std::move(reflected);
        } else {
            const bool outside = cheaper(reflected, worst);
            const auto& target = outside ? reflected : worst;
            auto contracted = trial(center, target.x, contraction);
            if (cheaper(contracted, target) || (outside && contracted.cost == target.cost)) {
                worst = std::move(contracted);
            } else {
                for (std::size_t j = 1; j <= dimensions && remaining; ++j) {
                    simplex[j] = trial(first.x, simplex[j].x, shrink);
                }
            }
        }
    }
    return best.x;
}
} // namespace cad::opt
