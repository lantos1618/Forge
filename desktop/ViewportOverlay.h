#pragma once
#import <Cocoa/Cocoa.h>
#include "Camera.hpp"

namespace viewer {
// Choose a common 1–2–5 spacing for the ground grid and scale indicator.
inline float niceLength(float scale) {
    float base = std::pow(10.f, std::floor(std::log10(scale)));
    return base * (scale >= base*5 ? 5 : scale >= base*2 ? 2 : 1);
}
}

// A transparent, non-interactive overlay keeps text sharp at the display scale.
@interface ViewportOverlay : NSView
@property(nonatomic) CGFloat transportTop;
@property(nonatomic) viewer::Camera camera;
@property(nonatomic) float vectorLimit, gasLimit;
@property(nonatomic) BOOL thermal, thermalXRay;
@property(nonatomic) BOOL sheetStress;
@property(nonatomic) BOOL hasMic;
@property(nonatomic) simd_float3 micPosition;
@end
