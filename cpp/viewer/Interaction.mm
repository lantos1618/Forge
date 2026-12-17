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
constexpr double paPerMPa=1.e6;
constexpr double paPerBar=1.e5, cubicCmPerCubicM=1.e6, msPerSecond=1.e3;
NSString *const playbackKey=@"timeScale";
NSString *const gasFormat=@"%@     %.2f bar abs     %.2f cm³     %.0f K     Gas %.2f N";
NSString *const heatFormat=@"    +%.2f J", *const timeFormat=@"%.1f ms  ·  %g×";
constexpr double tickInterval=1.0/120, maxCatchUp=0.1;
constexpr double quietAngularSpeed=0.001, quietSpeed=2e-5, quietDuration=0.06;
constexpr auto invalid="Missing rigid assembly data";
NSString *const parameters=@"parameters", *const scene=@"scene", *const children=@"children";
NSString *const rotation=@"rotation", *const translation=@"translation", *const joints=@"joints";
NSString *const kind=@"kind", *const hinge=@"hinge", *const slide=@"slide";
NSString *const angleFormat=@"%.1f°", *const travelFormat=@"%.2f mm", *const springFormat=@"Spring %.2f N";
NSString *const pairFormat=@"%@ ↔ %@", *const separator=@"     ", *const freeMotion=@"No contact";
NSString *const lineBreak=@"\n";
NSString *const coils=@"coils", *const coilName=@"name", *const yieldStrength=@"yieldStrength";
NSString *const coilMethod=@"method", *const coilRate=@"rate";
NSString *const linkedBody=@"b";
NSString *const bendFormat=@"%@   %.1f MPa    Peak %.1f MPa%@";
NSString *const bendDetails=@"%@   %.3f N·m    Yield %.1f MPa";
NSString *const bendReadout=@"Bending   %.1f°    %.3f N·m";
constexpr float noStress=-1;
NSString *const wireFormat=@"%@   %.1f N/m    %.0f MPa    Peak %.0f MPa%@";
NSString *const wireDetails=@"%@   %.2f mm compressed    %.2f N\n%@\nYield %.0f MPa   ·   Estimated von Mises stress";
NSString *const atBind=@"  ·  Bind", *const pastYield=@"  ·  Yield", *const unloaded=@"";
cad::Vec3 metres(simd_float3 point) {
    return {point.x/mmPerMetre,point.y/mmPerMetre,point.z/mmPerMetre};
}
}

