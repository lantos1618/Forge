#import "Interaction.h"
#import "Viewport.h"
#import <QuartzCore/QuartzCore.h>
#include "../src/mechanism_config.hpp"
#include <algorithm>
#include <cmath>
#include <memory>
#include <numbers>
#include <stdexcept>

namespace {
using cad::mechanism::System;
constexpr double mmPerMetre=1000, degreesPerRad=180/std::numbers::pi;
constexpr double tickInterval=1.0/120, maxCatchUp=0.1;
constexpr double quietAngularSpeed=0.001, quietSpeed=2e-5, quietDuration=0.06;
constexpr auto invalid="Missing rigid assembly data";
NSString *const parameters=@"parameters", *const scene=@"scene", *const children=@"children";
NSString *const rotation=@"rotation", *const translation=@"translation", *const joints=@"joints";
NSString *const kind=@"kind", *const hinge=@"hinge", *const slide=@"slide";
NSString *const angleFormat=@"%.1f°", *const travelFormat=@"%.2f mm", *const springFormat=@"Spring %.2f N";
NSString *const pairFormat=@"%@ ↔ %@", *const separator=@"     ", *const freeMotion=@"No contact";
NSString *const lineBreak=@"\n";
cad::Vec3 metres(simd_float3 point) {
    return {point.x/mmPerMetre,point.y/mmPerMetre,point.z/mmPerMetre};
}
}

@implementation Interaction {
    __weak Viewport *_view;
    NSTextField *_label;
    NSTimer *_timer;
    std::unique_ptr<System> _system;
    NSArray *_children, *_joints;
    double _last, _quiet;
    BOOL _held;
}

- (instancetype)initWithViewport:(Viewport *)view readout:(NSTextField *)label {
    if (!(self=[super init])) return nil;
    _view=view;
    _label=label;
    __weak Interaction *owner=self;
    view.grabBegan=^(NSUInteger body,simd_float3 target) { [owner begin:body point:target]; };
    view.grabMoved=^(simd_float3 target) { [owner move:target]; };
    view.grabEnded=^{ [owner releaseGrip]; };
    return self;
}
- (BOOL)active { return _system!=nullptr; }

- (NSArray *)pose {
    if (!_system) return nil;
    auto result=[NSMutableArray array];
    for (const auto& b:_system->state().bodies) {
        const auto q=b.rotation;
        const auto v=b.translation;
        [result addObject:@{rotation:@[@(q.w),@(q.x),@(q.y),@(q.z)],translation:@[@(v.x),@(v.y),@(v.z)]}];
    }
    return result;
}

- (void)drawState {
    const auto& state=_system->state();
    std::vector<simd_float4x4> transforms;
    transforms.reserve(state.bodies.size());
    for (const auto& body:state.bodies) {
        const auto q=body.rotation;
        const auto t=body.translation*mmPerMetre;
        auto m=simd_matrix4x4(simd_quaternion(float(q.x),float(q.y),float(q.z),float(q.w)));
        m.columns[3]=simd_make_float4(t.x,t.y,t.z,1);
        transforms.push_back(m);
    }
    [_view applyTransforms:transforms];
    auto summary=[NSMutableArray array], details=[NSMutableArray array];
    for (const auto& c:state.contacts) {
        NSArray *a=_children[c.a][c.childA], *b=_children[c.b][c.childB];
        auto pair=[NSString stringWithFormat:pairFormat,a.lastObject,b.lastObject];
        if (!summary.count) [summary addObject:pair];
        [details addObject:pair];
    }
    if (!summary.count) [summary addObject:freeMotion];
    for (NSUInteger i=0;i<state.joints.size();++i) {
        const auto& j=state.joints[i];
        NSString *type=_joints[i][kind];
        if ([type isEqual:hinge])
            [summary addObject:[NSString stringWithFormat:angleFormat,j.position*degreesPerRad]];
        if ([type isEqual:slide]) {
            [summary addObject:[NSString stringWithFormat:travelFormat,j.position*mmPerMetre]];
            [summary addObject:[NSString stringWithFormat:springFormat,std::abs(j.springForce)]];
        }
    }
    auto text=[summary componentsJoinedByString:separator];
    if (![_label.stringValue isEqual:text]) _label.stringValue=text;
    auto tooltip=[details componentsJoinedByString:lineBreak];
    if (![_label.toolTip isEqual:tooltip]) _label.toolTip=tooltip;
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
        NSData *bytes=[[NSData alloc] initWithBase64EncodedString:model[scene] options:0];
        std::vector<double> values;
        for (NSNumber *scalar in model[parameters]) {
            if (![scalar isKindOfClass:NSNumber.class]) throw std::invalid_argument(invalid);
            values.push_back(scalar.doubleValue);
        }
        if (!bytes.length) throw std::invalid_argument(invalid);
        auto assembly=cad::ir::decode({static_cast<const uint8_t*>(bytes.bytes),bytes.length});
        _joints=model[joints];
        _children=model[children];
        auto config=cad::mechanism::readConfig(values);
        if (config.joints.size()!=_joints.count || _children.count!=assembly.assembly.poses.size())
            throw std::invalid_argument(invalid);
        _system=std::make_unique<System>(std::move(assembly.assembly),std::move(config));
        [self drawState];
        [self start];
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
    [self start];
}
- (void)begin:(NSUInteger)body point:(simd_float3)target {
    if (!_system) return;
    try {
        _system->grab(cad::BodyId(body),metres(target));
        _held=YES;
        [self start];
    } catch (const std::exception &e) {
        [_view cancelGrab];
        _label.stringValue=[NSString stringWithUTF8String:e.what()];
    }
}
- (void)move:(simd_float3)target {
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
    const double elapsed=std::min(now-_last,maxCatchUp);
    if (elapsed<=0) return;
    _last=now;
    try {
        const auto& s=_system->step(elapsed);
        [self drawState];
        bool quiet=!_held;
        for (const auto& b:s.bodies)
            quiet &= cad::norm(b.angularVelocity)<quietAngularSpeed && cad::norm(b.velocity)<quietSpeed;
        _quiet=quiet ? _quiet+elapsed : 0;
        if (_quiet>=quietDuration) [self stop];
    } catch (const std::exception &e) {
        [self stop];
        _system->release();
        [_view cancelGrab];
        _label.stringValue=[NSString stringWithUTF8String:e.what()];
    }
}
@end
