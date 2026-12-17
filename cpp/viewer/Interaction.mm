#import "Interaction.h"
#import "Viewport.h"
#import "PressureBar.h"
#import <QuartzCore/QuartzCore.h>
#include "../src/mechanism_config.hpp"
#include <algorithm>
#include <cmath>
#include <memory>
#include <functional>
#include <utility>
#include <numbers>
#include <stdexcept>

namespace {
using cad::mechanism::System;
using State=cad::mechanism::State;
using Command=std::function<void(System&)>;
constexpr double mmPerMetre=1000, degreesPerRad=180/std::numbers::pi;
constexpr double paPerMPa=1.e6;
constexpr double msPerSecond=1.e3;
NSString *const playbackKey=@"timeScale";
NSString *const supplyKey=@"supply";
NSString *const valveKey=@"quickExhaust", *const passagesKey=@"passages";
NSString *const travelPair=@"Lift %.2f mm     Ram %.2f mm";
constexpr double quietFlow=1.e-6; // one mg/s
constexpr double halfDisplayUnitMM=0.005;
double travelMM(double position) {
    const double mm=position*mmPerMetre;
    return std::abs(mm)<halfDisplayUnitMM ? 0 : mm;
}
NSString *const timeFormat=@"%.1f ms  ·  %g×";
constexpr double tickInterval=1.0/120, maxCatchUp=0.1;
constexpr double activeAirStep=200.e-6, idleAirStep=0.5e-3, rateWindow=0.25;
// Acoustic work per simulated second grows with both the cell count and
// inverse pitch. Keep the active batch near one display frame at this load.
constexpr double referencePitch=0.003, referenceCells=15*15*19;
double airStep(const cad::air::Grid& grid) {
    const double cells=grid.width*grid.width*grid.depth;
    const double ratio=(referenceCells/cells)*std::min(1.,grid.spacing/referencePitch);
    return activeAirStep*std::min(1.,ratio);
}
constexpr auto solverQueue="Forge.Air";
NSString *const airTime=@"%.2f ms   %.3g× live / %g× set";
NSString *const airTiming=@"%.2f s elapsed during playback. The live rate is simulated time divided by wall time. The selected rate is an upper limit.";
NSString *const airTravel=@"Lift %.2f   Ram %.2f mm";
constexpr double quietAngularSpeed=0.001, quietSpeed=2e-5, quietDuration=0.06;
constexpr auto invalid="Missing rigid assembly data";
NSString *const parameters=@"parameters", *const scene=@"scene", *const children=@"children";
NSString *const rotation=@"rotation", *const translation=@"translation", *const joints=@"joints";
NSString *const kind=@"kind", *const hinge=@"hinge", *const slide=@"slide";
NSString *const angleFormat=@"%.1f°", *const travelFormat=@"%@ %.2f mm", *const springFormat=@"Spring %.2f N";
NSString *const pairFormat=@"%@ ↔ %@", *const separator=@"     ", *const freeMotion=@"No contact";
NSString *const lineBreak=@"\n";
NSString *const coils=@"coils", *const nameKey=@"name", *const yieldStrength=@"yieldStrength";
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
    std::shared_ptr<System> _system;
    // Air worlds are mutated only on _worker. The UI owns a completed,
    // immutable frame, including the rigid poses used by export and picking.
    dispatch_queue_t _worker;
    std::shared_ptr<const State> _airFrame;
    std::vector<Command> _commands;
    BOOL _inFlight;
    NSUInteger _generation;
    double _wallSeconds, _lastFrame, _rateStart, _rateSim, _liveRate;
    NSArray *_children, *_joints, *_coils;
    std::vector<bool> _hasSpring;
    double _last, _quiet, _scale, _simulated, _heatEnd;
    BOOL _held;
    BOOL _hasFlexures;
    std::size_t _pilotIndex, _cylinderIndex;
}

