#import "StudyPlayer.h"
#import "PlaybackRuler.h"
#import "RunDetails.h"
#import "RatePicker.h"
#import "SpectrumView.h"
#import "Schema.h"
#import "Viewport.h"
#import "AudioOutput.h"
#include "PlaybackControls.h"
#import "HousingDecoder.h"
#include <algorithm>
#include <cmath>
#include <memory>

using namespace viewer::transport;
namespace {
constexpr CGFloat editsLeft=41, editTextWidth=84;
NSString *const changeBackIcon=@"chevron.left", *const changeAheadIcon=@"chevron.right";
NSString *const previousChange=@"Previous input change", *const nextChange=@"Next input change";
NSString *const singleEdit=@"1 change", *const editCount=@"%lu changes", *const noEdits=@"No changes";
NSString *const detailsIcon=@"info.circle", *const showDetails=@"Show state and input timelines";
NSString *const hideDetails=@"Hide state and input timelines";
constexpr NSUInteger maxHistory=600, maxGeometryBytes=48*1024*1024;
enum class Phase { Paused, Playing, Inspecting, Replaying, Restoring, Finished, Restarting };
constexpr CGFloat branchWidth=86, compactBranchWidth=60;
NSString *const branchTitle=@"Run here", *const branchTip=@"Resume the solver at this frame and replace the later frames.";
NSString *const branchHint=@"Edit a live input to change what happens next. Run here replaces later frames. Play reviews them.";
NSString *const restoringLabel=@"Restoring…", *const checkpointLabel=@"History", *const replayLabel=@"Replaying";
NSString *const reviewTip=@"Review saved motion and sound. Return to the latest frame to export.";
enum class Listener : NSInteger { Camera, Chamber, Original };
constexpr NSUInteger gasComponents=4, gasRadius=2, pointSize=2;
constexpr float mmPerMetre=1000;
NSString *const micIcon=@"mic", *const installedIcon=@"mic.fill";
NSString *const cameraLabel=@"Camera", *const chamberLabel=@"Chamber mic", *const monitorLabel=@"Original monitor";
NSString *const cameraTip=@"Camera · external sound and housing vibration with distance gain. Spectrum shows the mix before gain.";
NSString *const housingMix=@"%@ + housing";
NSString *const chamberTip=@"Chamber mic · changing gas pressure at the centre of the uniform chamber";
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
NSString *const pressureIcon=@"gauge", *const restartIcon=@"arrow.counterclockwise";
NSString *const stalledKey=@"stalled", *const stalled=@"Stalled";
NSString *const crankStopped=@"Crank stopped", *const crankTip=@"The crank is stationary. Drag it or press R to restart with the current settings.";
NSString *const fixedModeTip=@"This model provides only one run mode.";
NSString *const restartTip=@"Restart at current settings";
NSString *const loadDisplay=@"%.4g N", *const loadLabel=@"Static load";
NSString *const loadPlaying=@"Sweeping load", *const loadBaked=@"Baked load sweep";
NSString *const sweepTip=@"At 1× the full load sweep takes about %g seconds. Each point is a static equilibrium.";
NSString *const solveLoad=@"Drag to solve the applied load in newtons";
NSString *const recordedLoad=@"Drag to the nearest baked load";
NSString *const audioUnavailable=@"Audio output unavailable. Playback continues muted.";
NSString *const peak=@"First recorded sample at peak reaction", *const peakIcon=@"chart.xyaxis.line";
NSString *const sparkIcon=@"bolt.fill", *const vectorIcon=@"arrow.up.right";
NSString *const space=@" ", *const empty=@"";
NSUInteger geometryBytes(NSDictionary *sample) {
    NSDictionary *mesh=sample[field::replacement];
    return [mesh[field::triangles] length]+[mesh[field::edges] length]+[mesh[field::stressRatios] length];
}
NSDictionary *tagged(NSDictionary *sample,NSDictionary *ticket) {
    if (!ticket) return sample;
    NSMutableDictionary *frame=[sample mutableCopy];
    frame[field::checkpoint]=ticket;
    return frame;
}

// The uniform chamber provides one pressure per solver step. Interpolate
// between those pressures, even when a display tick ends inside a step.
// Store the filter and interpolated endpoint together for branched replay.
struct ChamberProbe {
    viewer::audio::PressureFilter filter;
    viewer::audio::Housing housing;
    viewer::audio::WallSignal wall;
    double pa{};
    void prime(double pressure) {
        pa=pressure;
        filter.reset(pa);
        wall.reset(housing,pa);
    }
    void resize(double radius) {
        if (!housing.valid() || !(radius>0) || radius==housing.radius) return;
        housing.radius=radius;
        wall.reset(housing,pa);
    }
    std::vector<float> render(NSArray<NSNumber *> *trace,double start,double end,std::span<float> camera) {
        const auto count=camera.size();
        std::vector<float> pcm(count);
        if (!(end>start) || !trace.count || trace.count%pointSize) return pcm;
        // Preserve knots between PCM frames, including a worker block whose
        // last crank sample extends into the next time request.
        if (wall.solver.enabled()) {
            double from=start;
            size_t first=0;
            auto mixTo=[&](double to,double pressure) {
                if (!(to>from)) return;
                const double offset=count*((from-start)/(end-start));
                const double span=count*((to-from)/(end-start));
                const auto limit=to>=end ? count : std::min(count,size_t(offset+span));
                wall.mix(camera.subspan(first,limit-first),offset-first,span,(to-from)/msPerSecond,pressure,1);
                first=limit;
                from=to;
            };
            for (NSUInteger i=0;i<trace.count && from<end;i+=pointSize) {
                const auto time=trace[i].doubleValue;
                const auto pressure=trace[i+1].doubleValue;
                if (time<=from) continue;
                if (time<=end) mixTo(time,pressure);
                else mixTo(end,std::lerp(wall.pa,pressure,(end-from)/(time-from)));
            }
            mixTo(end,wall.pa);
        }
        NSUInteger cursor=0;
        double left=start, right=start, a=pa, b=pa;
        auto at=[&](double ms) {
            while (right<ms && cursor<trace.count) {
                left=right;
                a=b;
                right=trace[cursor++].doubleValue;
                b=trace[cursor++].doubleValue;
            }
            return right>ms ? std::lerp(a,b,(ms-left)/(right-left)) : b;
        };
        for (size_t i=0;i<count;++i) {
            const double time=std::lerp(start,end,(i+0.5)/count);
            pcm[i]=filter.sample(at(time));
        }
        pa=at(end);
        return pcm;
    }
};
}

