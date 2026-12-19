#import "StudyPlayer.h"
#import "PlaybackRuler.h"
#import "RunDetails.h"
#import "RatePicker.h"
#import "SpectrumView.h"
#import "Schema.h"
#import "Viewport.h"
#import "AudioOutput.h"
#include "LiveMonitor.hpp"
#include "LivePacing.hpp"
#include "PlaybackControls.h"
#include "PlaybackOptions.h"
#import "StudyAudio.h"
#import "StudyChambers.h"
#include "TransientAudio.hpp"
#include <algorithm>
#include <cmath>
#include <memory>

using namespace viewer::transport;
namespace {
constexpr CGFloat editsLeft=infoOffset+trackGap, editTextWidth=64;
NSString *const changeBackIcon=@"chevron.left", *const changeAheadIcon=@"chevron.right";
NSString *const previousChange=@"Previous input change", *const nextChange=@"Next input change";
NSString *const singleEdit=@"1 edit", *const editCount=@"%lu edits", *const noEdits=@"No edits";
NSString *const showDetails=@"Show state and input timelines";
NSString *const hideDetails=@"Hide state and input timelines";
constexpr NSUInteger maxHistory=600, maxGeometryBytes=48*1024*1024;
NSString *const benchmarkClock=@"t = %.3f", *const benchmarkRate=@"%.3g t units/s";
enum class Phase { Paused, Playing, Inspecting, Replaying, Restoring, Finished, Restarting };
constexpr CGFloat branchWidth=86, compactBranchWidth=60;
NSString *const branchTitle=@"Run here", *const branchTip=@"Resume the solver at this frame and replace the later frames.";
NSString *const branchHint=@"Edit a live input to change what happens next. Run here replaces later frames. Play reviews them.";
NSString *const restoringLabel=@"Restoring…", *const checkpointLabel=@"History", *const replayLabel=@"Replaying";
NSString *const reviewTip=@"Review saved motion and sound. Return to the latest frame to export.";
using Listener=viewer::audio::StudyListener;
using viewer::audio::gasComponents;
constexpr double physicalRate=1, velocityRefresh=0.10;
constexpr NSTimeInterval drainSeconds=double(viewer::audio::capacityMs+viewer::audio::prefillMs)/msPerSecond;
constexpr CGFloat transientMicWidth=50;
constexpr NSTimeInterval settleCameraSeconds=0.12;
NSString *const waveTitle=@"3D mic", *const waveLabel=@"3D camera mic · housing · 1×";
NSString *const shortWaveTitle=@"3D", *const probeLabel=@"3D camera mic · probe pressure · 1×";
NSString *const probeTip=@"3D camera mic · linear sound from the recorded air probe. Replay samples at the current camera position.";
NSString *const probeSignal=@"3D mic · air probe · %.2f ms delay";
NSString *const outletLabel=@"3D camera · both tailpipes · 1×";
NSString *const outletPressure=@"Tailpipe pressure · direct";
NSString *const outletTip=@"3D camera mic · separate waves from both outlets. Open the mic menu to change Live smoothing or replay the original sound.";
NSString *const smoothTitle=@"Smooth Live audio · preserve pitch";
NSString *const smoothTip=@"Stretches recent 1× audio to cover slower solver updates. The spectrum and replay use the original samples. Toggle smoothing in the microphone menu.";
NSString *const smoothRate=@"Actual %.3g× · Smooth";
NSString *const measuredRate=@"Actual %.3g×";
NSString *const rateTip=@"Target %.3g×. Actual %.3g× over the last second of live solving.";
NSString *const outletSignal=@"3D camera · %.2f / %.2f ms · 1×";
NSString *const micOutOfRange=@"Zoom in for audio";
using MicPosition=viewer::audio::CameraWave::Position;
NSString *const mixTitle=@"Mix", *const mixLabel=@"Camera mix · estimate";
NSString *const waveTip=@"3D camera mic · linear sound from housing vibration. Move the camera and replay to listen there.";
NSString *const gridTip=@"%@\n%zu cells · %.1f mm spacing · %.2f ms travel time. Audio only, uncalibrated.";
NSString *const waveSignal=@"3D mic · housing · %.2f ms delay", *const collectingWave=@"Collecting · housing audio";
NSString *const missingWave=@"3D mic unavailable at this position · zoom closer";
constexpr size_t recentSeconds=5;
NSString *const roomLabel=@"Room mic · 1×", *const roomTitle=@"Room";
NSString *const roomTip=@"Virtual listening room · direct sound and wall reflections. Click to switch microphones or replay the sound.";
NSString *const replaySignal=@"Replay sound at 1×";
NSString *const capturing=@"Buffering…", *const collectingSignal=@"Collecting · dry 1×";
NSString *const burstClockTip=@"1× audio · collect the sound, then play it once. Click to follow motion speed.";
NSString *const physicalSource=@"%@ · 1× audio";
NSString *const physicalWaiting=@"Waiting for a full 1× audio sample";
NSString *const staticSpectrum=@"Static load has no time signal. A frequency spectrum needs motion or audio.";
NSString *const modesTip=@"Show estimated natural frequencies";
NSString *const missingSpectrum=@"This model provides no sampled velocity or audio.";
constexpr float mmPerMetre=1000;
NSString *const micIcon=@"mic", *const installedIcon=@"mic.fill";
NSString *const cameraLabel=@"Camera", *const chamberLabel=@"Chamber mic", *const monitorLabel=@"Original monitor";
NSString *const cameraTip=@"Camera · external sound and housing vibration with distance gain. Spectrum shows the mix before gain.";
NSString *const housingMix=@"%@ + housing";
NSString *const chamberTip=@"Chamber mic · changing gas pressure at the centre of the uniform chamber";
NSString *const firstChamber=@"Cylinder 1 mic", *const bankCameraTip=@"Camera · exhaust mix with distance gain from the centre of the cylinder heads";
NSString *const monitorTip=@"Original monitor · exterior signal without distance gain";
NSString *const listenerMenu=@"Choose listening position";
constexpr NSTimeInterval refresh=1.0/60.0, maxLiveInterval=1.0/30.0;
constexpr NSTimeInterval deviceStartTimeout=1;
constexpr double timeEpsilonMs=1e-10;
constexpr NSTimeInterval maxBacklog=double(viewer::audio::prefillMs)/msPerSecond;
constexpr NSTimeInterval sweepSeconds=4;
constexpr double loadStepN=1;
using field::RunMode;
NSString *const peakPressure=@"First sample at peak cylinder pressure", *const peakStress=@"First sample at peak stress";
NSString *const jumpSpark=@"Jump to next spark", *const noSpark=@"No spark in this recording";
NSString *const showVectors=@"Show velocity vectors", *const hideVectors=@"Hide velocity vectors";
NSString *const showGas=@"Show chamber pressure", *const hideGas=@"Hide chamber pressure";
NSString *const thermometer=@"thermometer.medium", *const showHeat=@"Show chamber gas temperature in kelvin";
NSString *const hideHeat=@"Hide chamber gas temperature";
NSString *const pressureIcon=@"gauge";
NSString *const stalledKey=@"stalled", *const stalled=@"Stalled";
NSString *const crankStopped=@"Crank stopped", *const crankTip=@"The crank is stationary. Drag it or press R to restart with the current settings.";
NSString *const fixedModeTip=@"This model provides only one run mode.";
NSString *const restartTip=@"Play from the beginning   Space", *const resettingLabel=@"Resetting…";
NSString *const loadDisplay=@"%.4g N", *const loadLabel=@"Static load";
NSString *const loadPlaying=@"Sweeping load", *const loadBaked=@"Baked load sweep";
NSString *const sweepTip=@"At 1× the full load sweep takes about %g seconds. Each point is a static equilibrium.";
NSString *const solveLoad=@"Drag to solve the applied load in newtons";
NSString *const recordedLoad=@"Drag to the nearest baked load";
NSString *const audioUnavailable=@"Audio output unavailable. Playback continues muted.";
NSString *const peak=@"First recorded sample at peak reaction", *const peakIcon=@"chart.xyaxis.line";
NSString *const sparkIcon=@"bolt.fill", *const vectorIcon=@"arrow.up.right";
NSString *const empty=@"";
NSUInteger geometryBytes(NSDictionary *sample) {
    NSDictionary *mesh=sample[field::replacement];
    return [mesh[field::triangles] length]+[mesh[field::edges] length]+[mesh[field::stressRatios] length]
           + [sample[field::volumeData] length];
}
NSDictionary *tagged(NSDictionary *sample,NSDictionary *ticket) {
    if (!ticket) return sample;
    NSMutableDictionary *frame=[sample mutableCopy];
    frame[field::checkpoint]=ticket;
    return frame;
}

}