@implementation Interaction {
    __weak Viewport *_view;
    NSTextField *_label;
    NSTimer *_timer;
    std::unique_ptr<System> _system;
    NSArray *_children, *_joints, *_coils;
    double _last, _quiet, _scale, _simulated, _heatEnd;
    BOOL _held;
    BOOL _hasFlexures;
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
- (BOOL)hasStress { return _hasFlexures || _coils.count; }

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
    auto summary=[NSMutableArray array], details=[NSMutableArray array];
    if (self.hasStress) {
        auto lines=[NSMutableArray array];
        double worst=-1;
        if (_hasFlexures) {
            std::vector<float> ratios(state.bodies.size(),noStress);
            double angle=0, moment=0;
            for (NSUInteger i=0;i<_joints.count;++i) {
                NSDictionary *link=_joints[i];
                const auto yield=[link[yieldStrength] doubleValue];
                if (!(yield>0)) continue;
                const auto& joint=state.joints[i];
                const auto body=[link[linkedBody] unsignedIntegerValue];
                const auto ratio=joint.peakStress/yield;
                if (body<ratios.size()) ratios[body]=std::max(ratios[body],float(joint.stress/yield));
                auto report=[NSString stringWithFormat:bendFormat,link[coilName],
                    joint.stress/paPerMPa,joint.peakStress/paPerMPa,ratio>=1?pastYield:unloaded];
                [lines addObject:[NSString stringWithFormat:bendDetails,report,joint.springTorque,yield/paPerMPa]];
                if (ratio>worst) {
                    worst=ratio;
                    self.wireReadout.stringValue=report;
                    self.wireReadout.textColor=ratio>=1 ? NSColor.systemOrangeColor : _label.textColor;
                    angle=joint.position;
                    moment=joint.springTorque;
                }
            }
            [_view applyBodyStress:ratios];
            [summary addObject:[NSString stringWithFormat:bendReadout,angle*degreesPerRad,moment]];
        }
        for (NSUInteger i=0;i<_coils.count;++i) {
            const auto& sample=state.coils[i];
            NSDictionary *wire=_coils[i];
            const auto yield=[wire[yieldStrength] doubleValue];
            const auto ratio=sample.peakStress/yield;
            NSString *flag=sample.bound ? atBind : ratio>=1 ? pastYield : unloaded;
            auto report=[NSString stringWithFormat:wireFormat,[wire[coilMethod] capitalizedString],
                [wire[coilRate] doubleValue],sample.stress/paPerMPa,sample.peakStress/paPerMPa,flag];
            [lines addObject:[NSString stringWithFormat:wireDetails,wire[coilName],sample.compression*mmPerMetre,
                sample.force,report,yield/paPerMPa]];
            if (ratio>worst) {
                worst=ratio;
                if (![self.wireReadout.stringValue isEqual:report]) self.wireReadout.stringValue=report;
                self.wireReadout.textColor=ratio>=1 ? NSColor.systemOrangeColor : _label.textColor;
            }
        }
        self.wireReadout.toolTip=[lines componentsJoinedByString:lineBreak];
    }
    [_view applyTransforms:transforms];
    for (const auto& c:state.contacts) {
        NSArray *a=_children[c.a][c.childA], *b=_children[c.b][c.childB];
        auto pair=[NSString stringWithFormat:pairFormat,a.lastObject,b.lastObject];
        if (!details.count) [summary insertObject:pair atIndex:0];
        [details addObject:pair];
    }
    if (!self.gasReadout.superview.hidden)
        [summary insertObject:[NSString stringWithFormat:timeFormat,_simulated*msPerSecond,_scale] atIndex:0];
    else if (!details.count) [summary insertObject:freeMotion atIndex:0];
    NSMutableArray *gasLines=[NSMutableArray array];
    for (NSUInteger i=0;i<state.joints.size();++i) {
        const auto& j=state.joints[i];
        NSString *type=_joints[i][kind];
        if ([type isEqual:hinge] && !_joints[i][yieldStrength])
            [summary addObject:[NSString stringWithFormat:angleFormat,j.position*degreesPerRad]];
        if ([type isEqual:slide]) {
            [summary addObject:[NSString stringWithFormat:travelFormat,j.position*mmPerMetre]];
            [summary addObject:[NSString stringWithFormat:springFormat,std::abs(j.springForce)]];
            if (j.volume>0) {
                NSString *line=[NSString stringWithFormat:gasFormat,_joints[i][coilName],j.pressure/paPerBar,
                    j.volume*cubicCmPerCubicM,j.temperature,j.gasForce];
                if (j.heatAdded>0) line=[line stringByAppendingFormat:heatFormat,j.heatAdded];
                [gasLines addObject:line];
            }
        }
    }
    if (gasLines.count) {
        self.gasReadout.stringValue=gasLines.firstObject;
        self.gasReadout.toolTip=[gasLines componentsJoinedByString:lineBreak];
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
    _coils=nil;
    _hasFlexures=NO;
    self.gasReadout.superview.hidden=YES;
    _simulated=_heatEnd=0;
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
        for (NSDictionary *link in _joints) if (link[yieldStrength]) _hasFlexures=YES;
        _coils=model[coils];
        _children=model[children];
        auto config=cad::mechanism::readConfig(values);
        if (config.joints.size()!=_joints.count || _children.count!=assembly.assembly.poses.size()
            || config.coils.size()!=_coils.count)
            throw std::invalid_argument(invalid);
        _scale=model[playbackKey]?[model[playbackKey] doubleValue]:1;
        if (!(_scale>0 && _scale<=1)) throw std::invalid_argument(invalid);
        bool gas=false;
        for (auto& link:config.joints) if (link.chamber) {
            gas=true;
            if (link.chamber->heatJ>0) _heatEnd=std::max(_heatEnd,link.chamber->heatDuration);
        }
        _system=std::make_unique<System>(std::move(assembly.assembly),std::move(config));
        self.gasReadout.superview.hidden=!gas;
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
    _simulated=0;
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
    const double elapsed=_scale*std::min(now-_last,maxCatchUp);
    if (elapsed<=0) return;
    _last=now;
    try {
        const auto& s=_system->step(elapsed);
        _simulated+=elapsed;
        [self drawState];
        bool quiet=!_held && _simulated>=_heatEnd;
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
