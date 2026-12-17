#pragma once
#include "cad/assembly.hpp"
#include <span>

namespace cad::ir {
struct Scene {
    Assembly assembly;
    std::vector<std::vector<bool>> rectangular;
};
Scene decode(std::span<const std::uint8_t> bytes);
}
