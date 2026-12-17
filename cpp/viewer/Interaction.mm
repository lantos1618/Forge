#import "Interaction.h"
#import "Viewport.h"
#import <QuartzCore/QuartzCore.h>
#include "../src/mechanism_config.hpp"
#include <algorithm>
#include <cmath>
#include <numbers>
#include <optional>
#include <stdexcept>

namespace {
using cad::mechanism::System;
constexpr double mmPerMetre=1000, degreesPerRad=180/std::numbers::pi;
constexpr double tickInterval=1.0/120, maxCatchUp=0.1;
constexpr double quietAngularSpeed=1e-5, quietSpeed=1e-6, quietDuration=0.05;
constexpr auto invalid="Missing mechanism parameter";
NSString *const parameters=@"parameters", *const angleKey=@"angle", *const travelKey=@"travel";
NSString *const format=@"%5.1f°     %5.2f mm     Pin %5.2f N     Spring %5.2f N";
cad::mechanism::Point metres(simd_float2 point) {
    return {point.x/mmPerMetre,point.y/mmPerMetre};
}
}

@implementation Interaction {
    __weak Viewport *_view;
    NSTextField *_label;
    NSTimer *_timer;
    std::optional<System> _system;
    double _last, _quiet;
    BOOL _held;
}

- (instancetype)initWithViewport:(Viewport *)view readout:(NSTextField *)label {
    if (!(self=[super init])) return nil;
    _view=view;
    _label=label;
    __weak Interaction *owner=self;
    view.grabBegan=^(simd_float2,simd_float2 target) { [owner begin:target]; };
    view.grabMoved=^(simd_float2 target) { [owner move:target]; };
    view.grabEnded=^{ [owner releaseGrip]; };
    return self;
}

- (BOOL)active { return _system.has_value(); }
- (NSDictionary *)pose {
    if (!_system) return nil;
    const auto s=_system->state();
    return @{angleKey:@(s.angle),travelKey:@(s.travel)};
}
- (void)drawState {
    const auto s=_system->state();
    [_view applyAngle:s.angle travel:s.travel*mmPerMetre];
    auto text=[NSString stringWithFormat:format,s.angle*degreesPerRad,s.travel*mmPerMetre,
               s.contactForce,std::abs(s.springForce)];
    if (![_label.stringValue isEqual:text]) _label.stringValue=text;
}
- (void)stop {
    [_timer invalidate];
    _timer=nil;
    _held=NO;
    _quiet=0;
}
- (void)start {
    _quiet=0;
    if (_timer) return;
    _last=CACurrentMediaTime();
    __weak Interaction *owner=self;
    _timer=[NSTimer timerWithTimeInterval:tickInterval repeats:YES block:^(NSTimer *) { [owner tick]; }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)load:(NSDictionary *)model {
    [self stop];
    [_view cancelGrab];
    _system.reset();
    _label.superview.hidden=!model;
    if (!model) return;
    try {
        NSDictionary *values=model[parameters];
        _system.emplace(cad::mechanism::readConfig([&](const char *key) {
            NSNumber *scalar=values[[NSString stringWithUTF8String:key]];
            if (![scalar isKindOfClass:NSNumber.class]) throw std::invalid_argument(invalid);
            return scalar.doubleValue;
        }));
        [self reset:nil];
    } catch (const std::exception &e) {
        _label.stringValue=[NSString stringWithUTF8String:e.what()];
    }
}
- (void)reset:(id)sender {
    [self stop];
    [_view cancelGrab];
    if (!_system) return;
    _system->reset();
    [self drawState];
    if (_system->state().springForce!=0) [self start];
}
- (void)begin:(simd_float2)target {
    if (!_system) return;
    // The native solver converts this world point to a body-local attachment.
    _system->grab(metres(target));
    _held=YES;
    [self start];
}
- (void)move:(simd_float2)target {
    if (!_held) return;
    _system->drag(metres(target));
    [self tick];
}
- (void)releaseGrip {
    if (!_held) return;
    [self tick];
    _system->release();
    _held=NO;
}
- (void)tick {
    if (!_timer || !_system) return;
    const auto now=CACurrentMediaTime();
    // A suspended app should never have to replay minutes of stale input.
    const double elapsed=std::min(now-_last,maxCatchUp);
    if (elapsed<=0) return;
    _last=now;
    try {
        const auto s=_system->step(elapsed);
        [self drawState];
        const bool quiet=std::abs(s.angularVelocity)<quietAngularSpeed && std::abs(s.velocity)<quietSpeed;
        _quiet=quiet && !_held ? _quiet+elapsed : 0;
        if (_quiet>=quietDuration) [self stop];
    } catch (const std::exception &e) {
        [self stop];
        _system->release();
        [_view cancelGrab];
        _label.stringValue=[NSString stringWithUTF8String:e.what()];
    }
}
@end