@implementation StudyPlayer {
    NSArray<NSDictionary *> *_samples;
    NSMutableArray<NSDictionary *> *_recent;
    NSUInteger _geometryBytes;
    PlaybackRuler *_ruler;
    RunDetails *_details;
    NSButton *_info, *_earlierEdit, *_laterEdit;
    NSTextField *_editCount;
    NSButton *_latest, *_branch;
    Phase _phase;
    BOOL _playAfterRestore;
    NSSegmentedControl *_selector;
    NSUInteger _loadIndex;
    double _minLoadN, _maxLoadN, _sweepN, _requestedN;
    BOOL _waitingForLoad;
    NSTextField *_clock, *_actual;
    NSButton *_play, *_previous, *_next, *_peak, *_spark, *_vectorButton, *_pressureButton, *_thermalButton, *_speaker;
    viewer::audio::Recording _bakedPCM, _bakedChamber, _bakedCamera;
    viewer::audio::History _historyAudio, _chamberAudio, _cameraAudio;
    ChamberProbe _probe;
    std::deque<ChamberProbe> _probeCheckpoints;
    NSButton *_mic;
    Listener _listener;
    NSString *_sourceLabel;
    BOOL _streaming, _analysingHistory;
    std::shared_ptr<viewer::audio::Clip> _clip;
    double _playheadMs, _durationMs;
    NSButton *_spectrumButton;
    SpectrumView *_spectrum;
    AVAudioEngine *_output;
    std::shared_ptr<viewer::audio::Queue> _audioQueue;
    BOOL _soundEnabled;
    RatePicker *_rate;
    NSTimer *_timer;
    NSTimeInterval _started, _startMs, _lastTick;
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
        const Controls controls(self,self,@selector(chooseMode:),@selector(step:),@selector(toggle:),
                                @selector(goToLatest),@selector(rateChanged:));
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
        _spectrumButton=control(spectrumIcon,spectrumTip,@selector(toggleSpectrum:));
        _branch=control(playIcon,branchTip,@selector(branch:));
        _branch.title=branchTitle;
        _branch.imagePosition=NSImageLeft;
        _branch.contentTintColor=NSColor.systemTealColor;
        _branch.hidden=YES;
        _spectrum=[[SpectrumView alloc] initInCanvas:canvas];
        __weak StudyPlayer *owner=self;
        _spectrum.seek=^(double ms){ [owner seekRecording:ms]; };
        _ruler.seek=^(double position){ [owner scrub:position]; };
        _info=control(detailsIcon,showDetails,@selector(toggleDetails:));
        [_info setFrameOrigin:NSMakePoint(infoLeft,height+(rulerHeight-buttonSize)/2)];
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
    [_output stop];
    _output=nil;
    _audioQueue.reset();
    _clip.reset();
}
- (float)listenerGain {
    NSArray *gas=self.sample[field::gas];
    Viewport *view=_viewport;
    if (_listener!=Listener::Camera || !view || gas.count!=gasComponents) return 1;
    // The study gas is centred on Z. The deck / opening is fixed at its top.
    const float z=([gas[0] floatValue]+[gas[1] floatValue])*mmPerMetre;
    const auto distance=simd_distance(view.listenerPositionMM,simd_float3{0,0,z});
    return float(viewer::audio::cameraGain(distance/mmPerMetre));
}
- (BOOL)connectAudioOutput {
    auto queue=_clip ? nullptr : std::make_shared<viewer::audio::Queue>();
    _output=viewer::audio::connectOutput(_clip,queue,[self listenerGain]);
    if (!_output) return NO;
    _audioQueue=queue;
    return YES;
}
- (void)updateMarker {
    if (_mic.hidden) return;
    NSArray *gas=self.sample[field::gas];
    if (_listener!=Listener::Chamber || gas.count!=gasComponents) {
        [_viewport hideMicrophone];
        return;
    }
    const float z=([gas[0] floatValue]+[gas[1] floatValue]/2)*mmPerMetre;
    [_viewport showMicrophoneAtMM:simd_float3{0,0,z}];
}
- (void)updateListener {
    const BOOL chamber=_listener==Listener::Chamber;
    _spectrum.sourceLabel=chamber ? chamberLabel : _sourceLabel;
    if (_listener==Listener::Camera && !_mic.hidden && _probe.housing.valid())
        _spectrum.sourceLabel=[NSString stringWithFormat:housingMix,_sourceLabel ?: cameraLabel];
    NSString *tip=chamber ? chamberTip : _listener==Listener::Camera ? cameraTip : monitorTip;
    _mic.image=symbol(chamber ? installedIcon : micIcon,tip);
    _mic.contentTintColor=chamber ? NSColor.systemTealColor : NSColor.labelColor;
    _mic.accessibilityLabel=_mic.toolTip=tip;
}
- (void)showListeners:(NSButton *)sender {
    auto menu=[[NSMenu alloc] initWithTitle:listenerMenu];
    for (NSString *label in @[cameraLabel,chamberLabel,monitorLabel]) {
        auto item=[menu addItemWithTitle:label action:@selector(chooseListener:) keyEquivalent:empty];
        item.tag=menu.numberOfItems-1;
        item.target=self;
        item.state=item.tag==NSInteger(_listener) ? NSControlStateValueOn : NSControlStateValueOff;
    }
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(sender.frame),NSMaxY(sender.frame)) inView:self];
}
- (void)chooseListener:(NSMenuItem *)item {
    const auto selected=Listener(item.tag);
    if (_mic.hidden || _listener==selected) return;
    _listener=selected;
    [self updateListener];
    [self updateMarker];
    [self refreshSpectrum];
    // Discard any queued PCM from the previous source. Switching probes
    // leaves solver time, the selected frame and the mute state intact.
    if (_timer && (!_live || self.reviewing)) [self rateChanged:nil];
    else [self stopAudio];
}
- (viewer::audio::Recording)selectedRecording {
    if (_listener==Listener::Camera && !_mic.hidden && _probe.housing.valid())
        return _live ? _cameraAudio.snapshot() : _bakedCamera;
    const BOOL chamber=_listener==Listener::Chamber;
    return _live ? (chamber ? _chamberAudio.snapshot() : _historyAudio.snapshot())
                 : (chamber ? _bakedChamber : _bakedPCM);
}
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
}
- (void)resizeWithOldSuperviewSize:(NSSize)oldSize {
    [super resizeWithOldSuperviewSize:oldSize];
    [self arrangePanels];
}
- (BOOL)inspectRecording {
    return _streaming && (self.reviewing || (!_timer && !_historyAudio.empty()));
}
- (void)refreshSpectrum {
    _spectrumButton.contentTintColor=_spectrum.hidden ? NSColor.labelColor : NSColor.systemTealColor;
    _analysingHistory=[self inspectRecording];
    if (_spectrum.hidden) { [_spectrum resetLive:_live]; return; }
    if (_bakedPCM || _analysingHistory) {
        [_spectrum showRecording:[self selectedRecording] history:_live];
        [_spectrum seekToMs:_playheadMs];
    } else {
        [_spectrum resetLive:YES];
        if (auto track=[self selectedRecording]) {
            constexpr size_t recentSeconds=5;
            const auto samples=std::span(track->pcm);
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
    if (self.restoring || _details.hidden) return;
    NSIndexSet *events=_details.changes;
    auto index=sender==_earlierEdit ? [events indexLessThanIndex:_sampleIndex] : [events indexGreaterThanIndex:_sampleIndex];
    if (index==NSNotFound) return;
    [self pause];
    [self moveTo:index];
}
- (void)layoutDetails {
    _editCount.hidden=_earlierEdit.hidden=_laterEdit.hidden=_details.hidden;
    [self refreshChanges];
    const CGFloat offset=_info.hidden ? 0 : _details.hidden ? infoOffset : RunDetails.rulerOffset;
    _ruler.frame=NSMakeRect(offset,height,width-offset,rulerHeight);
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
- (void)captureChunk:(NSDictionary *)sample {
    NSString *encoded=sample[field::audioPCM];
    if (!_streaming) return;
    NSData *bytes=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
    if (!bytes || bytes.length%sizeof(float)) return;
    const std::span chunk{static_cast<const float *>(bytes.bytes),bytes.length/sizeof(float)};
    const double start=[sample[field::audioStart] doubleValue], end=[sample[field::audioEnd] doubleValue];
    if (!_historyAudio.append(start,end,chunk)) return;
    std::vector<float> chamber,camera;
    if (!_mic.hidden) {
        NSArray *trace=sample[field::chamberTrace];
        if (!trace) trace=@[sample[field::ms],[sample[field::gas] lastObject]];
        NSArray *gas=sample[field::gas];
        if (gas.count==gasComponents) _probe.resize([gas[gasRadius] doubleValue]);
        camera.assign(chunk.begin(),chunk.end());
        chamber=_probe.render(trace,start,end,camera);
        if (_probe.housing.valid()) _cameraAudio.append(start,end,camera);
        _chamberAudio.append(start,end,chamber);
    }
    if (chunk.empty()) return;
    const auto signal=_listener==Listener::Chamber ? std::span<const float>(chamber) :
        _listener==Listener::Camera && !camera.empty() ? std::span<const float>(camera) : chunk;
    if (self.reviewing || !_timer) {
        if (!_spectrum.hidden) [self refreshSpectrum];
        return;
    }
    if (!_spectrum.hidden) [_spectrum appendPCM:signal];
    if (!_soundEnabled || !_timer || _rate.dragging) return;
    if (!_output.running && ![self connectAudioOutput]) {
        [self audioFailed];
        return;
    }
    if (!_audioQueue->push(signal)) [self stopAudio];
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
    const BOOL restart=_phase==Phase::Restarting && [motion[field::live] boolValue];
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
    NSData *bytes=encoded.length ? [[NSData alloc] initWithBase64EncodedString:encoded options:0] : nil;
    auto pcm=viewer::audio::decodeWav(bytes);
    const double audioScale=motion[field::audioScale] ? [motion[field::audioScale] doubleValue] : 1;
    _bakedPCM=viewer::audio::recorded(std::move(pcm),audioScale);
    _bakedChamber.reset();
    _bakedCamera.reset();
    _historyAudio={};
    _cameraAudio={};
    _chamberAudio={};
    _probeCheckpoints.clear();
    _sourceLabel=motion[field::audioLabel];
    _streaming=_live && [motion[field::audioHz] unsignedIntegerValue]==viewer::audio::sampleRate;
    _speaker.hidden=_spectrumButton.hidden=!_streaming && !_bakedPCM;
    NSArray *gas=samples.firstObject[field::gas];
    _mic.hidden=_speaker.hidden || gas.count!=gasComponents;
    if (_mic.hidden) _listener=Listener::Camera;
    else {
        _probe.housing=viewer::audio::readHousing(motion);
        _probe.prime([gas.lastObject doubleValue]);
        if (_bakedPCM) {
            NSArray *trace=motion[field::chamberTrace];
            if (!trace) {
                auto points=[NSMutableArray array];
                for (NSDictionary *sample in samples) {
                    [points addObject:sample[field::ms]];
                    [points addObject:[sample[field::gas] lastObject]];
                }
                trace=points;
            }
            auto camera=_bakedPCM->pcm;
            _bakedChamber=viewer::audio::recorded(_probe.render(trace,0,_bakedPCM->endMs(),camera),audioScale);
            if (_probe.housing.valid()) _bakedCamera=viewer::audio::recorded(std::move(camera),audioScale);
        } else _probeCheckpoints.push_back(_probe);
    }
    [self updateListener];
    if (_spectrumButton.hidden || ![motion[field::samples] count]) _spectrum.hidden=YES;
    [self updateSpeaker];
    NSNumber *scale=motion[field::scale];
    if (wasLive!=_live || (_defaultScale!=scale && ![_defaultScale isEqual:scale])) {
        [_rate selectMultiplier:scale ? scale.doubleValue : 1];
        _defaultScale=scale;
    }
    _recent=_live && !loadSweep ? [samples mutableCopy] : nil;
    if (checkpoint && _recent.count) _recent[0]=tagged(_recent.firstObject,checkpoint);
    _samples=_recent ?: samples;
    _geometryBytes=geometryBytes(_recent.firstObject);
    _info.hidden=_ruler.loadAxis=loadSweep;
    if (loadSweep || !samples.count) _details.hidden=YES;
    _branch.hidden=_latest.hidden=YES;
    _play.enabled=_branch.enabled=_latest.enabled=YES;
    _speaker.enabled=_spectrumButton.enabled=YES;
    [_details load:_samples controls:controls];
    self.hidden=!samples.count;
    _sampleIndex=NSNotFound;
    _playheadMs=0;
    _durationMs=[samples.lastObject[field::ms] doubleValue];
    if (_bakedPCM) _durationMs=std::max(_durationMs,_bakedPCM->endMs());
    [self refreshSpectrum];
    _spark.hidden=_live || samples.firstObject[field::spark]==nil;
    _vectorButton.hidden=samples.firstObject[field::vectors]==nil;
    _pressureButton.hidden=samples.firstObject[field::gas]==nil;
    _thermalButton.hidden=_pressureButton.hidden || !samples.firstObject[field::temperature];
    if (_thermalButton.hidden && _thermalButton.state==NSControlStateValueOn) {
        _pressureButton.state=NSControlStateValueOn;
        _thermalButton.state=NSControlStateValueOff;
    }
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
    _minLoadN=[(adjustLoad ? controls[_loadIndex][field::min] : samples.firstObject[field::load]) doubleValue];
    _maxLoadN=[(adjustLoad ? controls[_loadIndex][field::max] : samples.lastObject[field::load]) doubleValue];
    _requestedN=[samples.firstObject[field::load] doubleValue];
    _ruler.toolTip=loadSweep ? (_live ? solveLoad : recordedLoad) : nil;
    _play.enabled=_rate.enabled=!loadSweep || (_maxLoadN>_minLoadN && (!_live || adjustLoad));
    _play.image=symbol(_timer ? pauseIcon : playIcon,_timer ? pauseTip : play);
    _play.toolTip=_play.accessibilityLabel=_timer ? pauseTip : play;
    _rate.toolTip=_rate.accessibilityLabel=loadSweep ? [NSString stringWithFormat:sweepTip,sweepSeconds] : _live ? liveSpeed : speed;
    _peak.hidden=_live;
    _actual.toolTip=nil;
    _actual.stringValue=loadSweep ? (_timer ? loadPlaying : _live ? loadLabel : loadBaked) : _live ? idle : bakedLabel;
    CGFloat left=buttonInset;
    for (NSButton *button in @[_previous,_play,_next,_peak,_spark,_vectorButton,_pressureButton,_thermalButton,_speaker,_mic,_spectrumButton]) {
        if (button.hidden) continue;
        [button setFrameOrigin:NSMakePoint(left,buttonInset)];
        left+=NSWidth(button.frame);
    }
    left+=trackGap;
    _clock.toolTip=[motion[stalledKey] boolValue] ? stalled : nil;
    _clock.frame=clockFrame();
    _actual.frame=statusFrame(left);
    [_latest setFrameOrigin:NSMakePoint(clockX-buttonSize-trackGap,buttonInset)];
    const CGFloat branch=_mic.hidden ? branchWidth : compactBranchWidth;
    _branch.imagePosition=_mic.hidden ? NSImageLeft : NSNoImage;
    _branch.frame=NSMakeRect(NSMinX(_latest.frame)-branch,buttonInset,branch,buttonSize);
    [self updateOverlayButtons];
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
    if (!_recent || !sample) return;
    // PCM follows the requested clock, even on ticks sharing a solver pose.
    // A late reply can extend the recording without moving a parked playhead.
    const BOOL parked=self.reviewing;
    if (sample[field::audioPCM]) {
        [self captureChunk:sample];
        NSMutableDictionary *pose=[sample mutableCopy];
        [pose removeObjectForKey:field::audioPCM];
        [pose removeObjectForKey:field::chamberTrace];
        sample=pose;
    } else if (!_mic.hidden) _probe.prime([[sample[field::gas] lastObject] doubleValue]);
    const double stamp=[sample[field::ms] doubleValue];
    if (stamp>_durationMs) {
        [_recent addObject:tagged(sample,checkpoint)];
        if (!_mic.hidden) _probeCheckpoints.push_back(_probe);
        _geometryBytes+=geometryBytes(sample);
        _durationMs=stamp;
        const auto oldest=[checkpoint[field::oldest] unsignedLongLongValue];
        while (_recent.count>1 && (_recent.count>maxHistory || _geometryBytes>maxGeometryBytes ||
               [_recent.firstObject[field::checkpoint][field::checkpointID] unsignedLongLongValue]<oldest)) {
            _geometryBytes-=geometryBytes(_recent.firstObject);
            [_recent removeObjectAtIndex:0];
            if (!_mic.hidden) _probeCheckpoints.pop_front();
        }
        _historyAudio.discardBefore([_recent.firstObject[field::ms] doubleValue]);
        _chamberAudio.discardBefore([_recent.firstObject[field::ms] doubleValue]);
        _cameraAudio.discardBefore([_recent.firstObject[field::ms] doubleValue]);
    }
    _done=done;
    if (parked) { [self showTime:_playheadMs]; return; }
    if (_done) {
        [self pause];
        _actual.stringValue=sample[field::rpm] ? stalled : completed;
        _play.image=symbol(restartIcon,restartTip);
        _play.toolTip=_play.accessibilityLabel=restartTip;
    } else if (_timer) {
        const double wallMs=(NSProcessInfo.processInfo.systemUptime-_started)*msPerSecond;
        const double elapsed=[sample[field::ms] doubleValue]-_startMs;
        if (wallMs>0) {
            const bool stopped=sample[field::rpm] && [sample[field::rpm] doubleValue]==0;
            _actual.toolTip=stopped ? crankTip : [NSString stringWithFormat:actualFormat,elapsed/wallMs];
            _actual.stringValue=stopped ? crankStopped : _actual.toolTip;
        }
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
    _play.enabled=_previous.enabled=_next.enabled=NO;
    _branch.enabled=_latest.enabled=NO;
    _actual.stringValue=restoringLabel;
    return checkpoint;
}
- (void)finishRestore:(NSNumber *)accepted {
    if (!self.restoring) return;
    _phase=Phase::Paused;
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
        if (!_mic.hidden) _probeCheckpoints.pop_back();
    }
    _durationMs=[_recent.lastObject[field::ms] doubleValue];
    _done=NO;
    const auto end=[(_recent.lastObject[field::audioEnd] ?: _recent.lastObject[field::ms]) doubleValue];
    _historyAudio.truncate(end);
    _chamberAudio.truncate(end);
    _cameraAudio.truncate(end);
    if (!_mic.hidden) _probe=_probeCheckpoints.back();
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
    _historyAudio={};
    _cameraAudio={};
    _chamberAudio={};
    if (!_mic.hidden) _probeCheckpoints={_probe};
    [self refreshSpectrum];
    [self moveTo:0];
}
- (void)goToLatest {
    if (!_recent.count || self.restoring) return;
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
    if (self.restoring || !_samples.count || !std::isfinite(position)) return;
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
    if (history) _phase=_timer ? Phase::Replaying : Phase::Inspecting;
    else _phase=_done ? Phase::Finished : _timer ? Phase::Playing : Phase::Paused;
    _latest.hidden=!history;
    const BOOL canBranch=self.selectedCheckpoint && _resumeHere;
    _branch.hidden=!canBranch;
    auto rect=_actual.frame;
    rect.size.width=clockX-trackGap-rect.origin.x-(history ? buttonSize : 0)-(canBranch ? NSWidth(_branch.frame) : 0);
    _actual.frame=rect;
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
        _play.image=symbol(restart ? restartIcon : playIcon,hint);
        _play.toolTip=_play.accessibilityLabel=hint;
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
        _clock.stringValue=simulationTime(shown);
        _previous.enabled=!self.restoring && _sampleIndex>0;
        _next.enabled=!self.restoring && (_live ? self.reviewing || !_done : _sampleIndex+1<(NSInteger)_samples.count);
        [self refreshChanges];
    }
    if (!_spectrum.hidden) {
        if (_live && _analysingHistory!=[self inspectRecording]) [self refreshSpectrum];
        if (!_live || _analysingHistory) [_spectrum seekToMs:shown];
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
    if ((!_bakedPCM && !_analysingHistory) || self.restoring || !_samples.count || !std::isfinite(ms)) return;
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
- (void)pause {
    if (_paused) _paused();
    if (_phase==Phase::Restarting) _phase=Phase::Finished;
    [self stopAudio];
    if (!_timer) return;
    [_timer invalidate];
    _timer=nil;
    _phase=Phase::Paused;
    _actual.stringValue=_ruler.loadAxis ? (_live ? loadLabel : loadBaked) : _live ? idle : bakedLabel;
    _play.image=symbol(playIcon,play);
    _play.toolTip=_play.accessibilityLabel=play;
    [self syncTransport];
    if (!_spectrum.hidden && _analysingHistory!=[self inspectRecording]) [self refreshSpectrum];
}
- (void)rateChanged:(id)sender {
    [self stopAudio];
    _startMs=_playheadMs;
    if (_timer && !_rate.dragging && _soundEnabled && (!_live || self.reviewing)) {
        const auto track=[self selectedRecording];
        if (track) {
            _clip=std::make_shared<viewer::audio::Clip>(track,_startMs,[_rate.selectedItem.representedObject doubleValue]);
            if (![self connectAudioOutput]) [self audioFailed];
        }
    }
    _lastTick=_started=NSProcessInfo.processInfo.systemUptime;
}
- (BOOL)canRestart {
    return !self.hidden && _live && !_ruler.loadAxis && _restart && !self.restoring && _phase!=Phase::Restarting;
}
- (void)restartRun {
    if (!self.canRestart) return;
    [self pause];
    _phase=Phase::Restarting;
    _restart();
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
    _play.image=symbol(pauseIcon,pauseTip);
    _play.toolTip=_play.accessibilityLabel=pauseTip;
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
    if (_output && _listener==Listener::Camera) _output.mainMixerNode.outputVolume=[self listenerGain];
    const double now=NSProcessInfo.processInfo.systemUptime;
    const double scale=[_rate.selectedItem.representedObject doubleValue];
    if (_ruler.loadAxis) { [self tickLoad:now scale:scale]; return; }
    if (_live && _phase!=Phase::Replaying) {
        // Include worker latency once. Bound catch-up if the solver or UI falls behind.
        const double dt=std::min(now-_lastTick,maxLiveInterval);
        // Muting controls the device only. Keep the waveform for rewind.
        // If exhaust substeps miss a display tick, retain the outstanding
        // time for the cheaper closed-valve strokes. Bound the debt to the
        // audio prefill duration so a suspended app never runs a long catch-up.
        if (dt>0 && _advance && _advance(dt*msPerSecond*scale,_streaming ? scale : 0))
            _lastTick=std::max(now-maxBacklog,_lastTick+dt);
        return;
    }
    double ms=_startMs+(now-_started)*msPerSecond*scale;
    if (_clip) {
        const auto start=_clip->hostStart(),host=mach_absolute_time();
        if (_output.running && start) {
            const auto ticks=host>start ? host-start : 0;
            ms=_clip->timeMs([AVAudioTime secondsForHostTime:ticks]*msPerSecond);
        } else if (_output.running && now-_started<deviceStartTimeout) return;
        else {
            [self audioFailed];
            [self rateChanged:nil];
            return;
        }
    }
    [self showTime:ms];
    if (_playheadMs>=_durationMs) {
        if (!_live || _done) [self pause];
        else { _actual.stringValue=running; [self rateChanged:nil]; }
    }
}
- (BOOL)handleKey:(NSEvent *)event {
    if (self.hidden) return NO;
    NSString *key=event.charactersIgnoringModifiers;
    if ([key isEqual:space] && !_play.hidden) [self toggle:nil];
    else if (!_previous.hidden && key.length==1 && [key characterAtIndex:0]==NSLeftArrowFunctionKey) [self step:_previous];
    else if (!_next.hidden && key.length==1 && [key characterAtIndex:0]==NSRightArrowFunctionKey) [self step:_next];
    else return NO;
    return YES;
}
@end
