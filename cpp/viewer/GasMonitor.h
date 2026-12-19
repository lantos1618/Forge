#pragma once
#import <Cocoa/Cocoa.h>
#include "MechanismTape.hpp"
#include "PressureScale.hpp"
@class Viewport;

@interface GasMonitor : NSObject
- (instancetype)initWithPanel:(NSView *)panel viewport:(Viewport *)view;
@property(nonatomic,copy) void (^redisplay)(void);
@property(nonatomic,copy) void (^seek)(double seconds);
@property(nonatomic,weak) NSView *spectrumAnchor;
@property(nonatomic,copy) void (^spectrumVisibilityChanged)(BOOL visible);
@property(nonatomic,readonly) NSArray<NSButton *> *buttons;
// Reparent the shared actions once. The microphone and readout stay in the gas panel.
- (NSArray<NSButton *> *)attachTransportTo:(NSView *)panel;
- (void)clear;
- (void)configure:(const cad::mechanism::Config&)config cylinders:(const std::vector<viewer::pressure::Cylinder>&)cylinders
           joints:(NSArray *)joints;
- (void)reset;
- (void)pause;
- (void)layoutAtY:(CGFloat)top audio:(BOOL)audio spectrum:(BOOL)spectrum;
- (void)layout;
- (void)advance:(const cad::mechanism::State&)state trace:(std::span<const cad::mechanism::GasSample>)trace
           time:(double)seconds interval:(double)dt wall:(double)wall;
- (void)display:(const cad::mechanism::State&)state time:(double)time
           tape:(const viewer::MechanismTape&)tape live:(BOOL)live playing:(BOOL)playing scale:(double)scale;
- (double)replayTime:(double)fallback;
@end
