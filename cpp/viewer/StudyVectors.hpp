#pragma once

#include "Camera.hpp"
#include <array>
#include <vector>

namespace viewer::study {
constexpr float spacing=26; // logical points per glyph bin
constexpr float lowSpeed=0.001f, speedUnit=1.f; // m/s
constexpr float channelMax=255.f;
constexpr std::array<simd_float3,3> speedRamp{{{0,207,205},{255,197,53},{255,80,54}}};
constexpr std::array<simd_float3,4> stressRamp{{{32,91,232},{0,201,216},{255,220,64},{239,56,53}}};
struct Sample { simd_float3 positionMM, velocity; };
// Matches StudyGlyph in Viewport.metal. delta.xyz is the screen direction
// in points and corresponding change in Metal depth per point of travel.
struct Glyph { simd_float4 clip, delta; simd_float3 tint; };

inline std::vector<Glyph> project(const Camera &camera, float width, float height,
                                  const std::vector<Sample>& vectors, float maxSpeed) {
    if (!(width>0 && height>0 && maxSpeed>lowSpeed) || vectors.empty()) return {};
    const auto matrix=camera.matrix();
    const simd_float2 half{width/2,height/2};
    const auto cols=std::size_t(std::ceil(width/spacing)),rows=std::size_t(std::ceil(height/spacing));
    const float scale=std::log1p(maxSpeed/speedUnit);
    std::vector<Glyph> glyphs;
    // Limit clutter at low zoom. The nearest moving point in a tile wins.
    std::vector<std::size_t> tiles(cols*rows);
    for (const auto& v:vectors) {
        const float speed=simd_length(v.velocity);
        if (!(speed>lowSpeed && std::isfinite(speed))) continue;
        const auto clip=simd_mul(matrix,simd_make_float4(v.positionMM,1));
        if (!(std::abs(clip.x)<1 && std::abs(clip.y)<1 && clip.z>=0 && clip.z<=1)) continue;
        const auto cell=(clip.xy+1)*half/spacing;
        const auto x=std::size_t(cell.x), y=std::size_t(cell.y);
        if (x>=cols || y>=rows) continue;
        auto& index=tiles[y*cols+x];
        if (index && glyphs[index-1].clip.z<=clip.z) continue;
        auto delta=simd_mul(matrix,simd_make_float4(v.velocity*(camera.unitsPerPoint()/speed),0));
        delta.xy*=half;
        delta.w=std::min(std::log1p(speed/speedUnit)/scale,1.f);
        const float t=delta.w*(speedRamp.size()-1);
        const auto i=std::min(std::size_t(t),speedRamp.size()-2);
        const auto tint=simd_mix(speedRamp[i],speedRamp[i+1],t-float(i))/channelMax;
        if (!index) {
            glyphs.emplace_back();
            index=glyphs.size();
        }
        glyphs[index-1]={clip,delta,tint};
    }
    return glyphs;
}
} // namespace viewer::study