- (instancetype)initWithViewport:(Viewport *)view readout:(NSTextField *)label {
    if (!(self=[super init])) return nil;
    _view=view;
    _label=label;
    _worker=dispatch_queue_create(solverQueue,DISPATCH_QUEUE_SERIAL);
    __weak Interaction *owner=self;
    view.grabBegan=^(NSUInteger body,simd_float3 target) { [owner begin:body point:target]; };
    view.grabMoved=^(simd_float3 target) { [owner move:target]; };
    view.grabEnded=^{ [owner releaseGrip]; };
    return self;
}
- (BOOL)active { return _system!=nullptr; }
- (const State&)frameState { return _airFrame ? *_airFrame : _system->state(); }
- (BOOL)hasValve { return _system && [self frameState].quickExhaust.has_value(); }
- (void)issue:(Command)command {
    if (_airFrame) _commands.emplace_back(std::move(command));
    else command(*_system);
}
- (void)setSupply:(BOOL)supplying {
    if (!self.hasValve) return;
    try {
        [self issue:[supplying](System& world){ world.setSupply(supplying); }];
        if (!_airFrame) [self drawState];
        [self start];
    } catch (const std::exception &e) {
        [self stop];
        _label.stringValue=[NSString stringWithUTF8String:e.what()];
    }
}
- (BOOL)hasStress { return _hasFlexures || _coils.count; }

// Keep a running solver only when the resolved assembly, links, air grid
// and every other input agree. Check the encoded data too, since a single
// builder input may drive both a pressure and a geometric dimension.
- (BOOL)updateSupplyFrom:(NSDictionary *)previous to:(NSDictionary *)next {
    if (!self.hasValve || !next[valveKey]) return NO;
    NSNumber *before=previous[valveKey][supplyKey], *after=next[valveKey][supplyKey];
    if (!before || !after || [before isEqual:after]) return NO;
    NSArray *a=previous[parameters], *b=next[parameters];
    if (a.count!=b.count) return NO;
    NSUInteger changes=0;
    for (NSUInteger i=0;i<a.count;++i) {
        if ([a[i] isEqual:b[i]]) continue;
        if (![before isEqual:a[i]] || ![after isEqual:b[i]]) return NO;
        ++changes;
    }
    if (changes!=1) return NO;
    NSMutableDictionary *expected=[previous mutableCopy], *valve=[previous[valveKey] mutableCopy];
    valve[supplyKey]=after;
    expected[valveKey]=valve;
    expected[parameters]=b;
    if (![expected isEqual:next]) return NO;
    const double pascals=after.doubleValue;
    [self issue:[pascals](System& world){ world.setSupplyPressure(pascals); }];
    [self start];
    return YES;
}

- (NSArray *)pose {
    if (!_system) return nil;
    auto result=[NSMutableArray array];
    for (const auto& b:[self frameState].bodies) {
        const auto q=b.rotation;
        const auto v=b.translation;
        [result addObject:@{rotation:@[@(q.w),@(q.x),@(q.y),@(q.z)],translation:@[@(v.x),@(v.y),@(v.z)]}];
    }
    return result;
}