@implementation StudyPlayer {
    NSArray<NSDictionary *> *_samples;
    NSMutableArray<NSDictionary *> *_recent;
    NSUInteger _geometryBytes;
    PlaybackRuler *_ruler;
    RunDetails *_details;
    NSButton *_info, *_earlierEdit, *_laterEdit;
    NSTextField *_editCount;
    NSButton *_latest, *_branch, *_reset;
    Phase _phase;
    BOOL _playAfterRestore;
    NSSegmentedControl *_selector;
    NSUInteger _loadIndex;
    double _minLoadN, _maxLoadN, _sweepN, _requestedN;
    BOOL _waitingForLoad;
    NSTextField *_clock, *_actual;
    NSButton *_play, *_previous, *_next, *_peak, *_spark, *_vectorButton, *_pressureButton, *_thermalButton, *_speaker;
    viewer::audio::StudyAudio _synced, _physical;
    viewer::audio::TransientAudio _transient;
    std::optional<MicPosition> _probeSource;
    std::optional<viewer::audio::OutletAudio> _outlets;
    viewer::audio::LiveMonitor _monitor;
    BOOL _rawLive;
    double _captureStartMs;
    BOOL _oneShot, _regularClock;
    Listener _regularListener;
    BOOL _alternateAudio, _physicalSelected, _awaitDevice;
    NSDictionary *_modes;
    NSTimeInterval _velocityUpdated;
    NSButton *_mic, *_audioSpeed;
    Listener _listener;
    NSString *_sourceLabel;
    BOOL _streaming, _analysingHistory;
    std::shared_ptr<viewer::audio::Clip> _clip;
    double _playheadMs, _durationMs, _outputIntervalMs;
    LiveBatch _batch;
    LiveRate _liveRate;
    NSButton *_spectrumButton;
    SpectrumView *_spectrum;
    AVAudioEngine *_output;
    std::shared_ptr<viewer::audio::Queue> _audioQueue;
    std::unique_ptr<Controls> _transport;
    NSArray<NSString *> *_features;
    BOOL _soundEnabled, _hasAudio, _hasMic, _hasClock;
    RatePicker *_rate;
    NSTimer *_timer, *_listenerTimer, *_cameraTimer;
    NSTimeInterval _started, _startMs, _lastTick, _audioEnd;
    BOOL _done;
    NSInteger _peakIndex;
    NSMutableIndexSet *_sparks;
    NSNumber *_defaultScale;
}

- (instancetype)initInCanvas:(NSView *)canvas {
    CGFloat x=std::round((canvas.bounds.size.width-width)/2);
    if ((self=[super initWithFrame:NSMakeRect(x,inset,width,height)])) {
        self.autoresizingMask=NSViewMinXMargin|NSViewMaxXMargin|NSViewMaxYMargin;
        self.wantsLayer=YES;
        self.layer.backgroundColor=[NSColor colorWithSRGBRed:0.145 green:0.169 blue:0.208 alpha:1].CGColor;
        self.layer.cornerRadius=corner;
        self.hidden=YES;
        [canvas addSubview:self];
        auto control=[&](NSString *icon, NSString *title, SEL action) {
            return viewer::transport::button(self,self,icon,title,action);
        };
        _transport=std::make_unique<Controls>(self,self,@selector(chooseMode:),@selector(step:),@selector(toggle:),
                            @selector(goToLatest),@selector(rateChanged:),@selector(resetRun:));
        auto& controls=*_transport;
        _reset=controls.reset;
        _previous=controls.back;
        _play=controls.toggle;
        _next=controls.forward;
        _latest=controls.latest;
        _clock=controls.position;
        _selector=controls.mode;
        _selector.hidden=YES;
        _actual=controls.status;
        _rate=controls.rate;
        _ruler=controls.ruler;
        _peak=control(peakIcon,peak,@selector(jump:));
        _peak.contentTintColor=NSColor.systemOrangeColor;
        _spark=control(sparkIcon,jumpSpark,@selector(jump:));
        _vectorButton=control(vectorIcon,hideVectors,@selector(toggleOverlay:));
        _pressureButton=control(pressureIcon,hideGas,@selector(toggleOverlay:));
        _thermalButton=control(thermometer,showHeat,@selector(toggleOverlay:));
        [_thermalButton setButtonType:NSButtonTypePushOnPushOff];
        for (NSButton *b in @[_vectorButton,_pressureButton]) {
            [b setButtonType:NSButtonTypePushOnPushOff];
            b.state=NSControlStateValueOn;
        }
        _soundEnabled=YES;
        _speaker=control(audioIcon,muteSound,@selector(toggleSound:));
        _mic=control(micIcon,listenerMenu,@selector(showListeners:));
        _audioSpeed=audioSpeedButton(self,self,@selector(toggleAudioRate:));
        _spectrumButton=control(spectrumIcon,spectrumTip,@selector(toggleSpectrum:));
        _branch=control(playIcon,branchTip,@selector(branch:));
        _branch.title=branchTitle;
        _branch.imagePosition=NSImageLeft;
        _branch.contentTintColor=NSColor.systemTealColor;
        _branch.hidden=YES;
        _spectrum=[[SpectrumView alloc] initInCanvas:canvas];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(cameraMoved:) name:ForgeListenerMoved object:nil];
        __weak StudyPlayer *owner=self;
        _spectrum.seek=^(double ms){ [owner seekRecording:ms]; };
        _ruler.seek=^(double position){ [owner scrub:position]; };
        _info=controls.detailsButton(showDetails,@selector(toggleDetails:));
        _earlierEdit=control(changeBackIcon,previousChange,@selector(jumpEdit:));
        _laterEdit=control(changeAheadIcon,nextChange,@selector(jumpEdit:));
        [_earlierEdit setFrameOrigin:NSMakePoint(editsLeft,NSMinY(_info.frame))];
        [_laterEdit setFrameOrigin:NSMakePoint(NSMaxX(_earlierEdit.frame)+editTextWidth,NSMinY(_info.frame))];
        _editCount=[NSTextField labelWithString:empty];
        _editCount.alignment=NSTextAlignmentCenter;
        _editCount.font=[NSFont systemFontOfSize:fontSize weight:NSFontWeightMedium];
        _editCount.textColor=NSColor.secondaryLabelColor;
        _editCount.frame=NSMakeRect(NSMaxX(_earlierEdit.frame),NSMidY(_info.frame)-clockHeight/2,editTextWidth,clockHeight);
        [self addSubview:_editCount];
        _details=[[RunDetails alloc] initWithFrame:NSMakeRect(0,height+rulerHeight,width,0)];
        _details.seek=_ruler.seek;
        _details.resized=^{ [owner layoutDetails]; };
        [self addSubview:_details];
    }
    return self;
}
- (NSDictionary *)sample { return _sampleIndex>=0 && _sampleIndex<(NSInteger)_samples.count ? _samples[_sampleIndex] : nil; }
- (BOOL)restoring { return _phase==Phase::Restoring; }
- (BOOL)reviewing { return _phase==Phase::Inspecting || _phase==Phase::Replaying || self.restoring; }
- (NSNumber *)selectedCheckpoint {
    return self.reviewing ? self.sample[field::checkpoint][field::checkpointID] : nil;
}
- (BOOL)vectors { return !_vectorButton.hidden && _vectorButton.state==NSControlStateValueOn; }
- (BOOL)gas { return !_pressureButton.hidden && _pressureButton.state==NSControlStateValueOn; }
- (BOOL)thermal { return !_thermalButton.hidden && _thermalButton.state==NSControlStateValueOn; }

- (void)updateOverlayButtons {
    _vectorButton.toolTip=_vectorButton.accessibilityLabel=self.vectors ? hideVectors : showVectors;
    _vectorButton.contentTintColor=self.vectors ? NSColor.systemTealColor : NSColor.secondaryLabelColor;
    _pressureButton.toolTip=_pressureButton.accessibilityLabel=self.gas ? hideGas : showGas;
    _pressureButton.contentTintColor=self.gas ? NSColor.systemTealColor : NSColor.secondaryLabelColor;
    _thermalButton.toolTip=_thermalButton.accessibilityLabel=self.thermal ? hideHeat : showHeat;
    _thermalButton.contentTintColor=self.thermal ? NSColor.systemOrangeColor : NSColor.secondaryLabelColor;
}
- (void)toggleOverlay:(id)sender {
    if (sender==_thermalButton) _pressureButton.state=NSControlStateValueOff;
    if (sender==_pressureButton) _thermalButton.state=NSControlStateValueOff;
    [self updateOverlayButtons];
    if (_seek && self.sample) _seek(self.sample);
}

