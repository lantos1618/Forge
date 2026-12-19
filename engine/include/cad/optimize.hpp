#pragma once

#include <functional>
#include <vector>

namespace cad::opt {

struct OptimizationSpec {
    std::vector<double> lower, upper, initial;
    std::function<double(const std::vector<double>&)> penalizedObjective;
};

inline constexpr int defaultEvaluationBudget = 150;

// Return the best evaluated design, including a partial initial simplex if
// necessary. Bounds are inclusive. Equal endpoints fix a control. The initial
// point must be feasible and the callback must return a finite scalar cost.
[[nodiscard]] std::vector<double> optimizeNelderMead(
    const OptimizationSpec& spec, int maxEvals = defaultEvaluationBudget);

} // namespace cad::opt