- (void)drawState {
    const auto& state=[self frameState];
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
                auto report=[NSString stringWithFormat:bendFormat,link[nameKey],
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
            [(state.air ? details : summary) addObject:[NSString stringWithFormat:bendReadout,angle*degreesPerRad,moment]];
        }
        for (NSUInteger i=0;i<_coils.count;++i) {
            const auto& sample=state.coils[i];
            NSDictionary *wire=_coils[i];
            const auto yield=[wire[yieldStrength] doubleValue];
            const auto ratio=sample.peakStress/yield;
            NSString *flag=sample.bound ? atBind : ratio>=1 ? pastYield : unloaded;
            auto report=[NSString stringWithFormat:wireFormat,[wire[coilMethod] capitalizedString],
                [wire[coilRate] doubleValue],sample.stress/paPerMPa,sample.peakStress/paPerMPa,flag];
            [lines addObject:[NSString stringWithFormat:wireDetails,wire[nameKey],sample.compression*mmPerMetre,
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
    [self.pressureBar update:state poses:transforms];
    for (const auto& c:state.contacts) {
        NSArray *a=_children[c.a][c.childA], *b=_children[c.b][c.childB];
        auto pair=[NSString stringWithFormat:pairFormat,a.lastObject,b.lastObject];
        if (!details.count && !state.quickExhaust) [summary insertObject:pair atIndex:0];
        [details addObject:pair];
    }
    if (state.air) {
        [summary insertObject:[NSString stringWithFormat:airTime,_simulated*msPerSecond,_liveRate,_scale] atIndex:0];
        [details insertObject:[NSString stringWithFormat:airTiming,_wallSeconds] atIndex:0];
    } else if (!self.pressureBar.panel.hidden)
        [summary insertObject:[NSString stringWithFormat:timeFormat,_simulated*msPerSecond,_scale] atIndex:0];
    else if (!details.count) [summary insertObject:freeMotion atIndex:0];
    if (state.quickExhaust) [summary addObject:[NSString stringWithFormat:state.air ? airTravel : travelPair,
        std::max(0.,-state.joints[_pilotIndex].position)*mmPerMetre,
        travelMM(state.joints[_cylinderIndex].position)]];
    for (NSUInteger i=0;i<state.joints.size();++i) {
        if (state.quickExhaust && (i==_pilotIndex || i==_cylinderIndex)) continue;
        const auto& j=state.joints[i];
        NSString *type=_joints[i][kind];
        if ([type isEqual:hinge] && !_joints[i][yieldStrength])
            [summary addObject:[NSString stringWithFormat:angleFormat,j.position*degreesPerRad]];
        if ([type isEqual:slide]) {
            auto readouts=state.air ? details : summary;
            [readouts addObject:[NSString stringWithFormat:travelFormat,_joints[i][nameKey],travelMM(j.position)]];
            if (_hasSpring[i])
                [readouts addObject:[NSString stringWithFormat:springFormat,std::abs(j.springForce)]];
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
    _last=_lastFrame=_rateStart=CACurrentMediaTime();
    _rateSim=_simulated;
    _liveRate=0;
    __weak Interaction *owner=self;
    _timer=[NSTimer timerWithTimeInterval:tickInterval repeats:YES block:^(NSTimer *) { [owner tick]; }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)clearClock {
    // Invalidate callbacks already queued by a reset or a replaced design.
    ++_generation;
    _inFlight=NO;
    _commands.clear();
    _simulated=_wallSeconds=_liveRate=0;
}
- (void)load:(NSDictionary *)model {
    [self stop];
    [_view cancelGrab];
    [self clearClock];
    _airFrame.reset();
    _system.reset();
    _coils=nil;
    _hasFlexures=NO;
    [self.pressureBar clear];
    _heatEnd=0;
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
        if (const auto& q=config.quickExhaust) {
            _pilotIndex=q->pilot;
            _cylinderIndex=q->cylinder;
            __weak Interaction *owner=self;
            self.pressureBar.selectSupply=^(BOOL supplying){ [owner setSupply:supplying]; };
        }
        [self.pressureBar load:config joints:_joints passages:model[valveKey][passagesKey]];
        _hasSpring.clear();
        for (const auto& link:config.joints) {
            _hasSpring.push_back(link.stiffness>0);
            if (link.chamber && link.chamber->heatJ>0)
                _heatEnd=std::max(_heatEnd,link.chamber->heatDuration);
        }
        _system=std::make_shared<System>(std::move(assembly.assembly),std::move(config));
        if (_system->state().air) _airFrame=std::make_shared<State>(_system->state());
        [self drawState];
        [self start];
    } catch (const std::exception &e) {
        [self.pressureBar clear];
        _label.stringValue=[NSString stringWithUTF8String:e.what()];
    }
}
- (void)reset:(id)sender {
    [self stop];
    [_view cancelGrab];
    if (!_system) return;
    [self clearClock];
    [self issue:[](System& world){ world.reset(); }];
    if (!_airFrame) [self drawState];
    [self start];
}
- (void)begin:(NSUInteger)body point:(simd_float3)target {
    if (!_system) return;
    try {
        [self issue:[body,target](System& world){ world.grab(cad::BodyId(body),metres(target)); }];
        _held=YES;
        [self start];
    } catch (const std::exception &e) {
        [_view cancelGrab];
        _label.stringValue=[NSString stringWithUTF8String:e.what()];
    }
}
- (void)move:(simd_float3)target {
    if (!_held) return;
    [self issue:[target](System& world){ world.drag(metres(target)); }];
    [self tick];
}
- (void)releaseGrip {
    if (!_held) return;
    [self tick];
    [self issue:[](System& world){ world.release(); }];
    _held=NO;
}
- (void)presentStep:(double)dt {
    _simulated+=dt;
    const auto& s=[self frameState];
    if (s.air) {
        const auto now=CACurrentMediaTime();
        _wallSeconds+=now-_lastFrame;
        _lastFrame=now;
        const double interval=now-_rateStart;
        if (interval>=rateWindow || (_liveRate==0 && interval>0)) {
            _liveRate=(_simulated-_rateSim)/interval;
            _rateSim=_simulated;
            _rateStart=now;
        }
    }
    [self drawState];
    bool quiet=!_held && _commands.empty() && _simulated>=_heatEnd;
    if (s.air && s.air->active) quiet=false;
    if (const auto& q=s.quickExhaust)
        quiet &= std::max({std::abs(q->inletFlow),std::abs(q->transferFlow),
            std::abs(q->ventFlow),std::abs(q->exhaustFlow)})<quietFlow;
    for (const auto& b:s.bodies)
        quiet &= cad::norm(b.angularVelocity)<quietAngularSpeed && cad::norm(b.velocity)<quietSpeed;
    _quiet=quiet ? _quiet+dt : 0;
    if (_quiet>=quietDuration) [self stop];
}
- (void)stepAir:(double)dt {
    // Never build up a backlog of missed frames. New hand and pilot actions
    // are applied in order at the next step boundary on the same queue.
    _inFlight=YES;
    auto world=_system;
    auto commands=std::exchange(_commands,{});
    const auto generation=_generation;
    __weak Interaction *owner=self;
    dispatch_async(_worker,^{
        std::shared_ptr<const State> frame;
        NSString *failure=nil;
        try {
            for (const auto& command:commands) command(*world);
            frame=std::make_shared<State>(world->step(dt));
        } catch (const std::exception& e) {
            world->release();
            failure=[NSString stringWithUTF8String:e.what()];
        }
        dispatch_async(dispatch_get_main_queue(),^{
            Interaction *live=owner;
            if (!live || generation!=live->_generation) return;
            live->_inFlight=NO;
            if (failure) {
                [live stop];
                live->_commands.clear();
                [live->_view cancelGrab];
                live->_label.stringValue=failure;
            } else {
                live->_airFrame=frame;
                [live presentStep:dt];
            }
        });
    });
}
- (void)tick {
    if (!_timer || !_system || _inFlight) return;
    const auto now=CACurrentMediaTime();
    const double elapsed=_scale*std::min(now-_last,maxCatchUp);
    if (elapsed<=0) return;
    _last=now;
    if (_airFrame) {
        const auto& valve=_airFrame->quickExhaust;
        const bool venting=valve && !valve->supplying && std::abs(valve->ventFlow)>=quietFlow;
        const bool disturbed=_airFrame->air->active || venting || _held || !_commands.empty();
        [self stepAir:std::min(elapsed,disturbed ? airStep(_airFrame->air->grid) : idleAirStep)];
        return;
    }
    try {
        _system->step(elapsed);
        [self presentStep:elapsed];
    } catch (const std::exception &e) {
        [self stop];
        _system->release();
        [_view cancelGrab];
        _label.stringValue=[NSString stringWithUTF8String:e.what()];
    }
}
@end