// No Objective-C calls, allocation or locks on the real-time render thread.
- (void)stopAudio {
    [_listenerTimer invalidate];
    _listenerTimer=nil;
    [_output stop];
    _output=nil;
    _audioQueue.reset();
    _monitor.reset();
    _awaitDevice=NO;
    _audioEnd=0;
    _clip.reset();
}
- (void)followListener:(NSTimer *)sender {
    // The cursor can outlive motion playback, especially on a very short bake.
    // Anchor it to device presentation time just like the main transport.
    if (!_clip || !_output.running) { [sender invalidate]; return; }
    const auto start=_clip->hostStart(),now=mach_absolute_time();
    if (!start || now<start) return;
    const double elapsed=[AVAudioTime secondsForHostTime:now-start];
    if (!_spectrum.hidden) [_spectrum seekToMs:_clip->timeMs(std::min(_audioEnd,elapsed)*msPerSecond)];
    if (elapsed>=_audioEnd) [sender invalidate];
}
- (float)listenerGain {
    NSArray *gas=self.sample[field::gas];
    Viewport *view=_viewport;
    if (!viewer::audio::externalMic(_listener) || !view || gas.count!=gasComponents) return 1;
    const auto distance=simd_distance(view.listenerPositionMM,viewer::study::listenerOrigin(self.sample,false)*mmPerMetre);
    return float(viewer::audio::cameraGain(distance/mmPerMetre));
}
- (BOOL)connectAudioOutput {
    auto queue=_clip ? nullptr : std::make_shared<viewer::audio::Queue>();
    _output=viewer::audio::connectOutput(_clip,queue,[self listenerGain]);
    if (!_output) return NO;
    _audioQueue=queue;
    if (_clip && (self.transientAudio || _listener==Listener::Spatial)) {
        _listenerTimer=[NSTimer timerWithTimeInterval:refresh target:self selector:@selector(followListener:) userInfo:nil repeats:YES];
        [NSRunLoop.mainRunLoop addTimer:_listenerTimer forMode:NSRunLoopCommonModes];
    }
    return YES;
}
- (void)updateMarker {
    if (_mic.hidden) return;
    NSArray *gas=self.sample[field::gas];
    if (_listener!=Listener::Chamber || gas.count!=gasComponents) {
        [_viewport hideMicrophone];
        return;
    }
    [_viewport showMicrophoneAtMM:viewer::study::listenerOrigin(self.sample,true)*mmPerMetre];
}
- (BOOL)physicalAudio { return _physicalSelected && _hasClock; }
- (BOOL)smoothLive { return _live && _outlets && !_rawLive && self.physicalAudio; }
- (BOOL)transientAudio { return _oneShot && self.physicalAudio; }
- (BOOL)offersWave {
    return _viewport && _hasMic && _hasClock &&
           (_outlets || _probeSource || (_oneShot && (_alternateAudio ? _physical : _synced).separateHousing));
}
- (MicPosition)eyeM {
    const auto eye=_viewport.listenerPositionMM/mmPerMetre;
    return {eye.x,eye.y,eye.z};
}
- (MicPosition)cameraOffset {
    const auto eye=_viewport.listenerPositionMM/mmPerMetre;
    NSArray *gas=_samples.firstObject[field::gas];
    const double deck=[gas[0] doubleValue]+[gas[1] doubleValue];
    const auto source=_probeSource.value_or(MicPosition{0,0,deck});
    return {eye.x-source[0],eye.y-source[1],eye.z-source[2]};
}
- (void)describeWave {
    if (_outlets) {
        const auto *a=_outlets->path(0), *b=_outlets->path(1);
        if (!a || !b) return;
        const bool valid=a->cells() && b->cells();
        _mic.toolTip=valid ? outletTip : missingWave;
        _spectrum.sourceLabel=valid ? [NSString stringWithFormat:outletSignal,a->delayMs(),b->delayMs()] : missingWave;
        return;
    }
    const auto *wave=_transient.wave();
    if (!wave) return;
    if (!wave->cells()) {
        _mic.toolTip=missingWave;
        _spectrum.sourceLabel=missingWave;
        return;
    }
    _spectrum.sourceLabel=[NSString stringWithFormat:_probeSource ? probeSignal : waveSignal,wave->delayMs()];
    _mic.toolTip=[NSString stringWithFormat:gridTip,_probeSource ? probeTip : waveTip,
                  wave->cells(),wave->spacingMetres()*mmPerMetre,wave->delayMs()];
}
- (void)cameraMoved:(NSNotification *)event {
    if (event.object!=_viewport || _listener!=Listener::Spatial || self.hidden || _timer || _spectrum.hidden) return;
    // Freeze a take at its listening position. Avoid solving again for each
    // frame of an orbit, zoom gesture or automatic camera fit.
    [_cameraTimer invalidate];
    __weak StudyPlayer *owner=self;
    _cameraTimer=[NSTimer scheduledTimerWithTimeInterval:settleCameraSeconds repeats:NO block:^(NSTimer *) {
        StudyPlayer *player=owner;
        if (player && player->_listener==Listener::Spatial && !player->_timer && !player->_clip &&
            !player->_spectrum.hidden && !player.hidden) [player refreshSpectrum];
    }];
}
- (void)toggleAudioRate:(NSButton *)sender {
    _physicalSelected=sender.state==NSControlStateValueOn;
    if (!_physicalSelected && (_listener==Listener::Room || _listener==Listener::Spatial))
        _listener=_outlets ? Listener::Original : Listener::Camera;
    [self updateListener];
    [self refreshSpectrum];
    if (_timer && (!_live || self.reviewing)) [self rateChanged:nil];
    else [self stopAudio];
}
- (void)updateListener {
    const BOOL chamber=_listener==Listener::Chamber;
    const BOOL room=_listener==Listener::Room;
    const BOOL spatial=_listener==Listener::Spatial;
    const BOOL mix=_oneShot && _listener==Listener::Camera;
    setPhysicalAudio(_audioSpeed,_physicalSelected);
    if (self.smoothLive) _audioSpeed.accessibilityLabel=_audioSpeed.toolTip=smoothTip;
    if (self.transientAudio) _audioSpeed.accessibilityLabel=_audioSpeed.toolTip=burstClockTip;
    _spectrum.listenerTime=self.transientAudio || spatial;
    const bool multiple=[self.sample[field::chambers] count]>1;
    _spectrum.sourceLabel=chamber ? (multiple ? firstChamber : chamberLabel) : _sourceLabel;
    if (_listener==Listener::Camera && _hasMic && _synced.probe.housing.valid())
        _spectrum.sourceLabel=[NSString stringWithFormat:housingMix,_sourceLabel ?: cameraLabel];
    if (self.physicalAudio)
        _spectrum.sourceLabel=[NSString stringWithFormat:physicalSource,_spectrum.sourceLabel ?: cameraLabel];
    if (room) _spectrum.sourceLabel=roomLabel;
    if (spatial) _spectrum.sourceLabel=_probeSource ? probeLabel : waveLabel;
    NSString *tip=spatial ? (_probeSource ? probeTip : waveTip) : room ? roomTip : chamber ? chamberTip : _listener==Listener::Camera ? cameraTip : monitorTip;
    if (multiple && chamber) tip=firstChamber;
    if (multiple && _listener==Listener::Camera) tip=bankCameraTip;
    if (_outlets && spatial) {
        tip=outletTip;
        _spectrum.sourceLabel=outletLabel;
    }
    if (_outlets && _listener==Listener::Original) tip=outletPressure;
    _mic.image=symbol(chamber ? installedIcon : micIcon,tip);
    _mic.title=spatial ? (_oneShot ? waveTitle : shortWaveTitle) : room ? roomTitle : mix ? mixTitle : empty;
    _mic.imagePosition=_mic.title.length ? NSNoImage : NSImageOnly;
    [_mic setFrameSize:NSMakeSize(_oneShot ? transientMicWidth : buttonSize,buttonSize)];
    _mic.contentTintColor=chamber || room || spatial ? NSColor.systemTealColor : NSColor.labelColor;
    _mic.accessibilityLabel=_mic.toolTip=tip;
}
- (void)showListeners:(NSButton *)sender {
    auto menu=[[NSMenu alloc] initWithTitle:listenerMenu];
    NSString *inside=[self.sample[field::chambers] count]>1 ? firstChamber : chamberLabel;
    NSArray *labels=_oneShot ? @[mixLabel,inside,monitorLabel,roomLabel] : @[cameraLabel,inside,monitorLabel];
    if (_outlets && self.offersWave) labels=@[outletLabel,inside,outletPressure];
    else if (self.offersWave) labels=[labels arrayByAddingObject:_probeSource ? probeLabel : waveLabel];
    for (NSString *label in labels) {
        auto item=[menu addItemWithTitle:label action:@selector(chooseListener:) keyEquivalent:empty];
        item.tag=(label==waveLabel || label==probeLabel || label==outletLabel) ? NSInteger(Listener::Spatial) : menu.numberOfItems-1;
        item.target=self;
        item.state=item.tag==NSInteger(_listener) ? NSControlStateValueOn : NSControlStateValueOff;
    }
    if (_outlets && _live && self.physicalAudio) {
        [menu addItem:NSMenuItem.separatorItem];
        auto item=[menu addItemWithTitle:smoothTitle action:@selector(toggleLiveMonitor:) keyEquivalent:empty];
        item.target=self;
        item.toolTip=smoothTip;
        item.state=self.smoothLive ? NSControlStateValueOn : NSControlStateValueOff;
    }
    if ((self.transientAudio || (_outlets && self.physicalAudio)) && !_timer && self.audible && [self selectedRecording]) {
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItemWithTitle:replaySignal action:@selector(replaySound:) keyEquivalent:empty].target=self;
    }
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(sender.frame),NSMaxY(sender.frame)) inView:self];
}
- (void)toggleLiveMonitor:(id)sender {
    _rawLive=!_rawLive;
    if (_timer && !self.reviewing) [self stopAudio];
    [self updateListener];
}
- (void)chooseListener:(NSMenuItem *)item {
    const auto selected=Listener(item.tag);
    if (_mic.hidden || _listener==selected || (selected==Listener::Spatial && !self.offersWave)) return;
    _listener=selected;
    if (_listener==Listener::Room || _listener==Listener::Spatial) _physicalSelected=YES;
    [self updateListener];
    [self updateMarker];
    [self refreshSpectrum];
    // Discard any queued PCM from the previous source. Switching probes
    // leaves solver time, the selected frame and the mute state intact.
    if (_timer && (!_live || self.reviewing)) [self rateChanged:nil];
    else [self stopAudio];
}
- (viewer::audio::Recording)selectedRecording {
    if (_listener==Listener::Spatial && _outlets && self.offersWave) {
        auto take=_outlets->listen([self eyeM]);
        [self describeWave];
        return take;
    }
    auto& audio=self.physicalAudio && _alternateAudio ? _physical : _synced;
    auto& channel=audio.channel(_listener);
    const auto source=channel.track();
    if (_listener==Listener::Spatial) {
        if (!source || !self.offersWave) return {};
        auto take=_transient.listen(source,channel.decay,false,[self cameraOffset],_oneShot);
        [self describeWave];
        return take;
    }
    return self.transientAudio ? _transient.listen(source,channel.decay,_listener==Listener::Room) : source;
}
// Replaying just the sound leaves the solver playhead and mute setting alone.
- (void)playTake:(viewer::audio::Recording)track from:(double)ms {
    if (!track || !self.audible || ms>=track->endMs()) return;
    [self stopAudio];
    _clip=std::make_shared<viewer::audio::Clip>(track,ms,physicalRate);
    _audioEnd=(track->endMs()-ms)/msPerSecond;
    if (![self connectAudioOutput]) { [self audioFailed]; return; }
    [self stopAfterDrain];
}
- (void)replaySound:(id)sender {
    if (_timer || !(self.transientAudio || (_outlets && self.physicalAudio))) return;
    if (_listener==Listener::Spatial && !_spectrum.hidden) [self refreshSpectrum];
    if (auto take=[self selectedRecording]) [self playTake:take from:take->intervals.front().start];
}
- (BOOL)audible { return _soundEnabled && !_speaker.hidden; }
- (void)updateSpeaker {
    const BOOL enabled=_soundEnabled;
    NSString *title=enabled ? muteSound : enableSound;
    _speaker.image=symbol(enabled ? audioIcon : mutedIcon,title);
    _speaker.toolTip=_speaker.accessibilityLabel=title;
    _speaker.contentTintColor=enabled ? NSColor.systemTealColor : NSColor.labelColor;
}
- (void)arrangePanels {
    if (!_spectrum || !self.superview) return;
    const BOOL expanded=!_details.hidden;
    const CGFloat x=[_spectrum transportXForWidth:width expanded:expanded];
    [self setFrameOrigin:NSMakePoint(x,inset)];
    [_spectrum positionAboveTransport:self.frame expanded:expanded];
    if (_panelsChanged) _panelsChanged();
}
- (void)resizeWithOldSuperviewSize:(NSSize)oldSize {
    [super resizeWithOldSuperviewSize:oldSize];
    [self arrangePanels];
}
- (BOOL)inspectRecording {
    return _streaming && (self.reviewing || (!_timer && !_synced.source.live.empty()) ||
                          (self.transientAudio && _transient.capture.delivered));
}
- (void)refreshVelocity {
    _velocityUpdated=NSProcessInfo.processInfo.systemUptime;
    if (_modes) { [_spectrum showModes:_modes[field::frequencies] label:_modes[field::label]]; return; }
    if (_ruler.loadAxis) { [_spectrum showUnavailable:staticSpectrum]; return; }
    std::vector<double> times,values;
    for (NSDictionary *sample in _samples) {
        if (!sample[field::velocity]) continue;
        times.push_back([sample[field::ms] doubleValue]);
        values.push_back([sample[field::velocity] doubleValue]);
    }
    if (times.empty()) [_spectrum showUnavailable:missingSpectrum];
    else {
        [_spectrum showVelocity:times values:values];
        [_spectrum seekToMs:_playheadMs];
    }
}
- (void)refreshSpectrum {
    _spectrumButton.contentTintColor=_spectrum.hidden ? NSColor.labelColor : NSColor.systemTealColor;
    _analysingHistory=[self inspectRecording];
    if (_spectrum.hidden) { [_spectrum resetLive:_live]; return; }
    if (!_hasAudio) { [self refreshVelocity]; return; }
    [self updateListener];
    if (_synced.source.baked || _analysingHistory) {
        auto track=[self selectedRecording];
        if (self.physicalAudio && !track) {
            const bool hasPath=_outlets ? _outlets->path(0)!=nullptr : _transient.wave()!=nullptr;
            [_spectrum showUnavailable:_listener==Listener::Spatial && hasPath ? missingWave : physicalWaiting];
            return;
        }
        [_spectrum showRecording:track history:_live];
        [_spectrum seekToMs:_playheadMs];
    } else {
        [_spectrum resetLive:YES];
        if (self.transientAudio && _listener==Listener::Room) _spectrum.sourceLabel=collectingSignal;
        if (self.transientAudio && _listener==Listener::Spatial) _spectrum.sourceLabel=collectingWave;
        auto& audio=self.physicalAudio && _alternateAudio ? _physical : _synced;
        const bool spatialStream=_listener==Listener::Spatial && !_oneShot;
        auto track=audio.channel(_listener).track();
        const auto n=track ? track->pcm.size() : 0;
        if (spatialStream) track=[self selectedRecording];
        if (track) {
            const auto samples=std::span(track->pcm).first(std::min(n,track->pcm.size()));
            [_spectrum appendPCM:samples.last(std::min(samples.size(),recentSeconds*viewer::audio::sampleRate))];
        }
    }
}
- (void)toggleSpectrum:(id)sender {
    _spectrum.hidden=!_spectrum.hidden;
    [self arrangePanels];
    [self refreshSpectrum];
}
- (void)refreshChanges {
    if (_details.hidden || _sampleIndex==NSNotFound) return;
    NSIndexSet *events=_details.changes;
    _editCount.stringValue=!events.count ? noEdits : events.count==1 ? singleEdit :
        [NSString stringWithFormat:editCount,(unsigned long)events.count];
    _earlierEdit.enabled=[events indexLessThanIndex:_sampleIndex]!=NSNotFound;
    _laterEdit.enabled=[events indexGreaterThanIndex:_sampleIndex]!=NSNotFound;
}
- (void)jumpEdit:(id)sender {
    if (self.restoring || _phase==Phase::Restarting || _details.hidden) return;
    NSIndexSet *events=_details.changes;
    auto index=sender==_earlierEdit ? [events indexLessThanIndex:_sampleIndex] : [events indexGreaterThanIndex:_sampleIndex];
    if (index==NSNotFound) return;
    [self pause];
    [self moveTo:index];
}
- (void)layoutDetails {
    _editCount.hidden=_earlierEdit.hidden=_laterEdit.hidden=_details.hidden;
    [self refreshChanges];
    const CGFloat offset=_info.hidden ? buttonInset : _details.hidden ? infoOffset : RunDetails.rulerOffset;
    _transport->layoutRuler(offset,@[_vectorButton,_pressureButton,_thermalButton,_peak,_spark]);
    [_details setFrameSize:NSMakeSize(NSMaxX(_ruler.frame),NSHeight(_details.frame))];
    [self setFrameSize:NSMakeSize(width,height+rulerHeight+(_details.hidden ? 0 : NSHeight(_details.frame)))];
    _info.contentTintColor=_details.hidden ? NSColor.labelColor : NSColor.systemTealColor;
    _info.toolTip=_info.accessibilityLabel=_details.hidden ? showDetails : hideDetails;
    [self arrangePanels];
}
- (void)toggleDetails:(id)sender {
    if (_info.hidden) return;
    _details.hidden=!_details.hidden;
    [self layoutDetails];
}
- (void)captureChunk:(NSDictionary *)sample done:(BOOL)done {
    if (!_streaming) return;
    const auto synced=_synced.append(sample,false,_listener);
    // Keep both clocks current even when muted or when the other is playing.
    // The next toggle, seek or checkpoint then works from the same solver state.
    const auto original=_alternateAudio ? _physical.append(sample,true,_listener) : synced;
    const bool tapped=_outlets && viewer::audio::appendOutlets(*_outlets,sample);
    auto signal=self.physicalAudio ? original : synced;
    if (self.transientAudio && _timer && !self.reviewing) {
        if (_transient.capture.add(signal,done)) {
            if (!_spectrum.hidden) [self refreshSpectrum];
            if (self.audible) {
                if (auto take=[self selectedRecording]) {
                    const double start=std::max(_captureStartMs,take->intervals.front().start);
                    [self playTake:take from:start];
                }
            }
        } else if (!_transient.capture.delivered && !_spectrum.hidden && !signal.empty()) {
            [_spectrum appendPCM:signal];
        }
        return;
    }
    if (signal.empty()) return;
    if (self.reviewing || !_timer) {
        if (!_spectrum.hidden) [self refreshSpectrum];
        return;
    }
    std::vector<float> received;
    if (_listener==Listener::Spatial) {
        if (_outlets) {
            if (!tapped) return;
            received=_outlets->stream([self eyeM],done);
        } else {
            const auto& history=(_alternateAudio ? _physical : _synced).source.live;
            received=_transient.stream(history,[self cameraOffset],done);
        }
        [self describeWave];
        if (received.empty()) return;
        signal=received;
    }
    if (!_spectrum.hidden) [_spectrum appendPCM:signal];
    if (!self.audible || (_rate.dragging && !self.physicalAudio)) return;
    if (!_output.running && ![self connectAudioOutput]) {
        [self audioFailed];
        return;
    }
    if (self.smoothLive) {
        if (!_monitor.push(*_audioQueue,signal,done)) [self stopAudio];
    } else if (self.physicalAudio) {
        // Use the solved audio interval, including adaptively sized batches.
        const double elapsed=[sample[field::audioEnd] doubleValue]-[sample[field::audioStart] doubleValue];
        const double scale=synced.empty() ? [_rate.selectedItem.representedObject doubleValue]
                                          : elapsed*viewer::audio::framesPerMs/synced.size();
        if (!_audioQueue->pushPhysical(signal,scale)) [self stopAudio];
    } else if (!_audioQueue->push(signal)) [self stopAudio];
}

