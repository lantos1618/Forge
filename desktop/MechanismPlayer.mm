#import "MechanismPlayer.h"
#import "Viewport.h"
#import "PressureBar.h"
#import "GasMonitor.h"
#import "SpectrumView.h"
#import "PlaybackRuler.h"
#import "RatePicker.h"
#import <QuartzCore/QuartzCore.h>
#include "AirPlayback.hpp"
#include "MechanismTape.hpp"
#include "PlaybackControls.h"
#include "PlaybackOptions.h"
#import "Schema.h"
#include "../engine/bindings/mechanism_config.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <memory>
#include <functional>
#include <utility>
#include <numbers>
#include <stdexcept>

namespace {
using cad::mechanism::System;
using namespace viewer::transport;
using State=cad::mechanism::State;
using Reset=viewer::MechanismTimeline::Reset;
using Command=std::function<void(System&)>;
constexpr double mmPerMetre=1000, degreesPerRad=180/std::numbers::pi;
constexpr double paPerMPa=1.e6, paPerBar=1.e5;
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
constexpr double tickInterval=1.0/120, maxCatchUp=0.1, measureWindow=0.25;
constexpr double spectrumRefreshSeconds=0.1;
NSString *const slideVelocity=@"%@ velocity", *const bodyVelocity=@"%@ · %@ velocity";
NSString *const bodyNames=@"bodies", *const unnamedBody=@"Body %zu";
NSString *const noVelocity=@"No body velocity in this recording";
NSArray<NSString *> *const velocityAxes=@[@"X",@"Y",@"Z"];
enum class Mode:NSInteger { Live, Baked };
constexpr CGFloat captureWidth=78;
NSString *const capture=@"Capture", *const finish=@"Finish";
NSString *const startCapture=@"Capture live solver frames. R resets the run and capture, then Space plays.";
NSString *const endCapture=@"Finish capture and inspect the baked frames";
NSString *const captureModeTip=@"Capture saves a take for Baked. Live returns to the latest solver state.";
NSString *const capturing=@"Capturing · %lu frames", *const capturePaused=@"Capture paused · %lu frames";
NSString *const bakedPlaying=@"Baked · playing", *const bakedPaused=@"Baked · paused";
NSString *const scrubTitle=@"Solved frames   ← →";
NSString *const reviewTip=@"Review solved frames with sound. Return to the latest sample to continue solving.";
NSString *const motionTitle=@"Motion", *const atRest=@"At rest", *const resetting=@"Resetting…";
NSString *const showMotion=@"Show motion and contact details", *const hideMotion=@"Hide motion and contact details";
NSString *const capturedGrid=@"%@   %zu transport steps";
constexpr auto solverQueue="Forge.Air";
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
NSString *const compactWire=@"%@   %.1f N/m\n%.0f MPa    Peak %.0f MPa%@";
NSString *const compactBend=@"%@   %.1f MPa\nPeak %.1f MPa%@";
NSString *const wireDetails=@"%@   %.2f mm compressed    %.2f N\n%@\nYield %.0f MPa   ·   Estimated von Mises stress";
NSString *const atBind=@"  ·  Bind", *const pastYield=@"  ·  Yield", *const unloaded=@"";
cad::Vec3 metres(simd_float3 point) {
    return {point.x/mmPerMetre,point.y/mmPerMetre,point.z/mmPerMetre};
}
}

@implementation MechanismPlayer {
    __weak Viewport *_view;
    NSTextField *_label, *_title;
    NSString *_defaultTitle;
    NSTimer *_timer;
    NSSegmentedControl *_mode;
    NSButton *_previous, *_play, *_next, *_latest, *_capture, *_reset;
    std::unique_ptr<Controls> _transport;
    NSArray<NSString *> *_features;
    NSArray<NSButton *> *_accessories;
    NSButton *_info;
    BOOL _collapsed;
    NSButton *_velocityButton;
    SpectrumView *_velocitySpectrum;
    const viewer::MechanismTape *_velocityTape;
    double _velocityEnd,_velocityRefresh;
    NSTextField *_hint, *_position;
    PlaybackRuler *_timeline;
    RatePicker *_rate;
    NSTimer *_replay;
    viewer::MechanismTimeline _frames;
    std::vector<cad::mechanism::GasSample> _trace;
    double _origin, _pendingTime;
    BOOL _paused, _airReset;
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
    NSArray *_children, *_joints, *_coils, *_bodyNames;
    std::vector<bool> _hasSpring;
    double _last, _quiet, _scale, _simulated, _heatEnd;
    double _measureAt, _measureFrom, _measured;
    BOOL _held;
    BOOL _hasFlexures;
    std::size_t _pilotIndex, _cylinderIndex;
    NSUInteger _panelChamber;
}

