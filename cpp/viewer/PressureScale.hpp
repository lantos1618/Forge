#pragma once
#include <simd/simd.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <numbers>

namespace viewer::pressure {
constexpr double paPerBar=1.e5, mmPerMetre=1.e3, cubicCmPerCubicM=1.e6;
constexpr double defaultMaxBar=3;
constexpr float channelMax=255;
// Shared by the Metal field and the legend. Each chamber has one gas state.
using Ramp=std::array<simd_float3,5>;
inline const Ramp palette{{
    {63,54,166},{36,125,240},{22,199,203},{245,194,64},{229,76,37}
}};
inline const Ramp thermalPalette{{
    {18,52,140},{68,122,250},{195,51,129},{250,102,36},{255,228,86}
}};
constexpr double chamberRangeK=500, ignitionRangeK=2000, incrementK=250;
inline double expandKelvin(double range,double kelvin) {
    if (!std::isfinite(kelvin) || kelvin<=range) return range;
    return std::ceil(kelvin/incrementK)*incrementK;
}
inline simd_float3 color(double ratio,const Ramp &ramp=palette) {
    const auto t=std::clamp(ratio,0.,1.)*(ramp.size()-1);
    const auto lo=std::min(std::size_t(t),ramp.size()-2);
    return (ramp[lo]+float(t-lo)*(ramp[lo+1]-ramp[lo]))/channelMax;
}
struct Cylinder {
    std::size_t joint, body;
    simd_float3 base, axis, normal;
    double radius;
    // The native gas reports its actual volume, including motion restricted
    // by contact. Radius and output length use the viewport's millimetres.
    double length(double volume) const {
        const auto r=radius/mmPerMetre;
        return mmPerMetre*volume/(std::numbers::pi*r*r);
    }
    simd_float3 origin(simd_float4x4 pose) const {
        return simd_mul(pose,simd_make_float4(base,1)).xyz;
    }
    static simd_float3 direction(simd_float4x4 pose, simd_float3 v) {
        return simd_normalize(simd_mul(pose,simd_make_float4(v,0)).xyz);
    }
};
} // namespace viewer::pressure