- (void)audioFailed {
    _soundEnabled=NO;
    [self stopAudio];
    [self updateSpeaker];
    _speaker.toolTip=_speaker.accessibilityLabel=audioUnavailable;
}
- (void)toggleSound:(id)sender {
    _soundEnabled=!_soundEnabled;
    if (!_soundEnabled) [self stopAudio];
    [self updateSpeaker];
    if ((!_live || self.reviewing) && _timer) [self rateChanged:nil];
}
- (void)windowClosing:(NSNotification *)notification {
    [self pause];
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
    [super viewWillMoveToWindow:window];
    NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
    [center removeObserver:self name:NSWindowWillCloseNotification object:nil];
    if (window) [center addObserver:self selector:@selector(windowClosing:) name:NSWindowWillCloseNotification object:window];
    else [self pause];
}

// A UI-only preview may arrive while playing, reviewing a checkpoint or
// listening to a take. Rebind visibility without rebuilding any of them.
- (void)setPlaybackControls:(NSArray<NSString *> *)controls {
    if (_features==controls || [_features isEqual:controls]) return;
    _features=[controls copy];
    if (!_samples.count) return;
    const BOOL wasAudible=self.audible;
    [self configureAccessories];
    if (wasAudible!=self.audible) {
        if (_timer && (!_live || self.reviewing)) [self rateChanged:nil];
        else [self stopAudio];
    }
    if (!_hasMic || _mic.hidden) [_viewport hideMicrophone];
    else [self updateMarker];
}
- (void)configureAccessories {
    namespace feature=viewer::playback;
    auto show=[&](NSString *key){ return feature::allows(_features,key); };
    NSDictionary *first=_samples.firstObject;
    _info.hidden=!first || _ruler.loadAxis || !show(feature::details);
    if (_info.hidden) _details.hidden=YES;
    _spectrumButton.hidden=!first || !show(feature::spectrum);
    if (_spectrumButton.hidden) _spectrum.hidden=YES;
    _speaker.hidden=!_hasAudio || !show(feature::audio);
    _mic.hidden=_speaker.hidden || !_hasMic;
    _audioSpeed.hidden=_speaker.hidden || !_hasClock;
    _peak.hidden=_live || !show(feature::peak);
    _spark.hidden=_live || !first[field::spark] || !show(feature::spark);
    _vectorButton.hidden=!first[field::vectors] || !show(feature::vectors);
    _pressureButton.hidden=!first[field::gas] || !show(feature::pressure);
    _thermalButton.hidden=!first[field::gas] || !first[field::temperature] || !show(feature::thermal);
    if (_thermalButton.hidden && _thermalButton.state==NSControlStateValueOn) {
        _pressureButton.state=NSControlStateValueOn;
        _thermalButton.state=NSControlStateValueOff;
    } else if (_pressureButton.hidden && !_thermalButton.hidden && _pressureButton.state==NSControlStateValueOn) {
        _pressureButton.state=NSControlStateValueOff;
        _thermalButton.state=NSControlStateValueOn;
    }
    [self updateOverlayButtons];
    [self updateSpeaker];
    [self updateListener];
    _branch.imagePosition=_mic.hidden ? NSImageLeft : NSNoImage;
    [_branch setFrameSize:NSMakeSize(_mic.hidden ? branchWidth : compactBranchWidth,buttonSize)];
    _transport->layout(@[_speaker,_audioSpeed,_mic,_spectrumButton],_branch);
    [self layoutDetails];
    [self refreshSpectrum];
}
- (void)load:(NSArray<NSDictionary *> *)samples {
    [self loadMotion:samples ? @{field::samples:samples} : nil];
}
- (void)loadMotion:(NSDictionary *)motion {
    [self loadMotion:motion controls:nil];
}
- (NSSegmentedControl *)runMode { return _selector; }
- (void)chooseMode:(NSSegmentedControl *)sender {
    if (!_edit || !sender.enabled || sender.selectedSegment<0) return;
    if (!self.hidden && sender.selectedSegment==NSInteger(_live ? RunMode::Live : RunMode::Baked)) return;
    [self pause];
    _edit(sender.tag,sender.selectedSegment);
}
- (void)loadMotion:(NSDictionary *)motion controls:(NSArray<NSDictionary *> *)controls {
    [self loadMotion:motion controls:controls checkpoint:nil];
}
- (void)loadMotion:(NSDictionary *)motion controls:(NSArray<NSDictionary *> *)controls checkpoint:(NSDictionary *)checkpoint {
    const BOOL restart=_phase==Phase::Restarting && _playAfterRestore && [motion[field::live] boolValue];
    NSArray<NSDictionary *> *samples=motion[field::samples];
    const BOOL loadSweep=[motion[field::kind] isEqual:field::equilibrium];
    // Every static solve replaces the whole scene. A reply to the current
    // sweep must leave its timer and fractional progress intact.
    const BOOL continuing=_timer && _live && _ruler.loadAxis && loadSweep && [motion[field::live] boolValue]
        && samples.count && [samples.firstObject[field::load] doubleValue]==_requestedN;
    if (!continuing) {
        [self pause];
        _phase=Phase::Paused;
    }
    _waitingForLoad=NO;
    const BOOL wasLive=_live;
    _live=[motion[field::live] boolValue];
    _done=NO;
    NSString *encoded=_live ? nil : motion[field::audioWav];
    const double audioScale=motion[field::audioScale] ? [motion[field::audioScale] doubleValue] : physicalRate;
    _synced={};
    _physical={};
    _sourceLabel=motion[field::audioLabel];
    _streaming=_live && [motion[field::audioHz] unsignedIntegerValue]==viewer::audio::sampleRate;
    _outputIntervalMs=_live && !_streaming ? [motion[field::outputIntervalMs] doubleValue] : 0;
    _batch=LiveBatch{_live ? [motion[field::initialBatchMs] doubleValue] : 0.};
    const bool hasGas=[samples.firstObject[field::gas] count]==gasComponents;
    const BOOL nativeClock=audioScale==physicalRate && [motion[field::transient] boolValue];
    _synced.configure(motion,encoded,audioScale,nativeClock && !_live,hasGas);
    _hasAudio=_streaming || bool(_synced.source.baked);
    _hasMic=_hasAudio && hasGas;
    if (!_hasMic) _listener=Listener::Camera;
    NSString *direct=_live ? nil : motion[field::physicalWav];
    _alternateAudio=_live ? [motion[field::physicalHz] unsignedIntegerValue]==viewer::audio::sampleRate : direct.length>0;
    if (_alternateAudio) {
        _physical.configure(motion,direct,physicalRate,true,hasGas);
        if (!_live && !_physical.source.baked) _alternateAudio=NO;
    }
    _hasClock=_hasAudio && (_alternateAudio || (!_live && audioScale==physicalRate));
    const bool hadOutlets=_outlets.has_value();
    _outlets=viewer::audio::outletAudio(motion,_live);
    if (hadOutlets && !_outlets && _listener==Listener::Spatial) {
        _listener=Listener::Camera;
        _physicalSelected=NO;
    }
    _probeSource.reset();
    NSArray *probe=motion[field::probePosition];
    if (probe.count==MicPosition{}.size()) {
        const MicPosition position{[probe[0] doubleValue],[probe[1] doubleValue],[probe[2] doubleValue]};
        if (std::ranges::all_of(position,[](double v){return std::isfinite(v);})) _probeSource=position;
    }
    const BOOL oneShot=[motion[field::transient] boolValue] && _hasClock;
    const BOOL enteringEvent=oneShot && !_oneShot;
    if (oneShot!=_oneShot) {
        if (oneShot) {
            _regularClock=_physicalSelected;
            _regularListener=_listener;
            _physicalSelected=YES;
            _listener=!_hasMic ? Listener::Camera : Listener::Room;
        } else {
            _physicalSelected=_regularClock;
            _listener=!_hasMic ? Listener::Camera : _regularListener;
        }
        _oneShot=oneShot;
    }
    if (enteringEvent && self.offersWave) _listener=Listener::Spatial;
    if (!hadOutlets && _outlets && self.offersWave) {
        _physicalSelected=YES;
        _listener=Listener::Spatial;
    }
    if (_listener==Listener::Spatial && !self.offersWave) _listener=Listener::Camera;
    [_cameraTimer invalidate];
    _transient={};
    _captureStartMs=0;
    _modes=loadSweep ? motion[field::modes] : nil;
    _spectrumButton.toolTip=_spectrumButton.accessibilityLabel=!_hasAudio ?
        (_modes ? modesTip : loadSweep ? staticSpectrum : velocitySpectrumTip) : spectrumTip;
    NSNumber *scale=motion[field::scale];
    if (wasLive!=_live || (_defaultScale!=scale && ![_defaultScale isEqual:scale])) {
        [_rate selectMultiplier:scale ? scale.doubleValue : 1];
        _defaultScale=scale;
    }
    _recent=_live && !loadSweep ? [samples mutableCopy] : nil;
    if (checkpoint && _recent.count) _recent[0]=tagged(_recent.firstObject,checkpoint);
    _samples=_recent ?: samples;
    _geometryBytes=geometryBytes(_recent.firstObject);
    _ruler.loadAxis=loadSweep;
    if (!loadSweep && [motion[field::dimensionless] boolValue]) _ruler.dimensionlessAxis=YES;
    _branch.hidden=_latest.hidden=YES;
    _play.enabled=_branch.enabled=_latest.enabled=YES;
    _speaker.enabled=_spectrumButton.enabled=YES;
    self.hidden=!samples.count;
    _sampleIndex=NSNotFound;
    _playheadMs=0;
    _durationMs=[samples.lastObject[field::ms] doubleValue];
    if (_synced.source.baked) _durationMs=std::max(_durationMs,_synced.source.baked->endMs());
    [_details load:_samples controls:controls];
    [self configureAccessories];
    NSArray *keys=[controls valueForKey:field::key];
    const auto modeIndex=keys ? [keys indexOfObject:field::runMode] : NSNotFound;
    _selector.enabled=modeIndex!=NSNotFound && _edit;
    _selector.hidden=!_selector.enabled && !samples.count;
    _selector.toolTip=_selector.enabled ? modeTip : fixedModeTip;
    _selector.tag=modeIndex;
    _selector.selectedSegment=_selector.enabled ? [controls[modeIndex][field::value] integerValue]
                                               : NSInteger(_live ? RunMode::Live : RunMode::Baked);
    if (!samples.count) return;
    _loadIndex=_live && loadSweep && _edit && keys ? [keys indexOfObject:field::load] : NSNotFound;
    const BOOL adjustLoad=_loadIndex!=NSNotFound;
    _reset.enabled=!_live || (loadSweep ? adjustLoad : _restart!=nil);
    _reset.toolTip=_reset.accessibilityLabel=loadSweep ? resetLoadTip : _live ? resetRunTip : rewindTip;
    _minLoadN=[(adjustLoad ? controls[_loadIndex][field::min] : samples.firstObject[field::load]) doubleValue];
    _maxLoadN=[(adjustLoad ? controls[_loadIndex][field::max] : samples.lastObject[field::load]) doubleValue];
    _requestedN=[samples.firstObject[field::load] doubleValue];
    _ruler.toolTip=loadSweep ? (_live ? solveLoad : recordedLoad) : nil;
    _play.enabled=_rate.enabled=!loadSweep || (_maxLoadN>_minLoadN && (!_live || adjustLoad));
    _transport->setPlaying(_timer!=nil);
    _rate.toolTip=_rate.accessibilityLabel=loadSweep ? [NSString stringWithFormat:sweepTip,sweepSeconds] : _live ? liveSpeed : speed;
    _rate.showsTarget=_live && !loadSweep && !_ruler.dimensionlessAxis;
    _actual.toolTip=nil;
    _actual.stringValue=loadSweep ? (_timer ? loadPlaying : _live ? loadLabel : loadBaked) : _live ? idle : bakedLabel;
    _clock.toolTip=[motion[stalledKey] boolValue] ? stalled : nil;
    const bool hasStress=samples.firstObject[field::stress]!=nil;
    const bool hasPressure=samples.firstObject[field::pressure]!=nil;
    NSString *metric=hasStress ? field::stress : hasPressure ? field::pressure : field::peak;
    _peak.toolTip=_peak.accessibilityLabel=hasStress ? peakStress : hasPressure ? peakPressure : peak;
    _peakIndex=0;
    _sparks=[NSMutableIndexSet indexSet];
    for (NSUInteger i=0;i<samples.count;++i) {
        if ([samples[i][metric] doubleValue]>[samples[_peakIndex][metric] doubleValue]) _peakIndex=i;
        if ([samples[i][field::spark] boolValue]) [_sparks addIndex:i];
    }
    _spark.enabled=_sparks.count>0;
    _spark.toolTip=_spark.accessibilityLabel=_spark.enabled ? jumpSpark : noSpark;
    _peak.enabled=[samples[_peakIndex][metric] doubleValue]>0;
    [self moveTo:(_live || (scale && !loadSweep)) ? 0 : samples.count-1];
    if (restart) [self play];
}
- (void)updateLive:(NSDictionary *)sample done:(BOOL)done {
    [self updateLive:sample done:done checkpoint:nil];
}
- (void)updateLive:(NSDictionary *)sample done:(BOOL)done checkpoint:(NSDictionary *)checkpoint {
    if (!_recent || !sample || _phase==Phase::Restarting) return;
    _batch.complete(NSProcessInfo.processInfo.systemUptime*msPerSecond,refresh*msPerSecond);
    // PCM follows the requested clock, even on ticks sharing a solver pose.
    // A late reply can extend the recording without moving a parked playhead.
    const BOOL parked=self.reviewing;
    if (sample[field::audioPCM]) {
        [self captureChunk:sample done:done];
        NSMutableDictionary *pose=[sample mutableCopy];
        [pose removeObjectForKey:field::audioPCM];
        [pose removeObjectForKey:field::physicalPCM];
        [pose removeObjectForKey:field::sourcesPCM];
        [pose removeObjectForKey:field::chamberTrace];
        sample=pose;
    } else if (done && self.transientAudio) {
        [self captureChunk:sample done:YES];
    } else if (_hasMic) {
        const auto pressure=[[sample[field::gas] lastObject] doubleValue];
        _synced.probe.prime(pressure);
        if (_alternateAudio) _physical.probe.prime(pressure);
    }
    const double stamp=[sample[field::ms] doubleValue];
    if (stamp>_durationMs) {
        [_recent addObject:tagged(sample,checkpoint)];
        for (auto audio:{&_synced,&_physical})
            if (audio->hasGas) audio->checkpoints.push_back(audio->probe);
        _geometryBytes+=geometryBytes(sample);
        _durationMs=stamp;
        const auto oldest=[checkpoint[field::oldest] unsignedLongLongValue];
        while (_recent.count>1 && (_recent.count>maxHistory || _geometryBytes>maxGeometryBytes ||
               [_recent.firstObject[field::checkpoint][field::checkpointID] unsignedLongLongValue]<oldest)) {
            _geometryBytes-=geometryBytes(_recent.firstObject);
            [_recent removeObjectAtIndex:0];
            for (auto audio:{&_synced,&_physical})
                if (audio->hasGas) audio->checkpoints.pop_front();
        }
        for (auto audio:{&_synced,&_physical})
            audio->discardBefore([_recent.firstObject[field::ms] doubleValue]);
        if (_outlets) _outlets->discardBefore([_recent.firstObject[field::ms] doubleValue]);
        if (!_hasAudio && !_spectrum.hidden && (done || NSProcessInfo.processInfo.systemUptime-_velocityUpdated>=velocityRefresh))
            [self refreshVelocity];
    }
    _done=done;
    if (parked) { [self showTime:_playheadMs]; return; }
    if (_done) {
        [self pauseDraining:self.physicalAudio];
        _actual.stringValue=sample[field::rpm] ? stalled : completed;
    } else if (_timer) {
        const double actual=_liveRate.observe(NSProcessInfo.processInfo.systemUptime*msPerSecond,stamp);
        const double target=[_rate.selectedItem.representedObject doubleValue];
        const bool stopped=sample[field::rpm] && [sample[field::rpm] doubleValue]==0;
        const BOOL collecting=self.transientAudio && self.audible && !_transient.capture.delivered;
        NSString *label=[NSString stringWithFormat:_ruler.dimensionlessAxis ? benchmarkRate : measuredRate,actual];
        _actual.toolTip=_ruler.dimensionlessAxis ? label : [NSString stringWithFormat:rateTip,target,actual];
        if (collecting) label=capturing;
        else if (stopped) {
            label=crankStopped;
            _actual.toolTip=crankTip;
        } else if (_outlets && _listener==Listener::Spatial && self.audible && !_outlets->inRange([self eyeM])) {
            label=micOutOfRange;
            _actual.toolTip=missingWave;
        } else if (self.smoothLive && self.audible) {
            NSString *smooth=[NSString stringWithFormat:smoothRate,actual];
            if ([smooth sizeWithAttributes:@{NSFontAttributeName:_actual.font}].width+4<=NSWidth(_actual.bounds))
                label=smooth;
            _actual.toolTip=[NSString stringWithFormat:@"%@\n%@",_actual.toolTip,smoothTip];
        }
        _actual.stringValue=label;
    }
    [self moveTo:_recent.count-1];
    // When a batch finishes after the next display deadline, the timer
    // has already fired while the worker was busy. Dispatch the outstanding
    // work now to keep the audio queue fed. ModelSession permits one flight.
    if (_timer && NSProcessInfo.processInfo.systemUptime-_lastTick>=refresh)
        [self tick:_timer];
}
- (void)branch:(id)sender {
    if (!_resumeHere) return;
    NSNumber *checkpoint=[self beginRestorePlaying:YES];
    if (checkpoint) _resumeHere(checkpoint);
}
- (NSNumber *)beginRestorePlaying:(BOOL)playNow {
    NSNumber *checkpoint=self.selectedCheckpoint;
    if (!checkpoint || self.restoring) return nil;
    [self pause];
    _playAfterRestore=playNow;
    _phase=Phase::Restoring;
    _reset.enabled=_play.enabled=_previous.enabled=_next.enabled=NO;
    _branch.enabled=_latest.enabled=NO;
    _actual.stringValue=restoringLabel;
    return checkpoint;
}
- (void)finishRestore:(NSNumber *)accepted {
    if (!self.restoring) return;
    _phase=Phase::Paused;
    _reset.enabled=self.canRestart;
    _play.enabled=_branch.enabled=_latest.enabled=YES;
    const auto index=[_recent indexOfObjectPassingTest:^BOOL(NSDictionary *frame,NSUInteger,BOOL *) {
        return [accepted isEqual:frame[field::checkpoint][field::checkpointID]];
    }];
    if (index==NSNotFound) {
        [self showTime:_playheadMs];
        return;
    }
    // Only truncate after the worker has successfully restored the solver.
    [_details keepReferenceFrom:index];
    while (_recent.count>index+1) {
        _geometryBytes-=geometryBytes(_recent.lastObject);
        [_recent removeLastObject];
    }
    _durationMs=[_recent.lastObject[field::ms] doubleValue];
    _done=NO;
    const auto end=[(_recent.lastObject[field::audioEnd] ?: _recent.lastObject[field::ms]) doubleValue];
    for (auto audio:{&_synced,&_physical}) audio->restore(_recent.count,end);
    if (_outlets) _outlets->truncate(end);
    _transient={};
    _captureStartMs=end;
    if (!_spectrum.hidden) [self refreshSpectrum];
    [self moveTo:index];
    if (_playAfterRestore) [self play];
}
- (void)clearHistory {
    if (!_recent.count) return;
    if (self.reviewing) [self pause];
    NSDictionary *latest=_recent.lastObject;
    [_recent removeAllObjects];
    [_recent addObject:latest];
    _geometryBytes=geometryBytes(latest);
    for (auto audio:{&_synced,&_physical}) audio->clear();
    if (_outlets) _outlets->clear();
    _transient={};
    _captureStartMs=0;
    [self refreshSpectrum];
    [self moveTo:0];
}
- (void)goToLatest {
    if (!_recent.count || self.restoring || _phase==Phase::Restarting) return;
    [self pause];
    [self moveTo:_recent.count-1];
}
// Static studies have no elapsed physical time. The live arm's input is
// an integer number of newtons. A bake can contain fractional loads.
- (void)seekLoad:(double)newtons {
    if (_live) {
        if (_loadIndex==NSNotFound || !_edit) return;
        const double target=std::clamp(std::round(newtons),_minLoadN,_maxLoadN);
        if (target==_requestedN) return;
        _requestedN=target;
        _waitingForLoad=YES;
        _edit(_loadIndex,target);
        return;
    }
    NSInteger nearest=0;
    for (NSUInteger i=1;i<_samples.count;++i) {
        if (std::abs([_samples[i][field::load] doubleValue]-newtons) <
            std::abs([_samples[nearest][field::load] doubleValue]-newtons)) nearest=i;
    }
    if (_sampleIndex!=nearest) [self moveTo:nearest];
}
- (void)scrub:(double)position {
    if (self.restoring || _phase==Phase::Restarting || !_samples.count || !std::isfinite(position)) return;
    [self pause];
    if (_ruler.loadAxis) {
        [self seekLoad:position];
        // Snap back to the solved force when a drag stays within the
        // same baked level or a live solve is still outstanding.
        [_ruler showStart:_minLoadN end:_maxLoadN current:[self.sample[field::load] doubleValue]];
    } else [self showTime:position];
}
- (void)syncTransport {
    if (!_recent.count || _phase==Phase::Restarting || self.restoring) return;
    const BOOL history=_sampleIndex<(NSInteger)_recent.count-1;
    _rate.showsTarget=!history && !_ruler.dimensionlessAxis && !_ruler.loadAxis;
    if (history) _phase=_timer ? Phase::Replaying : Phase::Inspecting;
    else _phase=_done ? Phase::Finished : _timer ? Phase::Playing : Phase::Paused;
    _latest.hidden=!history;
    const BOOL canBranch=self.selectedCheckpoint && _resumeHere;
    _branch.hidden=!canBranch;
    _transport->layoutHistory(_branch);
    if (history) {
        _actual.stringValue=canBranch ? (_timer ? replayLabel : checkpointLabel) : (_timer ? replay : review);
        _actual.toolTip=canBranch ? branchHint : reviewTip;
    } else if (!_timer) {
        _actual.stringValue=_done ? (self.sample[field::rpm] ? stalled : completed) : idle;
        _actual.toolTip=nil;
    }
    if (!_timer) {
        const BOOL restart=_phase==Phase::Finished;
        NSString *hint=restart ? restartTip : history ? historyPlay : play;
        _transport->setPlaying(NO,hint);
    }
}
- (void)moveTo:(NSInteger)index {
    index=std::clamp<NSInteger>(index,0,_samples.count-1);
    [self showSample:index atMs:[_samples[index][field::ms] doubleValue]];
}
- (void)showSample:(NSInteger)index atMs:(double)ms {
    const BOOL changed=_live || index!=_sampleIndex;
    _sampleIndex=index;
    _playheadMs=ms;
    [self syncTransport];
    // History selection refers to a solved frame. Never label that frame
    // with the unsolved fraction between it and the next checkpoint.
    const double shown=self.reviewing && !_timer ? [self.sample[field::ms] doubleValue] : ms;
    if (_ruler.loadAxis) {
        const double load=[self.sample[field::load] doubleValue];
        [_ruler showStart:_minLoadN end:_maxLoadN current:load];
        _clock.stringValue=[NSString stringWithFormat:loadDisplay,load];
        _previous.enabled=_play.enabled && load>_minLoadN;
        _next.enabled=_play.enabled && load<_maxLoadN;
    } else {
        [_ruler showStart:[_samples.firstObject[field::ms] doubleValue] end:_durationMs current:shown];
        [_details showIndex:index time:shown end:_durationMs];
        _clock.stringValue=_ruler.dimensionlessAxis ? [NSString stringWithFormat:benchmarkClock,shown/msPerSecond] : simulationTime(shown);
        _previous.enabled=!self.restoring && _sampleIndex>0;
        _next.enabled=!self.restoring && (_live ? self.reviewing || !_done : _sampleIndex+1<(NSInteger)_samples.count);
        [self refreshChanges];
    }
    if (!_spectrum.hidden) {
        if (_live && _analysingHistory!=[self inspectRecording]) [self refreshSpectrum];
        if (!_listenerTimer && (!_live || _analysingHistory || !_hasAudio)) [_spectrum seekToMs:shown];
    }
    _spark.contentTintColor=[_sparks containsIndex:_sampleIndex] ? NSColor.systemYellowColor : NSColor.labelColor;
    if (changed && _seek) _seek(self.sample);
    if (changed) [self updateMarker];
}
// Crank samples aren't equally spaced in time. Seek to the last solved
// pose at or before the selected instant, preserving the exact PCM offset.
- (void)showTime:(double)ms {
    ms=std::clamp(ms,[_samples.firstObject[field::ms] doubleValue],_durationMs);
    NSInteger first=0,end=_samples.count;
    while (first+1<end) {
        const auto mid=first+(end-first)/2;
        if ([_samples[mid][field::ms] doubleValue]<=ms+timeEpsilonMs) first=mid;
        else end=mid;
    }
    // Decimal ruler positions can be a fraction of an ulp below a sample.
    [self showSample:first atMs:std::max(ms,[_samples[first][field::ms] doubleValue])];
}
- (void)seekRecording:(double)ms {
    if (_phase==Phase::Restarting) return;
    if (_ruler.loadAxis || (_hasAudio && !_synced.source.baked && !_analysingHistory) || self.restoring || !_samples.count || !std::isfinite(ms)) return;
    if ((self.transientAudio || _listener==Listener::Spatial) && ms>_durationMs) {
        // The listener can still hear reflections after the last solver pose.
        [self pause];
        [_spectrum seekToMs:ms];
        [self playTake:[self selectedRecording] from:ms];
        return;
    }
    if (!_timer && _clip) [self stopAudio];
    [self showTime:ms];
    if (_playheadMs>=_durationMs) [self pause];
    else if (_timer) [self rateChanged:nil];
}
- (void)step:(id)sender {
    if (self.restoring || ![sender isEnabled]) return;
    [self pause];
    if (_live && _ruler.loadAxis) {
        [self seekLoad:_requestedN+(sender==_next ? loadStepN : -loadStepN)];
    } else if (_live && sender==_next && !self.reviewing) {
        if (!_done && _advance) _advance(0,0);
    } else [self moveTo:_sampleIndex+(sender==_next?1:-1)];
}
- (void)jump:(id)sender {
    if (_live) return;
    NSInteger index=_peakIndex;
    if (sender==_spark) {
        index=[_sparks indexGreaterThanIndex:_sampleIndex];
        if (index==NSNotFound) index=_sparks.firstIndex;
    }
    if (index==NSNotFound) return;
    [self pause];
    [self moveTo:index];
}
- (BOOL)playing { return _timer!=nil; }
- (void)play {
    if (!_timer && !self.hidden) [self toggle:nil];
}
- (void)pause { [self pauseDraining:NO]; }
- (void)stopAfterDrain {
    AVAudioEngine *output=_output;
    const auto delay=int64_t((drainSeconds+_audioEnd)*NSEC_PER_SEC);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,delay),dispatch_get_main_queue(),^{
        if (self->_output==output) [self stopAudio];
    });
}
- (void)pauseDraining:(BOOL)drain {
    if (_paused) _paused();
    if (_phase==Phase::Restarting) {
        // A rejected solve must leave the previous take usable.
        _phase=Phase::Paused;
        _reset.enabled=_play.enabled=_branch.enabled=_latest.enabled=YES;
        _previous.enabled=_sampleIndex>0;
        _next.enabled=_sampleIndex+1<(NSInteger)_samples.count || !_done;
        [self syncTransport];
    }
    if (drain && (_audioQueue || _clip) && _output.running) {
        // Solver completion can arrive with the last sub-millisecond packet.
        // Let that packet drain. A seek or restart can still cancel it.
        if (_audioQueue) _audioQueue->flush();
        [self stopAfterDrain];
    } else [self stopAudio];
    if (!_timer) return;
    [_timer invalidate];
    _timer=nil;
    _phase=Phase::Paused;
    _actual.stringValue=_ruler.loadAxis ? (_live ? loadLabel : loadBaked) : _live ? idle : bakedLabel;
    _transport->setPlaying(NO);
    [self syncTransport];
    if (!_spectrum.hidden && (!_hasAudio || self.transientAudio || _analysingHistory!=[self inspectRecording])) [self refreshSpectrum];
}
- (void)rateChanged:(id)sender {
    _liveRate.start(NSProcessInfo.processInfo.systemUptime*msPerSecond,_playheadMs);
    if (sender==_rate && self.physicalAudio) {
        // Re-anchor the picture without replaying the transient on every
        // mouse move. Listener changes and explicit seeks still start a clip.
        _startMs=_playheadMs;
        _awaitDevice=NO;
        _lastTick=_started=NSProcessInfo.processInfo.systemUptime;
        return;
    }
    [self stopAudio];
    _startMs=_playheadMs;
    if (_timer && !_rate.dragging && self.audible && (!_live || self.reviewing)) {
        const auto track=[self selectedRecording];
        if (track) {
            _clip=std::make_shared<viewer::audio::Clip>(track,_startMs,self.physicalAudio ? physicalRate : [_rate.selectedItem.representedObject doubleValue]);
            if (self.physicalAudio) _audioEnd=std::max(0.,track->endMs()-_startMs)/msPerSecond;
            _awaitDevice=YES;
            if (![self connectAudioOutput]) [self audioFailed];
        }
    }
    _lastTick=_started=NSProcessInfo.processInfo.systemUptime;
}
- (BOOL)canRestart {
    return !self.hidden && _live && !_ruler.loadAxis && _restart && !self.restoring && _phase!=Phase::Restarting;
}
- (void)restartPlaying:(BOOL)playNow {
    if (!self.canRestart) return;
    [self pause];
    _phase=Phase::Restarting;
    _playAfterRestore=playNow;
    _reset.enabled=_play.enabled=_branch.enabled=_latest.enabled=NO;
    _previous.enabled=_next.enabled=NO;
    _actual.stringValue=resettingLabel;
    _restart();
}
- (void)restartRun { [self restartPlaying:YES]; }
- (void)resetRun:(id)sender {
    if (!_reset.enabled || !_samples.count) return;
    if (_live && !_ruler.loadAxis) { [self restartPlaying:NO]; return; }
    [self pause];
    if (_live) [self seekLoad:_minLoadN];
    else [self moveTo:0];
}
- (void)toggle:(id)sender {
    if (!_play.enabled || self.restoring) return;
    if (_timer) { [self pause]; return; }
    if (_live && _done && !self.reviewing) {
        [self restartRun];
        return;
    }
    if (_ruler.loadAxis) {
        _sweepN=_live ? _requestedN : [self.sample[field::load] doubleValue];
        if (_sweepN>=_maxLoadN) {
            _sweepN=_minLoadN;
            [self seekLoad:_sweepN];
        }
        _actual.stringValue=loadPlaying;
    } else {
        if (!_live && _playheadMs>=_durationMs) [self moveTo:0];
        _actual.stringValue=_live ? running : bakedLabel;
    }
    _transport->setPlaying(YES);
    // Slider tracking runs outside the default mode. Keep advancing and
    // feeding the audio queue while the user is dragging a live input.
    _timer=[NSTimer timerWithTimeInterval:refresh target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    _phase=Phase::Playing;
    [self syncTransport];
    if (!_spectrum.hidden && _analysingHistory!=[self inspectRecording]) [self refreshSpectrum];
    [self rateChanged:nil];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}
// Pace the force sweep in wall time. Keep at most one automatic solve
// outstanding so slow FEA replies can be displayed before the next edit.
- (void)tickLoad:(double)now scale:(double)scale {
    if (_waitingForLoad) return;
    const double delta=std::max(0.,now-_lastTick);
    _lastTick=now;
    _sweepN=std::min(_maxLoadN,_sweepN+delta*scale*(_maxLoadN-_minLoadN)/sweepSeconds);
    [self seekLoad:_sweepN];
    if (_sweepN>=_maxLoadN && !_waitingForLoad) [self pause];
}
- (void)tick:(id)sender {
    if (_output && viewer::audio::externalMic(_listener)) _output.mainMixerNode.outputVolume=[self listenerGain];
    const double now=NSProcessInfo.processInfo.systemUptime;
    const double scale=[_rate.selectedItem.representedObject doubleValue];
    if (_ruler.loadAxis) { [self tickLoad:now scale:scale]; return; }
    if (_live && _phase!=Phase::Replaying) {
        // Discrete output clocks can fall between display ticks. Keep each
        // accepted deadline anchored to the last one, even on a late reply.
        // Never advance the clock when ModelSession is still busy.
        if (_outputIntervalMs>0) {
            const double period=_outputIntervalMs/(msPerSecond*scale);
            const double due=_lastTick+period;
            if (now>=due && _advance && _advance(_outputIntervalMs,0))
                _lastTick=std::max(now-maxBacklog,due);
            const double remaining=_lastTick+period-now;
            if (remaining>0 && remaining<refresh)
                _timer.fireDate=[NSDate dateWithTimeIntervalSinceNow:remaining];
            return;
        }
        // Include worker latency once. Bound catch-up if the solver or UI falls behind.
        const double dt=std::min(now-_lastTick,maxLiveInterval);
        // Muting controls the device only. Keep the waveform for rewind.
        // If exhaust substeps miss a display tick, retain the outstanding
        // time for the cheaper closed-valve strokes. Bound the debt to the
        // audio prefill duration so a suspended app never runs a long catch-up.
        const double desired=dt*msPerSecond*scale;
        const double amount=_batch.request(desired);
        // Keep motion-synced PCM the length of this tick. The independent
        // physical microphone continues to cover only the solved interval.
        const double audioScale=amount<desired ? amount/(dt*msPerSecond) : scale;
        if (dt>0 && _advance && _advance(amount,_streaming ? audioScale : 0)) {
            _batch.submit(amount,now*msPerSecond);
            // Eager dispatch after a late reply moves the display deadline.
            // Without realignment the next timer may fire during that solve
            // and leave the worker idle for nearly another full tick.
            if (_batch.limit>0 && sender==_timer)
                _timer.fireDate=[NSDate dateWithTimeIntervalSinceNow:refresh];
            _lastTick=std::max(now-maxBacklog,_lastTick+dt);
        }
        return;
    }
    double ms=_startMs+(now-_started)*msPerSecond*scale;
    if (_clip) {
        const auto start=_clip->hostStart(),host=mach_absolute_time();
        if (_output.running && start) {
            const auto ticks=host>start ? host-start : 0;
            const double elapsed=[AVAudioTime secondsForHostTime:ticks];
            if (self.physicalAudio) {
                // Align just the initial start. Once the speaker begins,
                // the picture runs at its own rate, even past the clip end.
                if (host<start) return;
                if (_awaitDevice) {
                    _awaitDevice=NO;
                    _started=now-elapsed;
                    ms=_startMs+elapsed*msPerSecond*scale;
                }
                if (elapsed>_audioEnd+drainSeconds) [self stopAudio];
            } else ms=_clip->timeMs(elapsed*msPerSecond);
        } else if (_output.running && now-_started<deviceStartTimeout) return;
        else {
            [self audioFailed];
            [self rateChanged:nil];
            return;
        }
    }
    [self showTime:ms];
    if (_playheadMs>=_durationMs) {
        if (!_live || _done) [self pauseDraining:self.transientAudio || _listener==Listener::Spatial];
        else {
            _actual.stringValue=running;
            if (self.transientAudio) {
                _lastTick=_started=now;
                _startMs=_playheadMs;
                if (_clip) [self stopAfterDrain];
            } else [self rateChanged:nil];
        }
    }
}
- (BOOL)handleKey:(NSEvent *)event {
    return !self.hidden && _transport->handleKey(event);
}
@end
