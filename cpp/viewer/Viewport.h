#pragma once
#import <MetalKit/MetalKit.h>
#include "Camera.hpp"
#include <vector>

enum class PressureMode { Off, Volume, Slice };
// Chamber pose in current world coordinates (mm). The slice normal is
// perpendicular to the bore axis. Color is the uniform pressure legend RGB.
struct PressureField {
    simd_float3 base, axis, normal, color;
    float radius, length;
    // A nonzero inner radius leaves a concentric bore. For square ports
    // radius is the half-width. Linked fields can share one slice scale.
    float innerRadius{}, sliceRadius{};
    unsigned square{};
};

// One live parcel of exhaust gas. Position is world mm, velocity m/s and mass kg.
struct JetSample {
    simd_float3 position, velocity;
    float mass;
};

@interface Viewport : MTKView
@property(nonatomic,copy) void (^picked)(NSInteger);
@property(nonatomic,copy) void (^orbited)(void);
// The grab and its target are world points in millimetres. Body indices
// correspond to the ordered list of rigid roots in the resolved scene.
@property(nonatomic,copy) void (^grabBegan)(NSUInteger body, simd_float3 worldPoint);
@property(nonatomic,copy) void (^grabMoved)(simd_float3 worldPoint);
@property(nonatomic,copy) void (^grabEnded)(void);
@property(nonatomic) BOOL showEdges, showGrid;
// Color solved wire and flexure stresses relative to the material's yield.
@property(nonatomic) BOOL showStress;
@property(nonatomic) PressureMode pressureMode;
@property(nonatomic) float sliceFraction; // signed offset in slice radii, defaulting to the bore radius
@property(nonatomic) NSEdgeInsets fitInsets;
@property(nonatomic) NSInteger selection;
- (instancetype)initWithFrame:(NSRect)frame error:(NSError **)error;
- (void)load:(NSDictionary *)scene fit:(BOOL)fit;
// Absolute world-space translation in millimetres from the design pose.
- (void)applySlideOffset:(simd_float3)offset;
// Each matrix maps design world coordinates to current world coordinates in mm.
- (void)applyTransforms:(const std::vector<simd_float4x4>&)transforms;
// Peak bending stress / yield by rigid root. A negative value means no data.
- (void)applyBodyStress:(const std::vector<float>&)ratios;
- (void)applyPressure:(const std::vector<PressureField>&)fields;
- (void)applyJet:(const std::vector<JetSample>&)samples;
- (void)cancelGrab;
- (void)orient:(viewer::View)view;
- (void)fitSelection:(BOOL)selection;
- (void)toggleHidden:(NSInteger)index;
- (BOOL)hiddenPart:(NSInteger)index;
- (void)showAll;
- (simd_float3)dimensions:(NSInteger)index;
@end
