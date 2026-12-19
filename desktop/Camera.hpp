#pragma once

#include <simd/simd.h>
#include <algorithm>
#include <cmath>
#include <numbers>

namespace viewer {

enum class View { Iso, Top, Front, Right };

// Orthographic camera. Screen coordinates are points from the top left.
// The model uses millimetres and +Z is up.
class Camera {
    static constexpr float pi = std::numbers::pi_v<float>;
    static constexpr float degree = pi / 180;
    static constexpr float isoAzimuth = 33 * degree;
    static constexpr float isoElevation = 40 * degree;
    static constexpr float radiansPerPoint = 0.35f * degree;
    static constexpr float fitMargin = 1.25f;
    static constexpr float minExtent = 1.f;
    static constexpr float minScale = 1e-5f;
    static constexpr float maxScale = 1e6f;
    static constexpr float minDepthRadius = 1024;

    float width_ = 1, height_ = 1;
    float scale_ = 1, depthRadius_ = minDepthRadius;
    float azimuth_ = isoAzimuth, elevation_ = isoElevation;
    simd_float3 target_{}, depthCenter_{};
    simd_float3 right_{}, up_{}, eye_{};

    // Explicit quarter turns keep axis presets exact even at high zoom.
    static float cosine(float angle) {
        return std::abs(angle) == pi / 2 ? 0 : std::cos(angle);
    }

    void setAngles(float azimuth, float elevation) {
        azimuth_ = azimuth;
        elevation_ = elevation;
        const float s = std::sin(azimuth), c = cosine(azimuth);
        const float h = std::sin(elevation), v = cosine(elevation);
        right_ = {c, s, 0};
        up_ = {-s*h, c*h, v};
        eye_ = {s*v, -c*v, h};
    }

public:
    Camera() { orient(View::Iso); }

    void resize(float width, float height) {
        width_ = std::max(minExtent, width);
        height_ = std::max(minExtent, height);
    }

    void fit(simd_float3 min, simd_float3 max, float top=0, float bottom=0, float left=0, float right=0) {
        target_ = depthCenter_ = (min + max) * 0.5f;
        const auto span = simd_abs(max - min);
        const float x = simd_dot(simd_abs(right_), span) / std::max(minExtent, width_-left-right);
        const float y = simd_dot(simd_abs(up_), span) / std::max(minExtent, height_-top-bottom);
        scale_ = std::clamp(fitMargin * std::max(x, y), minScale, maxScale);
        // Center in the unobscured rectangle. Keep the center on screen
        // even if a resize temporarily leaves less than a point visible.
        pan(std::clamp(left-right, minExtent-width_, width_-minExtent)*0.5f,
            std::clamp(top-bottom, minExtent-height_, height_-minExtent)*0.5f);
        // Keep the full bounding sphere in depth for every orbit. Panning or
        // zooming to a detail must never move a clipping plane through it.
        depthRadius_ = std::max(minDepthRadius, simd_length(span));
    }

    void orient(View view) {
        switch (view) {
            case View::Iso:   setAngles(isoAzimuth, isoElevation); break;
            case View::Top:   setAngles(0, pi / 2); break;
            case View::Front: setAngles(0, 0); break;
            case View::Right: setAngles(pi / 2, 0); break;
        }
    }

    void orbit(float dx, float dy) {
        setAngles(std::remainder(azimuth_ - dx * radiansPerPoint, 2 * pi),
                  std::remainder(elevation_ + dy * radiansPerPoint, 2 * pi));
    }

    void pan(float dx, float dy) {
        target_ -= (right_ * dx - up_ * dy) * scale_;
    }

    void zoom(float factor, float x, float y) {
        if (!(factor > 0) || !std::isfinite(factor)) return;
        const float next = std::clamp(scale_ / factor, minScale, maxScale);
        const auto offset = right_ * (x - width_ / 2) - up_ * (y - height_ / 2);
        target_ += offset * (scale_ - next);
        scale_ = next;
    }

    [[nodiscard]] float unitsPerPoint() const { return scale_; }

    // An orthographic view has no finite eye. Listen from one visible
    // viewport height in front of the target, independent of clip depth.
    [[nodiscard]] simd_float3 listenerPositionMM() const {
        return target_ + eye_ * (height_ * scale_);
    }

    // Column-major world -> Metal clip space, with nearer points at depth 0.
    [[nodiscard]] simd_float4x4 matrix() const {
        const auto x = right_ * (2 / (width_ * scale_));
        const auto y = up_ * (2 / (height_ * scale_));
        const auto z = eye_ * (-0.5f / depthRadius_);
        const simd_float4x4 rows{
            simd_make_float4(x, -simd_dot(x, target_)),
            simd_make_float4(y, -simd_dot(y, target_)),
            simd_make_float4(z, 0.5f - simd_dot(z, depthCenter_)),
            simd_make_float4(0, 0, 0, 1)
        };
        return simd_transpose(rows);
    }

    [[nodiscard]] simd_float3 project(simd_float3 world) const {
        const auto clip = simd_mul(matrix(), simd_make_float4(world, 1));
        return {(1 + clip.x) * width_ / 2, (1 - clip.y) * height_ / 2, clip.z};
    }
};

} // namespace viewer
