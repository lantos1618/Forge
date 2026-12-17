#pragma once
#import <Cocoa/Cocoa.h>
#include "cad/mechanism.hpp"
#include <simd/simd.h>
@class Viewport;

@interface PressureBar : NSObject
- (instancetype)initWithPanel:(NSView *)panel viewport:(Viewport *)view;
- (void)clear;
- (void)load:(const cad::mechanism::Config&)config joints:(NSArray *)joints passages:(NSArray *)passages;
@property(nonatomic,copy) void (^selectSupply)(BOOL supplying);
- (void)update:(const cad::mechanism::State&)state poses:(const std::vector<simd_float4x4>&)poses;
@property(nonatomic,readonly) NSView *panel;
@end
