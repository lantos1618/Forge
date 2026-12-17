#pragma once
#include "cad/mechanism.hpp"
#include "scene_ir.hpp"
#include <cmath>
#include <stdexcept>

namespace cad::mechanism {
// Shared by the viewer and Node-API. Keep in sync with ts/src/Mechanism.ts.
inline Config readConfig(std::span<const double> data) {
    constexpr auto invalid="Invalid dynamics settings";
    constexpr std::size_t header=3, width=14, maxLinks=1024, maxID=127;
    if (data.size()<header || (data.size()-header)%width || data.size()>header+width*maxLinks)
        throw std::invalid_argument(invalid);
    for (double value:data) if (!std::isfinite(value)) throw std::invalid_argument(invalid);
    auto index=[&](double n) {
        if (n<0 || n>maxID || n!=std::trunc(n)) throw std::invalid_argument(invalid);
        return BodyId(n);
    };
    Config config{{data[0],data[1],data[2]},{}};
    for (std::size_t i=header;i<data.size();i+=width) {
        const auto p=data.subspan(i,width);
        auto kind=index(p[0]);
        if (kind>unsigned(Kind::Fixed)) throw std::invalid_argument(invalid);
        config.joints.push_back({Kind(kind),index(p[1]),index(p[2]),
            {p[3],p[4],p[5]},{p[6],p[7],p[8]},p[9],p[10],p[11],p[12],p[13]});
    }
    return config;
}
} // namespace cad::mechanism