- (instancetype)initWithViewport:(Viewport *)view transport:(NSView *)panel readout:(NSTextField *)label title:(NSTextField *)title {
    if (!(self=[super init])) return nil;
    _view=view;
    _label=label;
    _title=title;
    _defaultTitle=title.stringValue;
    [self addTransport:panel];
    _worker=dispatch_queue_create(solverQueue,DISPATCH_QUEUE_SERIAL);
    __weak MechanismPlayer *owner=self;
    view.grabBegan=^(NSUInteger body,simd_float3 target) { [owner begin:body point:target]; };
    view.grabMoved=^(simd_float3 target) { [owner move:target]; };
    view.grabEnded=^{ [owner releaseGrip]; };
    return self;
}
- (BOOL)active { return _system!=nullptr; }
- (const State&)liveState { return _airFrame ? *_airFrame : _system->state(); }
- (const State&)frameState { return _frames.isLive() ? [self liveState] : _frames.tape().state(_frames.index()); }
- (double)displayTime { return _frames.isLive() ? _simulated : _frames.tape().time(_frames.index()); }
- (BOOL)solving { return _frames.isLive() && !_paused && (_timer || _playback.running); }

+ (CGFloat)transportHeight { return height+rulerHeight; }
- (NSSegmentedControl *)runMode { return _mode; }
- (NSArray<NSButton *> *)transportButtons {
    return [@[_reset,_play,_previous,_next,_latest,_info,_capture,_velocityButton] arrayByAddingObjectsFromArray:self.pressureBar.monitor.buttons ?: @[]];
}
- (void)setPlaybackControls:(NSArray<NSString *> *)controls {
    if (_features==controls || [_features isEqual:controls]) return;
    _features=[controls copy];
    [self.pressureBar setPlaybackControls:_features];
    if (!viewer::playback::allows(_features,viewer::playback::spectrum)) {
        _velocitySpectrum.hidden=YES;
        _velocityButton.contentTintColor=NSColor.labelColor;
    }
    if (self.active) [self refreshTransport];
}
- (void)addTransport:(NSView *)panel {
    [panel setFrameSize:NSMakeSize(width,MechanismPlayer.transportHeight)];
    _transport=std::make_unique<Controls>(panel,self,@selector(changeMode:),@selector(step:),@selector(togglePlay:),
                                        @selector(goToLatest),@selector(rateChanged:),@selector(resetRun:));
    auto& controls=*_transport;
    _reset=controls.reset;
    _mode=controls.mode;
    _mode.toolTip=captureModeTip;
    _previous=controls.back;
    _play=controls.toggle;
    _next=controls.forward;
    _latest=controls.latest;
    _rate=controls.rate;
    _hint=controls.status;
    _position=controls.position;
    _timeline=controls.ruler;
    _info=controls.detailsButton(showMotion,@selector(toggleDetails:));
    _capture=[NSButton buttonWithTitle:capture target:self action:@selector(toggleCapture:)];
    [_capture setFrameSize:NSMakeSize(captureWidth,rateHeight)];
    _capture.controlSize=NSControlSizeSmall;
    [panel addSubview:_capture];
    __weak MechanismPlayer *owner=self;
    _timeline.seek=^(double targetMs){ [owner seekTime:targetMs/msPerSecond]; };
    _timeline.toolTip=_timeline.accessibilityLabel=scrubTitle;
    _velocityButton=button(panel,self,spectrumIcon,velocitySpectrumTip,@selector(toggleVelocity:));
    _velocitySpectrum=[[SpectrumView alloc] initInCanvas:panel.superview];
    _velocitySpectrum.seek=_timeline.seek;
}
- (void)toggleDetails:(id)sender {
    _collapsed=!_collapsed;
    [self refreshTransport];
    if (_panelsChanged) _panelsChanged();
}
- (void)layoutSpectrum {
    [self.pressureBar.monitor layout];
    NSView *anchor=self.pressureBar.monitor.spectrumAnchor ?: _play.superview;
    if (!_velocitySpectrum.hidden) [_velocitySpectrum positionAboveTransport:anchor.frame expanded:NO];
}
- (void)setCompactStress:(BOOL)compact {
    if (_compactStress==compact) return;
    _compactStress=compact;
    if (self.active) [self drawState];
}
- (void)toggleVelocity:(id)sender {
    _velocitySpectrum.hidden=!_velocitySpectrum.hidden;
    _velocityButton.contentTintColor=_velocitySpectrum.hidden ? NSColor.labelColor : NSColor.systemTealColor;
    _velocityTape=nullptr;
    [self layoutSpectrum];
    if (_panelsChanged) _panelsChanged();
    [self updateVelocitySpectrum];
}
- (void)updateVelocitySpectrum {
    if (_velocitySpectrum.hidden || _velocityButton.hidden || !_system) return;
    const auto& tape=_frames.tape();
    if (!tape.size()) return;
    const auto now=CACurrentMediaTime(),end=tape.time(tape.size()-1);
    if (_velocityTape!=&tape || (_velocityEnd!=end && (![self solving] || now>=_velocityRefresh))) {
        _velocityTape=&tape;
        _velocityEnd=end;
        _velocityRefresh=now+spectrumRefreshSeconds;
        std::vector<double> times(tape.size()),values(tape.size());
        for (std::size_t i=0;i<tape.size();++i) times[i]=tape.time(i)*msPerSecond;
        NSUInteger joint=0;
        while (joint<_joints.count && ![_joints[joint][kind] isEqual:slide]) ++joint;
        if (joint<_joints.count) {
            _velocitySpectrum.sourceLabel=[NSString stringWithFormat:slideVelocity,_joints[joint][nameKey]];
            for (std::size_t i=0;i<tape.size();++i) values[i]=tape.state(i).joints[joint].speed;
        } else {
            // Keep the sign of the strongest component. Speed magnitude
            // would double the apparent frequency of a reversing flexure.
            const auto count=tape.state(0).bodies.size();
            const std::size_t body=_joints.count ? [_joints.lastObject[linkedBody] unsignedIntegerValue] : (count ? count-1 : 0);
            if (body>=count) { [_velocitySpectrum showUnavailable:noVelocity]; return; }
            auto components=[&](std::size_t i) {
                const auto v=tape.state(i).bodies[body].velocity;
                return std::array{v.x,v.y,v.z};
            };
            std::array<double,3> energy{};
            for (std::size_t i=0;i<tape.size();++i) {
                const auto v=components(i);
                for (std::size_t j=0;j<v.size();++j) energy[j]+=v[j]*v[j];
            }
            const auto axis=std::max_element(energy.begin(),energy.end())-energy.begin();
            NSString *name=body<_bodyNames.count ? _bodyNames[body] : [NSString stringWithFormat:unnamedBody,body];
            _velocitySpectrum.sourceLabel=[NSString stringWithFormat:bodyVelocity,name,velocityAxes[axis]];
            for (std::size_t i=0;i<tape.size();++i) values[i]=components(i)[axis];
        }
        [_velocitySpectrum showVelocity:times values:values];
    }
    [_velocitySpectrum seekToMs:[self displayTime]*msPerSecond];
}
- (void)refreshTransport {
    if (!_accessories && self.pressureBar.monitor) {
        NSArray *audio=[self.pressureBar.monitor attachTransportTo:_play.superview];
        _accessories=[@[_velocityButton] arrayByAddingObjectsFromArray:audio];
    }
    const BOOL live=_frames.isLive(), baked=_frames.isBaked(), history=!live && !baked;
    const BOOL playing=[self solving] || _replay;
    _transport->setPlaying(playing,!playing && history ? historyPlay : nil);
    _rate.toolTip=_rate.accessibilityLabel=live ? liveSpeed : speed;
    _rate.showsTarget=live;
    _mode.selectedSegment=NSInteger(baked ? Mode::Baked : Mode::Live);
    [_mode setEnabled:!_airReset && _frames.captured()>0 forSegment:NSInteger(Mode::Baked)];
    _reset.enabled=!_airReset;
    _reset.toolTip=_reset.accessibilityLabel=baked ? rewindTip : resetRunTip;
    _capture.title=_frames.capturing() ? finish : capture;
    _capture.toolTip=_frames.capturing() ? endCapture : startCapture;
    _capture.contentTintColor=_frames.capturing() ? NSColor.systemRedColor : NSColor.labelColor;
    // A panel edit must never strand an active take without Finish.
    _capture.hidden=baked || (!viewer::playback::allows(_features,viewer::playback::capture) && !_frames.capturing());
    _capture.enabled=(live || _frames.capturing()) && !_airReset;
    _latest.hidden=!history;
    _velocityButton.hidden=self.pressureBar.gasAvailable || !viewer::playback::allows(_features,viewer::playback::spectrum);
    _info.hidden=!viewer::playback::allows(_features,viewer::playback::details);
    _label.superview.hidden=!self.active || _info.hidden || _collapsed;
    _info.contentTintColor=_collapsed ? NSColor.labelColor : NSColor.systemTealColor;
    _info.toolTip=_info.accessibilityLabel=_collapsed ? showMotion : hideMotion;
    _transport->layoutRuler(_info.hidden ? buttonInset : infoOffset,@[_capture]);
    _transport->layout(_accessories ?: @[_velocityButton]);
    _hint.toolTip=history ? reviewTip : nil;
    _play.enabled=!_airReset && (live || _frames.tape().size()>1);
}
- (void)updateRuler {
    const auto& tape=_frames.tape();
    const auto time=[self displayTime]*msPerSecond;
    _position.stringValue=simulationTime(time);
    [_timeline showStart:tape.size() ? tape.time(0)*msPerSecond : time
                     end:tape.size() ? tape.time(tape.size()-1)*msPerSecond : time current:time];
    _previous.enabled=_frames.index()>0;
    _next.enabled=_frames.isLive() ? !_airReset : _frames.index()+1<tape.size();
    NSString *status;
    if (_frames.isBaked()) status=_replay ? bakedPlaying : bakedPaused;
    else if (!_frames.isLive()) status=_replay ? replay : review;
    else if (_airReset) status=resetting;
    else if (_frames.capturing()) status=[NSString stringWithFormat:_paused ? capturePaused : capturing,
                                                                  (unsigned long)_frames.captured()];
    else if (_paused) status=idle;
    else if (![self solving]) status=atRest;
    else {
        const auto actual=_airFrame ? _playback.liveRate : _measured;
        status=actual>0 ? [NSString stringWithFormat:actualFormat,actual] : running;
    }
    if (![_hint.stringValue isEqual:status]) _hint.stringValue=status;
    _hint.textColor=_frames.capturing() && _frames.isLive() ? NSColor.systemRedColor : NSColor.secondaryLabelColor;
}
- (void)rateChanged:(RatePicker *)sender {
    const double scale=[sender.selectedItem.representedObject doubleValue];
    if (!_system || !(scale>0 && scale<=1) || scale==_scale) return;
    // Integrate the previous rate up to the input event. The existing timer
    // consumes this fraction on its next tick, even during continuous drags.
    // An in-flight air batch keeps its deadline and uses the new rate next.
    if (_replay || _timer) {
        const auto now=CACurrentMediaTime();
        const double elapsed=std::max(0.,now-_last);
        if (_replay) _origin+=_scale*elapsed;
        else _pendingTime=std::min(maxCatchUp,_pendingTime+_scale*elapsed);
        _last=now;
    }
    _scale=scale;
    if (!_frames.isLive()) [self drawState];
}
- (std::shared_ptr<const State>)snapshot {
    return _airFrame ? _airFrame : std::make_shared<State>(_system->state());
}
- (void)appendFrame { _frames.append(_simulated,[self snapshot],_trace); }
- (void)pauseReplay {
    [self.pressureBar.monitor pause];
    [_replay invalidate];
    _replay=nil;
}
- (void)pauseLive {
    [_view cancelGrab];
    _paused=YES;
    // A submitted air batch can finish. presentStep will stop the chain.
    if (!_airFrame) [self stop];
}
- (void)enterBaked:(BOOL)baked {
    if (_frames.isBaked()==baked || (baked && !_frames.captured())) return;
    [self pauseReplay];
    if (baked) {
        [self pauseLive];
        _frames.reviewCapture();
    } else {
        _frames.latest();
        _paused=NO;
        [self start];
    }
    [self refreshTransport];
    [self drawState];
}
- (void)changeMode:(NSSegmentedControl *)sender {
    if (_frames.isBaked() || sender.selectedSegment==NSInteger(Mode::Baked))
        [self enterBaked:sender.selectedSegment==NSInteger(Mode::Baked)];
    else if (!_frames.isLive()) [self goToLatest];
}
- (void)toggleCapture:(id)sender {
    if (!_system || !_capture.enabled || _frames.isBaked()) return;
    if (_frames.capturing()) { [self enterBaked:YES]; return; }
    _frames.startCapture([self snapshot]);
    [self refreshTransport];
    [self drawState];
}
- (void)goToLatest {
    if (!_frames.isLive()) [self seekFrame:_frames.tape().size()-1];
}
- (void)seekFrame:(std::size_t)index {
    if (!_frames.tape().size()) return;
    if (_frames.isLive()) [self pauseLive];
    [self pauseReplay];
    _frames.seek(index);
    [self refreshTransport];
    [self drawState];
}
- (void)seekTime:(double)target {
    if (!_frames.tape().size() || !std::isfinite(target)) return;
    // Never interpolate poses, stresses or flow fields between solves.
    [self seekFrame:_frames.tape().nearest(target)];
}
- (void)step:(NSButton *)sender {
    if (!_system || !sender.enabled) return;
    const auto index=_frames.index();
    if (sender==_previous) {
        if (index) [self seekFrame:index-1];
    } else if (!_frames.isLive()) [self seekFrame:index+1];
    else {
        [self pauseLive];
        [self pauseReplay];
        if (_airFrame) {
            if (!_playback.running) {
                _playback.start(CACurrentMediaTime());
                [self stepAir];
            }
        } else [self advance:tickInterval*_scale];
        [self refreshTransport];
        [self updateRuler];
    }
}
- (void)replayTick {
    const double clock=_origin+_scale*(CACurrentMediaTime()-_last);
    auto monitor=self.pressureBar.monitor;
    const double time=monitor ? [monitor replayTime:clock] : clock;
    const auto& tape=_frames.tape();
    const auto index=tape.indexAt(time);
    if (_frames.index()==index) return;
    const auto finished=index+1==tape.size();
    _frames.seek(index);
    if (finished) {
        [self pauseReplay];
        // History joins the running solver at the live edge. A finite
        // capture stays on its last frame until the user plays it again.
        if (_frames.isLive()) {
            _paused=NO;
            [self start];
        }
        [self refreshTransport];
    }
    [self drawState];
}
- (void)togglePlay:(id)sender {
    if (!_system || !_play.enabled) return;
    if (_frames.isLive()) {
        if ([self solving]) {
            [self pauseLive];
            [self pauseReplay];
        } else {
            _paused=NO;
            [self start];
        }
    } else if (_replay) [self pauseReplay];
    else {
        if (_frames.index()+1==_frames.tape().size()) _frames.seek(0);
        _origin=[self displayTime];
        _last=CACurrentMediaTime();
        __weak MechanismPlayer *owner=self;
        _replay=[NSTimer timerWithTimeInterval:tickInterval repeats:YES block:^(NSTimer *) { [owner replayTick]; }];
        [NSRunLoop.mainRunLoop addTimer:_replay forMode:NSRunLoopCommonModes];
    }
    [self refreshTransport];
    [self drawState];
}
- (BOOL)handleKey:(NSEvent *)event {
    return self.active && _transport->handleKey(event);
}
- (BOOL)hasValve { return _system && [self frameState].quickExhaust.has_value(); }
- (void)issue:(Command)command {
    if (_airFrame) _commands.emplace_back(std::move(command));
    else command(*_system);
}
- (void)setSupply:(BOOL)supplying {
    if (!self.hasValve) return;
    if (_frames.isBaked()) { [self drawState]; return; }
    if (!_frames.isLive()) [self goToLatest];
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
    const bool modelRateChanged=scale!=[previous[playbackKey] doubleValue];
    if (!(scale>0 && scale<=1) || (!pressureChanged && !modelRateChanged)) return NO;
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
    if (modelRateChanged) {
        [_rate selectMultiplier:scale];
        [self rateChanged:_rate];
    }
    if (pressureChanged) {
        if (_frames.isBaked()) [self enterBaked:NO];
        else if (!_frames.isLive()) [self goToLatest];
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

- (NSDictionary *)panelSample {
    if (!_system) return nil;
    const auto& state=[self frameState];
    auto sample=[NSMutableDictionary dictionaryWithObject:@([self displayTime]*msPerSecond) forKey:field::ms];
    double peakStress=0;
    for (NSUInteger i=0;i<state.joints.size();++i) {
        const auto& j=state.joints[i];
        if (i==_panelChamber) {
            sample[field::pressure]=@(j.pressure/paPerBar);
            sample[field::temperature]=@(j.temperature);
        }
        if (!sample[field::mm] && [_joints[i][kind] isEqual:slide] &&
            (!state.quickExhaust || i==_cylinderIndex)) {
            sample[field::mm]=@(j.position*mmPerMetre);
            sample[field::velocity]=@(j.speed);
            if (_hasSpring[i]) sample[field::spring]=@(j.springForce);
        }
        peakStress=std::max(peakStress,j.peakStress);
    }
    for (const auto& coil:state.coils) peakStress=std::max(peakStress,coil.peakStress);
    if (self.hasStress) sample[field::stress]=@(peakStress);
    return sample;
}
- (void)drawState {
    const auto& state=[self frameState];
    const double time=[self displayTime];
    [self updateRuler];
    [self updateVelocitySpectrum];
    if (!state.air) _title.stringValue=_frames.isLive() && !_paused ? _defaultTitle : motionTitle;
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
                auto report=[NSString stringWithFormat:_compactStress ? compactBend : bendFormat,link[nameKey],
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
            auto report=[NSString stringWithFormat:_compactStress ? compactWire : wireFormat,[wire[coilMethod] capitalizedString],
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
    [self.pressureBar.monitor display:state time:time tape:_frames.tape() live:_frames.isLive()
                              playing:_replay!=nil || [self solving] scale:_scale];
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
        const double average=_playback.elapsed>0 ? _simulated/_playback.elapsed : 0;
        auto help=!_frames.isLive() ? [NSString stringWithFormat:capturedGrid,device,air->transportSteps] :
            [NSString stringWithFormat:airTiming,device,air->transportSteps,air->submissions,
            air->chamberSteps,air->rigidSteps,air->contactSteps,
            _playback.elapsed,average,_playback.lastAdvance*msPerSecond,_playback.lastWork*msPerSecond];
        auto mesh=[NSString stringWithFormat:airResolution,air->adaptive ? adaptiveAir : uniformAir,
            air->leafCells,air->coarseCells,air->remeshes,air->cellUpdates,air->uniformUpdates];
        help=[@[help,mesh] componentsJoinedByString:lineBreak];
        [details insertObject:help atIndex:0];
        _title.toolTip=help;
    } else if (!self.pressureBar.gasAvailable && !details.count) [summary insertObject:freeMotion atIndex:0];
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
    if (_presentMetrics) _presentMetrics([self panelSample]);
}
- (void)stop {
    [_timer invalidate];
    _timer=nil;
    _pendingTime=0;
    _playback.running=false;
    _held=NO;
    _quiet=0;
}
- (void)start {
    _quiet=0;
    if (_paused || !_frames.isLive() || _timer || _playback.running) return;
    _last=CACurrentMediaTime();
    if (_airFrame) {
        _playback.start(_last);
        [self refreshTransport];
        [self stepAir];
        return;
    }
    __weak MechanismPlayer *owner=self;
    _measureAt=_last;
    _measureFrom=_simulated;
    _measured=0;
    _timer=[NSTimer timerWithTimeInterval:tickInterval repeats:YES block:^(NSTimer *) { [owner tick]; }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    [self refreshTransport];
}
- (void)clearClock {
    // Invalidate callbacks already queued by a reset or a replaced design.
    ++_generation;
    _playback={};
    _switching=NO;
    _commands.clear();
    _trace.clear();
    [self.pressureBar.monitor reset];
    _velocityTape=nullptr;
    _simulated=0;
    [self pauseReplay];
    _paused=_airReset=NO;
}
- (void)load:(NSDictionary *)model {
    [self stop];
    [_view cancelGrab];
    [self clearClock];
    _frames.reset(Reset::Replace);
    _airFrame.reset();
    _title.stringValue=_defaultTitle;
    _title.toolTip=nil;
    _supply=0;
    _system.reset();
    _coils=nil;
    _hasFlexures=NO;
    _velocitySpectrum.hidden=YES;
    _velocityButton.contentTintColor=NSColor.labelColor;
    [self.pressureBar clear];
    _heatEnd=0;
    _play.superview.hidden=_label.superview.hidden=!model;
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
        _bodyNames=model[bodyNames];
        _children=model[children];
        auto config=cad::mechanism::readConfig(values);
        if (config.joints.size()!=_joints.count || _children.count!=assembly.assembly.poses.size()
            || config.coils.size()!=_coils.count)
            throw std::invalid_argument(invalid);
        _scale=model[playbackKey]?[model[playbackKey] doubleValue]:1;
        if (!(_scale>0 && _scale<=1)) throw std::invalid_argument(invalid);
        [_rate selectMultiplier:_scale];
        __weak MechanismPlayer *owner=self;
        self.pressureBar.redisplay=^{ if (owner.active) [owner drawState]; };
        self.pressureBar.monitor.redisplay=self.pressureBar.redisplay;
        self.pressureBar.monitor.seek=^(double seconds){ [owner seekTime:seconds]; };
        if (const auto& q=config.quickExhaust) {
            _supply=q->supply;
            _pilotIndex=q->pilot;
            _cylinderIndex=q->cylinder;
            self.pressureBar.selectSupply=^(BOOL supplying){ [owner setSupply:supplying]; };
        }
        [self.pressureBar load:config joints:_joints passages:model[valveKey][passagesKey]];
        _hasSpring.clear();
        _panelChamber=config.quickExhaust ? _cylinderIndex : NSNotFound;
        for (NSUInteger i=0;i<config.joints.size();++i) {
            const auto& link=config.joints[i];
            if (link.chamber && _panelChamber==NSNotFound) _panelChamber=i;
            _hasSpring.push_back(link.stiffness>0);
            if (link.chamber && link.chamber->heatJ>0)
                _heatEnd=std::max(_heatEnd,link.chamber->heatDuration);
        }
        _system=std::make_shared<System>(std::move(assembly.assembly),std::move(config));
        if (_system->state().air) _airFrame=std::make_shared<State>(_system->state());
        [self appendFrame];
        [self start];
        [self drawState];
    } catch (const std::exception &e) {
        [self.pressureBar clear];
        _label.stringValue=[NSString stringWithUTF8String:e.what()];
    }
}
- (void)resetRun:(id)sender {
    if (!_system || _airReset) return;
    if (_frames.isBaked()) { [self seekFrame:0]; return; }
    [self stop];
    [_view cancelGrab];
    [self clearClock];
    _frames.reset(Reset::Restart);
    _paused=YES;
    _airReset=bool(_airFrame);
    // A reset can supersede a queued regulator edit. Keep its chosen
    // pressure even when the old command never reached the worker.
    [self issue:[pascals=_supply](System& world){
        if (pascals>0) world.setSupplyPressure(pascals);
        world.reset();
    }];
    [self refreshTransport];
    if (_airFrame) {
        [self updateRuler];
        [self stepAir];
    } else {
        [self appendFrame];
        [self drawState];
    }
}
- (void)begin:(NSUInteger)body point:(simd_float3)target {
    if (!_system) return;
    if (!_frames.isLive() || _paused) { [_view cancelGrab]; return; }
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
    [self appendFrame];
    if (!_airFrame && _timer && _last-_measureAt>=measureWindow) {
        _measured=(_simulated-_measureFrom)/(_last-_measureAt);
        _measureAt=_last;
        _measureFrom=_simulated;
    }
    if (_frames.isLive()) {
        // Manual steps update the pressure trace and prime the next audio
        // interval without starting the output device while paused.
        // Worker latency controls when samples become available. It must
        // never modulate the listener's sample rate or the housing pitch.
        const double wall=_paused ? 0 : dt/_scale;
        [self.pressureBar.monitor advance:[self liveState] trace:_trace time:_simulated interval:dt wall:wall];
    }
    _trace.clear();
    if (_paused || !_frames.isLive()) {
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
    if (_quiet>=quietDuration) {
        [self stop];
        [self refreshTransport];
    }
    // Submit before presentation so the next batch overlaps Metal drawing.
    else if (s.air) [self stepAir];
    [self drawState];
}
- (void)stepAir {
    // Exactly one batch outstanding. The completion itself drives the
    // worker, independently of the viewport and the rigid-only timer.
    // A reset runs on the same serial queue as a step but publishes only
    // the exact initial state, even if the old run had an in-flight batch.
    const bool reset=_airReset;
    const auto batch=reset ? viewer::air::Playback::Batch{} : _playback.request(CACurrentMediaTime(),_scale,_switching);
    _switching=NO;
    auto world=_system;
    auto commands=std::exchange(_commands,{});
    const auto generation=_generation;
    __weak MechanismPlayer *owner=self;
    dispatch_async(_worker,^{
        std::shared_ptr<const State> frame;
        auto trace=std::make_shared<std::vector<cad::mechanism::GasSample>>();
        NSString *failure=nil;
        const double started=CACurrentMediaTime();
        try {
            for (const auto& command:commands) command(*world);
            frame=std::make_shared<State>(reset ? world->state() : world->step(batch.advance,*trace));
        } catch (const std::exception& e) {
            world->release();
            failure=[NSString stringWithUTF8String:e.what()];
        }
        const double finished=CACurrentMediaTime();
        auto publish=^{
            MechanismPlayer *live=owner;
            if (!live || generation!=live->_generation) return;
            live->_airReset=NO;
            if (failure) {
                [live stop];
                live->_commands.clear();
                [live->_view cancelGrab];
                [live refreshTransport];
                live->_label.stringValue=failure;
            } else if (reset) {
                live->_airFrame=frame;
                [live appendFrame];
                [live refreshTransport];
                [live drawState];
            } else {
                live->_airFrame=frame;
                live->_trace=std::move(*trace);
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
    const double elapsed=std::exchange(_pendingTime,0.)+_scale*std::min(now-_last,maxCatchUp);
    if (elapsed<=0) return;
    _last=now;
    [self advance:elapsed];
}
- (void)advance:(double)elapsed {
    try {
        if (!self.pressureBar.gasAvailable) _system->step(elapsed);
        else _system->step(elapsed,_trace);
        [self presentStep:elapsed];
    } catch (const std::exception &e) {
        [self stop];
        _system->release();
        [_view cancelGrab];
        _label.stringValue=[NSString stringWithUTF8String:e.what()];
    }
}
@end
