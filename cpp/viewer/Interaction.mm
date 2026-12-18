#import "Interaction.h"
#import "Viewport.h"
#import "PressureBar.h"
#import <QuartzCore/QuartzCore.h>
#include "AirPlayback.hpp"
#include "MechanismTape.hpp"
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
NSString *const speedFormat=@"%g×";
constexpr double tickInterval=1.0/120, maxCatchUp=0.1;
enum class Mode:NSInteger { Live, Baked };
constexpr CGFloat transportRow=36, transportPad=10, transportGap=6;
constexpr CGFloat controlHeight=26, modeWidth=124, captureWidth=78, playWidth=28, timeWidth=90;
constexpr CGFloat transportFont=12;
NSString *const liveLabel=@"Live", *const bakedLabel=@"Baked", *const pausedLabel=@"Paused", *const runMode=@"Run mode";
NSString *const capture=@"Capture", *const finish=@"Finish";
NSString *const startCapture=@"Capture live solver frames. R restarts the run and capture.";
NSString *const endCapture=@"Finish capture and inspect the baked frames";
NSString *const chooseMode=@"Capture in Live, then use Baked to review. Live returns to the latest solver state.";
NSString *const captureHint=@"Capture to enable Baked", *const frameCount=@"Baked · %lu frames";
NSString *const capturing=@"Capturing · %lu frames", *const playIcon=@"play.fill", *const pauseIcon=@"pause.fill";
NSString *const capturingStart=@"Capturing · drag or press R", *const capturedPose=@"1 captured frame";
NSString *const playTitle=@"Play   Space", *const pauseTitle=@"Pause   Space", *const space=@" ";
NSString *const scrubTitle=@"Baked frames   ← →", *const seconds=@"%.3f s", *const milliseconds=@"%.3f ms";
NSString *const bakedTime=@"Baked · %g×", *const capturedGrid=@"%@   %zu transport steps";
constexpr auto solverQueue="Forge.Air";
NSString *const airTime=@"%.3g× live / %g× set";
NSString *const airIdle=@"Idle / %g× set";
NSString *const airTitle=@"Air · %@";
NSString *const coupledTitle=@"Metal · QEV";
NSString *const uniformAir=@"Uniform", *const adaptiveAir=@"Adaptive";
NSString *const airResolution=@"%@   %zu active cells   %zu coarse blocks   %zu grid rebuilds\n%zu cell updates of %zu uniform equivalents";
NSString *const airTiming=@"3D air solver   %@\n%zu transport steps   %zu GPU submissions\n%zu GPU chamber updates   %zu GPU slide steps   %zu CPU contact steps\n%.3f s wall time during playback   %.3g× average\nLast batch   %.4g ms simulated in %.4g ms of solver work\nLive speed uses completed simulation time divided by elapsed wall time. The selected speed is a target.";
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
    NSTextField *_label, *_title;
    NSString *_defaultTitle;
    NSTimer *_timer;
    NSSegmentedControl *_mode;
    NSButton *_capture, *_play;
    NSTextField *_hint, *_position;
    NSSlider *_timeline;
    NSTimer *_replay;
    viewer::MechanismTape _tape;
    std::size_t _index;
    double _origin;
    BOOL _baked, _paused, _capturing, _airReset;
    std::shared_ptr<System> _system;
    // Air worlds are mutated only on _worker. The UI owns a completed,
    // immutable frame, including the rigid poses used by export and picking.
    dispatch_queue_t _worker;
    std::shared_ptr<const State> _airFrame;
    std::vector<Command> _commands;
    BOOL _switching;
    viewer::air::Playback _playback;
    NSUInteger _generation;
    double _supply;
    NSArray *_children, *_joints, *_coils;
    std::vector<bool> _hasSpring;
    double _last, _quiet, _scale, _simulated, _heatEnd;
    BOOL _held;
    BOOL _hasFlexures;
    std::size_t _pilotIndex, _cylinderIndex;
}

