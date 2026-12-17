#pragma once
#import <MetalKit/MetalKit.h>
#include "Camera.hpp"

@interface Viewport : MTKView
@property(nonatomic,copy) void (^picked)(NSInteger);
@property(nonatomic,copy) void (^orbited)(void);
// XY millimetres. The grab point is in the original design pose. The
// target is in the current world frame, at the picked triangle's height.
@property(nonatomic,copy) void (^grabBegan)(simd_float2 local, simd_float2 target);
@property(nonatomic,copy) void (^grabMoved)(simd_float2 target);
@property(nonatomic,copy) void (^grabEnded)(void);
@property(nonatomic) BOOL showEdges, showGrid;
@property(nonatomic) NSInteger selection;
- (instancetype)initWithFrame:(NSRect)frame error:(NSError **)error;
- (void)load:(NSDictionary *)scene fit:(BOOL)fit;
// Absolute world-space translation in millimetres from the design pose.
- (void)applySlideOffset:(simd_float3)offset;
- (void)applyAngle:(double)radians travel:(double)mm;
- (void)cancelGrab;
- (void)orient:(viewer::View)view;
- (void)fitSelection:(BOOL)selection;
- (void)toggleHidden:(NSInteger)index;
- (BOOL)hiddenPart:(NSInteger)index;
- (void)showAll;
- (simd_float3)dimensions:(NSInteger)index;
@end
