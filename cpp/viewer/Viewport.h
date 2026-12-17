#pragma once
#import <MetalKit/MetalKit.h>
#include "Camera.hpp"

@interface Viewport : MTKView
@property(nonatomic,copy) void (^picked)(NSInteger);
@property(nonatomic,copy) void (^orbited)(void);
@property(nonatomic) BOOL showEdges, showGrid;
@property(nonatomic) NSInteger selection;
- (instancetype)initWithFrame:(NSRect)frame error:(NSError **)error;
- (void)load:(NSDictionary *)scene fit:(BOOL)fit;
// Absolute world-space translation in millimetres from the design pose.
- (void)applySlideOffset:(simd_float3)offset;
- (void)orient:(viewer::View)view;
- (void)fitSelection:(BOOL)selection;
- (void)toggleHidden:(NSInteger)index;
- (BOOL)hiddenPart:(NSInteger)index;
- (void)showAll;
- (simd_float3)dimensions:(NSInteger)index;
@end