- (instancetype)initWithViewport:(Viewport *)view readout:(NSTextField *)label title:(NSTextField *)title {
    if (!(self=[super init])) return nil;
    _view=view;
    _label=label;
    _title=title;
    _defaultTitle=title.stringValue;
    [self addTransport:label.superview];
    _worker=dispatch_queue_create(solverQueue,DISPATCH_QUEUE_SERIAL);
    __weak Interaction *owner=self;
    view.grabBegan=^(NSUInteger body,simd_float3 target) { [owner begin:body point:target]; };
    view.grabMoved=^(simd_float3 target) { [owner move:target]; };
    view.grabEnded=^{ [owner releaseGrip]; };
    return self;
}
- (BOOL)active { return _system!=nullptr; }
- (const State&)liveState { return _airFrame ? *_airFrame : _system->state(); }
- (const State&)frameState { return _baked ? _tape.state(_index) : [self liveState]; }
- (double)displayTime { return _baked ? _tape.time(_index) : _simulated; }

+ (CGFloat)transportHeight { return transportRow; }
- (void)addTransport:(NSView *)panel {
    const CGFloat y=NSHeight(panel.bounds), width=NSWidth(panel.bounds);
    [panel setFrameSize:NSMakeSize(width,y+transportRow)];
    _mode=[NSSegmentedControl segmentedControlWithLabels:@[liveLabel,bakedLabel]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(changeMode:)];
    _mode.frame=NSMakeRect(transportPad,y,modeWidth,controlHeight);
    _mode.segmentDistribution=NSSegmentDistributionFillEqually;
    _mode.accessibilityLabel=runMode;
    _mode.toolTip=chooseMode;
    [panel addSubview:_mode];
    _capture=[NSButton buttonWithTitle:capture target:self action:@selector(toggleCapture:)];
    _capture.frame=NSMakeRect(NSMaxX(_mode.frame)+transportGap,y,captureWidth,controlHeight);
    _capture.controlSize=NSControlSizeSmall;
    [panel addSubview:_capture];
    _play=[NSButton buttonWithTitle:unloaded target:self action:@selector(togglePlay:)];
    _play.bordered=NO;
    _play.contentTintColor=NSColor.systemTealColor;
    _play.frame=NSMakeRect(NSMaxX(_capture.frame)+transportGap,y,playWidth,controlHeight);
    [panel addSubview:_play];
    _position=[NSTextField labelWithString:unloaded];
    _position.font=[NSFont monospacedDigitSystemFontOfSize:transportFont weight:NSFontWeightMedium];
    _position.frame=NSMakeRect(width-timeWidth-transportPad,y+(controlHeight-_position.frame.size.height)/2,
                               timeWidth,_position.frame.size.height);
    _position.alignment=NSTextAlignmentRight;
    [panel addSubview:_position];
    const CGFloat left=NSMaxX(_play.frame)+transportGap, trackWidth=NSMinX(_position.frame)-left-transportGap;
    _hint=[NSTextField labelWithString:captureHint];
    _hint.font=_position.font;
    _hint.frame=NSMakeRect(left,NSMinY(_position.frame),trackWidth,NSHeight(_position.frame));
    _hint.alignment=NSTextAlignmentCenter;
    [panel addSubview:_hint];
    _timeline=[NSSlider sliderWithValue:0 minValue:0 maxValue:1 target:self action:@selector(scrub:)];
    _timeline.frame=NSMakeRect(left,y,trackWidth,controlHeight);
    _timeline.controlSize=NSControlSizeSmall;
    _timeline.continuous=YES;
    _timeline.trackFillColor=NSColor.systemTealColor;
    _timeline.toolTip=_timeline.accessibilityLabel=scrubTitle;
    [panel addSubview:_timeline];
}
- (void)refreshTransport {
    const BOOL playing=_baked ? _replay!=nil : !_paused;
    NSString *label=playing ? pauseTitle : playTitle;
    _play.image=[NSImage imageWithSystemSymbolName:playing ? pauseIcon : playIcon accessibilityDescription:label];
    _play.toolTip=_play.accessibilityLabel=label;
    _mode.selectedSegment=NSInteger(_baked ? Mode::Baked : Mode::Live);
    [_mode setEnabled:_tape.size()>0 forSegment:NSInteger(Mode::Baked)];
    _capture.title=_capturing ? finish : capture;
    _capture.toolTip=_capturing ? endCapture : startCapture;
    _capture.contentTintColor=_capturing ? NSColor.systemRedColor : NSColor.labelColor;
    _capture.enabled=!_baked;
    _hint.hidden=_baked;
    _timeline.hidden=!_baked;
    _timeline.maxValue=_tape.size()>1 ? _tape.size()-1 : 1;
    _timeline.enabled=_tape.size()>1;
    _play.enabled=!_baked || _timeline.enabled;
}
- (void)appendFrame {
    _tape.append(_simulated,_airFrame ? _airFrame : std::make_shared<State>(_system->state()));
}
- (void)pauseReplay {
    [_replay invalidate];
    _replay=nil;
}
- (void)enterBaked:(BOOL)baked {
    if (_baked==baked || (baked && !_tape.size())) return;
    [_view cancelGrab];
    [self pauseReplay];
    _baked=baked;
    _capturing=NO;
    _index=0;
    // An outstanding air batch can still publish its completed live state.
    // presentStep stops the chain before the next submit while reviewing.
    if (baked && !_airFrame) [self stop];
    if (!baked) [self start];
    [self refreshTransport];
    [self drawState];
}
- (void)changeMode:(NSSegmentedControl *)sender {
    [self enterBaked:sender.selectedSegment==NSInteger(Mode::Baked)];
}
- (void)toggleCapture:(id)sender {
    if (_baked || !_system) return;
    if (_capturing) { [self enterBaked:YES]; return; }
    _tape.clear();
    _capturing=YES;
    if (!_airReset) [self appendFrame];
    [self refreshTransport];
    [self drawState];
}
- (void)seekFrame:(NSInteger)index {
    [self pauseReplay];
    _index=std::clamp<NSInteger>(index,0,_tape.size()-1);
    [self refreshTransport];
    [self drawState];
}
- (void)scrub:(NSSlider *)sender {
    if (_baked) [self seekFrame:std::lround(sender.doubleValue)];
}
- (void)replayTick {
    const double time=_origin+_scale*(CACurrentMediaTime()-_last);
    const auto next=_tape.indexAt(time);
    if (_index==next) return;
    _index=next;
    if (_index+1==_tape.size()) {
        [self pauseReplay];
        [self refreshTransport];
    }
    [self drawState];
}
- (void)togglePlay:(id)sender {
    if (!_system || !_play.enabled) return;
    if (!_baked) {
        [_view cancelGrab];
        _paused=!_paused;
        if (!_paused) [self start];
        else if (!_airFrame) [self stop];
    } else if (_replay) [self pauseReplay];
    else {
        if (_index+1==_tape.size()) _index=0;
        _origin=_tape.time(_index);
        _last=CACurrentMediaTime();
        __weak Interaction *owner=self;
        _replay=[NSTimer scheduledTimerWithTimeInterval:tickInterval repeats:YES block:^(NSTimer *) { [owner replayTick]; }];
    }
    [self refreshTransport];
    [self drawState];
}
- (BOOL)handleKey:(NSEvent *)event {
    if (!self.active) return NO;
    auto key=event.charactersIgnoringModifiers;
    if ([key isEqual:space]) [self togglePlay:nil];
    else if (_baked && key.length==1 && [key characterAtIndex:0]==NSLeftArrowFunctionKey)
        [self seekFrame:NSInteger(_index)-1];
    else if (_baked && key.length==1 && [key characterAtIndex:0]==NSRightArrowFunctionKey)
        [self seekFrame:NSInteger(_index)+1];
    else return NO;
    return YES;
}
- (BOOL)hasValve { return _system && [self frameState].quickExhaust.has_value(); }
- (void)issue:(Command)command {
    if (_airFrame) _commands.emplace_back(std::move(command));
    else command(*_system);
}
- (void)setSupply:(BOOL)supplying {
    if (!self.hasValve) return;
    if (_baked) { [self drawState]; return; }
    try {
        _switching=YES;
        [self issue:[supplying](System& world){ world.setSupply(supplying); }];
        if (!_airFrame) [self drawState];
        [self start];
    } catch (const std::exception &e) {
        [self stop];
        _label.stringValue=[NSString stringWithUTF8String:e.what()];
    }
}
- (BOOL)hasStress { return _hasFlexures || _coils.count; }

