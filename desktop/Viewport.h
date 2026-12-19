#pragma once
#import <MetalKit/MetalKit.h>
#include "Camera.hpp"
#include "ScalarSlice.hpp"
#include <vector>

// Emitted only when the listener's world position changes, after the
// camera has completed fit, gesture and resize updates for the frame.
inline NSNotificationName const ForgeListenerMoved=@"ForgeListenerMoved";

enum class PressureMode { Off, Volume, Slice };
// Chamber pose in current world coordinates (mm). The slice normal is
// perpendicular to the bore axis. Color is the selected gas legend RGB.
struct PressureField {
    simd_float3 base, axis, normal, color;
    float radius, length;
    // A nonzero inner radius leaves a concentric bore. For square ports
    // radius is the half-width. Linked fields can share one slice scale.
    float innerRadius{}, sliceRadius{};
    unsigned square{};
};

namespace cad::air { struct State; }

@interface Viewport : MTKView
@property(nonatomic,copy) void (^picked)(NSInteger);
@property(nonatomic,copy) void (^probeSlice)(simd_uint3 cell);
@property(nonatomic,copy) void (^orbited)(void);
// Metal presentation time in monotonic seconds, delivered on the main thread.
@property(nonatomic,copy) void (^framePresented)(double atSeconds);
// Zero starts a turn. Unwrapped degrees are relative to the original grip.
// Releasing the mouse or losing focus ends the gesture with nil.
@property(nonatomic,copy) void (^crankDrag)(NSNumber *deltaDegrees,NSTimeInterval eventTime);
// The grab and its target are world points in millimetres. Body indices
// correspond to the ordered list of rigid roots in the resolved scene.
@property(nonatomic,copy) void (^grabBegan)(NSUInteger body, simd_float3 worldPoint);
@property(nonatomic,copy) void (^grabMoved)(simd_float3 worldPoint);
@property(nonatomic,copy) void (^grabEnded)(void);
@property(nonatomic) BOOL showEdges, showGrid;
// World coordinates (m) and instantaneous velocity (m/s) as x,y,z,vx,vy,vz.
@property(nonatomic,copy) NSArray<NSNumber *> *studyVectors;
// Axial chamber for recorded motion. Base Z, height, radius (m) and pressure (Pa).
// Supply the solved gas temperature for thermal colour or nil for pressure.
// When chambers are supplied, render all their world-space bores.
- (void)applyStudyGas:(NSArray<NSNumber *> *)gas temperatureK:(NSNumber *)temperature
              chambers:(NSArray<NSDictionary *> *)chambers;
@property(nonatomic) BOOL showStudyVectors;
// Color solved wire and flexure stresses relative to the material's yield.
@property(nonatomic) BOOL showStress;
@property(nonatomic) PressureMode pressureMode;
@property(nonatomic) float sliceFraction; // signed offset in slice radii, defaulting to the bore radius
@property(nonatomic) NSEdgeInsets fitInsets;
@property(nonatomic) NSInteger selection;
- (instancetype)initWithFrame:(NSRect)frame error:(NSError **)error;
- (void)load:(NSDictionary *)scene fit:(BOOL)fit;
// Update a deformed solid while preserving camera, visibility and all other buffers.
- (void)replacePart:(NSDictionary *)item atIndex:(NSUInteger)index;
// Absolute world-space translation in millimetres from the design pose.
- (void)applySlideOffset:(simd_float3)offset;
// Each matrix maps design world coordinates to current world coordinates in mm.
- (void)applyTransforms:(const std::vector<simd_float4x4>&)transforms;
// Peak bending stress / yield by rigid root. A negative value means no data.
- (void)applyBodyStress:(const std::vector<float>&)ratios;
- (void)applyPressure:(const std::vector<PressureField>&)fields;
// Range is symmetric about ambient in K when ambientK is positive, otherwise Pa.
- (void)applyAir:(const cad::air::State *)state range:(float)range ambientK:(float)ambientK;
// Two interleaved Float32 channels (pressure, reacted fraction), X fastest.
// Bounds refer to outer faces. Layer and probe use zero-based cell indices.
- (void)applyScalarSlice:(NSData *)values shape:(simd_uint3)shape lowerMM:(simd_float3)lower
                 upperMM:(simd_float3)upper plane:(SlicePlane)plane layer:(unsigned)layer
                 mixture:(BOOL)mixture pressureMax:(float)limit probe:(simd_uint3)probe;
- (void)cancelGrab;
// World millimetres. The marker follows the projected location through
// camera changes and stays visible through the chamber walls.
- (simd_float3)listenerPositionMM;
- (void)showMicrophoneAtMM:(simd_float3)position;
- (void)hideMicrophone;
- (void)orient:(viewer::View)view;
- (void)fitSelection:(BOOL)selection;
- (void)toggleHidden:(NSInteger)index;
- (BOOL)hiddenPart:(NSInteger)index;
- (void)showAll;
- (simd_float3)dimensions:(NSInteger)index;
@end