// Playback is a presentation choice. Pressure is a boundary condition.
// Reuse the entire world only when every other solver input still matches.
- (BOOL)updateLiveFrom:(NSDictionary *)previous to:(NSDictionary *)next {
    if (!_system || !next || !previous) return NO;
    NSNumber *before=previous[valveKey][supplyKey], *after=next[valveKey][supplyKey];
    if ((before || after) && (!before || !after || !self.hasValve)) return NO;
    const bool pressureChanged=before && ![before isEqual:after];
    const double scale=[next[playbackKey] doubleValue];
    if (!(scale>0 && scale<=1) || (!pressureChanged && scale==_scale)) return NO;
    NSMutableDictionary *expected=[previous mutableCopy];
    expected[playbackKey]=next[playbackKey];
    if (pressureChanged) {
        // A single builder input can drive both pressure and a dimension.
        // Only the encoded supply parameter is allowed to change here.
        NSArray *a=previous[parameters], *b=next[parameters];
        if (a.count!=b.count) return NO;
        NSUInteger changes=0;
        for (NSUInteger i=0;i<a.count;++i) {
            if ([a[i] isEqual:b[i]]) continue;
            if (![before isEqual:a[i]] || ![after isEqual:b[i]]) return NO;
            ++changes;
        }
        if (changes!=1) return NO;
        NSMutableDictionary *valve=[previous[valveKey] mutableCopy];
        valve[supplyKey]=after;
        expected[valveKey]=valve;
        expected[parameters]=b;
    }
    if (![expected isEqual:next]) return NO;
    if (_replay) {
        _origin=[self displayTime];
        _last=CACurrentMediaTime();
    }
    _scale=scale;
    if (pressureChanged) {
        if (_baked) [self enterBaked:NO];
        _switching=YES;
        _supply=after.doubleValue;
        [self issue:[pascals=_supply](System& world){ world.setSupplyPressure(pascals); }];
        [self start];
    }
    [self drawState];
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
    const double time=[self displayTime];
    _position.stringValue=time<1 ? [NSString stringWithFormat:milliseconds,time*msPerSecond] :
                                   [NSString stringWithFormat:seconds,time];
    if (_baked) _timeline.integerValue=_index;
    else {
        if (_tape.size()>1) _hint.stringValue=[NSString stringWithFormat:_capturing ? capturing : frameCount,
                                                      (unsigned long)_tape.size()];
        else _hint.stringValue=_capturing ? capturingStart : (_tape.size() ? capturedPose : captureHint);
        _hint.textColor=_capturing ? NSColor.systemRedColor : NSColor.secondaryLabelColor;
    }
    if (!state.air) _title.stringValue=_baked ? bakedLabel : _paused ? pausedLabel : _defaultTitle;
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
    if (const auto& air=state.air) {
        NSString *backend=[NSString stringWithUTF8String:air->backend.c_str()];
        backend=air->backend==cad::air::cpuBackend ? backend.uppercaseString : backend.capitalizedString;
        auto device=[NSString stringWithUTF8String:air->device.c_str()];
        auto caption=air->backend==cad::air::coupledBackend ? coupledTitle : [NSString stringWithFormat:airTitle,backend];
        if (![_title.stringValue isEqual:caption]) _title.stringValue=caption;
        auto timing=_baked ? [NSString stringWithFormat:bakedTime,_scale] : _paused ? pausedLabel :
            _playback.running ? [NSString stringWithFormat:airTime,_playback.liveRate,_scale] :
            [NSString stringWithFormat:airIdle,_scale];
        [summary insertObject:timing atIndex:0];
        const double average=_playback.elapsed>0 ? _simulated/_playback.elapsed : 0;
        auto help=_baked ? [NSString stringWithFormat:capturedGrid,device,air->transportSteps] :
            [NSString stringWithFormat:airTiming,device,air->transportSteps,air->submissions,
            air->chamberSteps,air->rigidSteps,air->contactSteps,
            _playback.elapsed,average,_playback.lastAdvance*msPerSecond,_playback.lastWork*msPerSecond];
        auto mesh=[NSString stringWithFormat:airResolution,air->adaptive ? adaptiveAir : uniformAir,
            air->leafCells,air->coarseCells,air->remeshes,air->cellUpdates,air->uniformUpdates];
        help=[@[help,mesh] componentsJoinedByString:lineBreak];
        [details insertObject:help atIndex:0];
        _title.toolTip=help;
    } else if (!self.pressureBar.panel.hidden)
        [summary insertObject:[NSString stringWithFormat:speedFormat,_scale] atIndex:0];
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
    _playback.running=false;
    _held=NO;
    _quiet=0;
}
- (void)start {
    _quiet=0;
    if (_paused || _baked || _timer || _playback.running) return;
    _last=CACurrentMediaTime();
    if (_airFrame) {
        _playback.start(_last);
        [self stepAir];
        return;
    }
    __weak Interaction *owner=self;
    _timer=[NSTimer timerWithTimeInterval:tickInterval repeats:YES block:^(NSTimer *) { [owner tick]; }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)clearClock {
    // Invalidate callbacks already queued by a reset or a replaced design.
    ++_generation;
    _playback={};
    _switching=NO;
    _commands.clear();
    _simulated=0;
    [self pauseReplay];
    _paused=_baked=_airReset=NO;
    _index=0;
}
- (void)load:(NSDictionary *)model {
    [self stop];
    [_view cancelGrab];
    [self clearClock];
    _capturing=NO;
    _tape.clear();
    _airFrame.reset();
    _title.stringValue=_defaultTitle;
    _title.toolTip=nil;
    _supply=0;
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
            _supply=q->supply;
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
        [self refreshTransport];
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
    if (_capturing) _tape.clear();
    _airReset=bool(_airFrame);
    // A reset can supersede a queued regulator edit. Keep its chosen
    // pressure even when the old command never reached the worker.
    [self issue:[pascals=_supply](System& world){
        if (pascals>0) world.setSupplyPressure(pascals);
        world.reset();
    }];
    if (!_airFrame) {
        if (_capturing) [self appendFrame];
        [self drawState];
    }
    [self refreshTransport];
    [self start];
}
- (void)begin:(NSUInteger)body point:(simd_float3)target {
    if (!_system) return;
    if (_baked || _paused) { [_view cancelGrab]; return; }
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
    if (_capturing) [self appendFrame];
    if (_paused || _baked) {
        [self stop];
        [self drawState];
        return;
    }
    const auto& s=[self liveState];
    bool quiet=!_held && _commands.empty() && _simulated>=_heatEnd;
    if (s.air && s.air->active) quiet=false;
    if (const auto& q=s.quickExhaust)
        quiet &= std::max({std::abs(q->inletFlow),std::abs(q->transferFlow),
            std::abs(q->ventFlow),std::abs(q->exhaustFlow)})<quietFlow;
    for (const auto& b:s.bodies)
        quiet &= cad::norm(b.angularVelocity)<quietAngularSpeed && cad::norm(b.velocity)<quietSpeed;
    _quiet=quiet ? _quiet+dt : 0;
    if (_quiet>=quietDuration) [self stop];
    // Submit before presentation so the next batch overlaps Metal drawing.
    else if (s.air) [self stepAir];
    [self drawState];
}
- (void)stepAir {
    // Exactly one batch outstanding. The completion itself drives the
    // worker, independently of the viewport and the rigid-only timer.
    const auto batch=_playback.request(CACurrentMediaTime(),_scale,_switching);
    _switching=NO;
    auto world=_system;
    auto commands=std::exchange(_commands,{});
    const auto generation=_generation;
    const bool reset=_airReset;
    __weak Interaction *owner=self;
    dispatch_async(_worker,^{
        std::shared_ptr<const State> frame,initial;
        NSString *failure=nil;
        const double started=CACurrentMediaTime();
        try {
            for (const auto& command:commands) command(*world);
            if (reset) initial=std::make_shared<State>(world->state());
            frame=std::make_shared<State>(world->step(batch.advance));
        } catch (const std::exception& e) {
            world->release();
            failure=[NSString stringWithUTF8String:e.what()];
        }
        const double finished=CACurrentMediaTime();
        auto publish=^{
            Interaction *live=owner;
            if (!live || generation!=live->_generation) return;
            live->_airReset=NO;
            if (failure) {
                [live stop];
                live->_commands.clear();
                [live->_view cancelGrab];
                live->_label.stringValue=failure;
            } else {
                if (initial && live->_capturing) {
                    live->_tape.append(0,initial);
                    [live refreshTransport];
                }
                live->_airFrame=frame;
                live->_playback.complete(batch,finished-started,CACurrentMediaTime());
                [live presentStep:batch.advance];
            }
        };
        const double remaining=batch.displayAt-finished;
        if (failure || remaining<=0) dispatch_async(dispatch_get_main_queue(),publish);
        else dispatch_after(dispatch_time(DISPATCH_TIME_NOW,int64_t(remaining*NSEC_PER_SEC)),
                            dispatch_get_main_queue(),publish);
    });
}
- (void)tick {
    if (!_timer || !_system) return;
    const auto now=CACurrentMediaTime();
    const double elapsed=_scale*std::min(now-_last,maxCatchUp);
    if (elapsed<=0) return;
    _last=now;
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
