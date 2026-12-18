#import "MotionBar.h"
#import "SpectrumView.h"
#import "Schema.h"
#import <AVFAudio/AVFAudio.h>
#include "LiveAudio.hpp"
#include <algorithm>
#include <cmath>
#include <memory>

namespace {
constexpr CGFloat width=604, height=40, inset=16, buttonSize=30, buttonY=5, corner=9;
constexpr CGFloat backX=6, backWidth=63, previousX=72;
constexpr CGFloat trackY=10, trackHeight=20, clockX=422, clockWidth=92, speedX=517, speedWidth=81;
constexpr CGFloat trackGap=4;
constexpr CGFloat speakerWidth=72, spectrumWidth=102;
constexpr AVAudioChannelCount mono=1;
constexpr NSTimeInterval refresh=1.0/60.0, maxLiveInterval=1.0/30.0, msPerSecond=1000;
constexpr long long secondsPerMinute=60, hundredthsPerSecond=100;
constexpr CGFloat symbolSize=13, fontSize=12, modeSize=10;
constexpr CGFloat clockY=3, clockHeight=17, modeY=21, modeHeight=15, readoutY=11;
constexpr CGFloat selectorHeight=17, loadTitleWidth=48;
constexpr auto defaultRate=0;
NSArray<NSNumber *> *const rates=@[@1, @0.1, @0.05, @0.01, @0.001];
NSString *const rateFormat=@"%g×";
NSString *const peakPressure=@"First sample at peak cylinder pressure", *const peakStress=@"First sample at peak stress";
NSString *const jumpSpark=@"Jump to next spark", *const noSpark=@"No spark in this recording";
NSString *const showVectors=@"Show velocity vectors", *const hideVectors=@"Hide velocity vectors";
NSString *const showGas=@"Show chamber pressure", *const hideGas=@"Hide chamber pressure";
NSString *const pressureIcon=@"gauge", *const restartIcon=@"arrow.counterclockwise";
NSString *const stalledKey=@"stalled", *const stalled=@"Stalled";
NSString *const liveLabel=@"Live", *const bakedLabel=@"Baked", *const loadLabel=@"Load";
NSString *const chooseMode=@"Run mode", *const modeTip=@"Live solves on demand. Baked computes the timeline up front.";
NSString *const solveLoad=@"Drag to solve the current load in newtons";
NSString *const liveSpeed=@"Requested simulation speed", *const actualFormat=@"Actual %.3g× real time";
NSString *const idle=@"Paused", *const running=@"Solving…", *const completed=@"Finished", *const restartTip=@"Restart at current settings";
NSString *const audioPlay=@"Play recorded signal once at 1× physical speed", *const audioStop=@"Stop sound preview";
NSString *const audioIcon=@"speaker.wave.2.fill", *const stopIcon=@"stop.fill";
NSString *const mutedIcon=@"speaker.slash.fill", *const soundTitle=@"Sound";
NSString *const spectrumIcon=@"waveform", *const spectrumTitle=@"Spectrogram";
NSString *const spectrumTip=@"Show exhaust spectrogram and spectrum. Works while muted.";
NSString *const shortRate=@"%.2g×";
NSString *const enableSound=@"Enable live exhaust sound during playback", *const muteSound=@"Mute live exhaust sound";
NSString *const audioUnavailable=@"Sound preview unavailable";
NSString *const design=@"Design", *const previous=@"Previous sample   ←", *const next=@"Next sample   →";
NSString *const play=@"Play motion   Space", *const pauseTip=@"Pause motion   Space";
NSString *const peak=@"First recorded sample at peak reaction", *const scrub=@"Motion sample";
NSString *const speed=@"Playback speed", *const loadDisplay=@"%.4g N";
NSString *const msFormat=@"%.4g ms", *const secondsFormat=@"%.3f s", *const minutesFormat=@"%lld:%02lld.%02lld";
NSString *const scrubLoad=@"Applied load";
NSString *const prevIcon=@"backward.frame.fill", *const nextIcon=@"forward.frame.fill";
NSString *const playIcon=@"play.fill", *const pauseIcon=@"pause.fill", *const peakIcon=@"chart.xyaxis.line";
NSString *const sparkIcon=@"bolt.fill", *const vectorIcon=@"arrow.up.right";
NSString *const space=@" ", *const empty=@"";
NSString *simulationTime(double ms) {
    if (ms<msPerSecond) return [NSString stringWithFormat:msFormat,ms];
    const double seconds=ms/msPerSecond;
    if (seconds<secondsPerMinute) return [NSString stringWithFormat:secondsFormat,seconds];
    const auto ticks=std::llround(seconds*hundredthsPerSecond);
    const auto whole=ticks/hundredthsPerSecond;
    return [NSString stringWithFormat:minutesFormat,whole/secondsPerMinute,whole%secondsPerMinute,ticks%hundredthsPerSecond];
}
NSImage *symbol(NSString *name,NSString *title) {
    auto image=[NSImage imageWithSystemSymbolName:name accessibilityDescription:title];
    return [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:symbolSize weight:NSFontWeightMedium]];
}
}

@interface MotionBar () <NSSoundDelegate>
@end

@implementation MotionBar {
    NSArray<NSDictionary *> *_samples;
    NSSlider *_track;
    NSSegmentedControl *_selector;
    NSUInteger _loadIndex;
    NSTextField *_clock, *_mode, *_actual;
    NSButton *_play, *_previous, *_next, *_peak, *_spark, *_vectorButton, *_pressureButton, *_speaker;
    NSSound *_sound;
    NSData *_bakedWav;
    NSButton *_spectrumButton;
    SpectrumView *_spectrum;
    AVAudioEngine *_output;
    std::shared_ptr<viewer::audio::Queue> _audioQueue;
    BOOL _soundEnabled;
    NSPopUpButton *_rate;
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
        auto control=[&](CGFloat left, NSString *icon, NSString *title, SEL action) {
            auto b=[NSButton buttonWithTitle:icon?empty:title target:self action:action];
            if (icon) b.image=symbol(icon,title);
            b.frame=NSMakeRect(left,buttonY,icon?buttonSize:backWidth,buttonSize);
            b.bordered=NO;
            b.toolTip=title;
            b.accessibilityLabel=title;
            b.refusesFirstResponder=YES;
            b.font=[NSFont systemFontOfSize:fontSize weight:NSFontWeightMedium];
            b.contentTintColor=NSColor.labelColor;
            [self addSubview:b];
            return b;
        };
        control(backX,nil,design,@selector(returnToDesign:));
        _previous=control(previousX,prevIcon,previous,@selector(step:));
        _play=control(previousX,playIcon,play,@selector(toggle:));
        _play.contentTintColor=NSColor.systemTealColor;
        _next=control(previousX,nextIcon,next,@selector(step:));
        _peak=control(previousX,peakIcon,peak,@selector(jump:));
        _peak.contentTintColor=NSColor.systemOrangeColor;
        _spark=control(previousX,sparkIcon,jumpSpark,@selector(jump:));
        _vectorButton=control(previousX,vectorIcon,hideVectors,@selector(toggleOverlay:));
        _pressureButton=control(previousX,pressureIcon,hideGas,@selector(toggleOverlay:));
        for (NSButton *b in @[_vectorButton,_pressureButton]) {
            [b setButtonType:NSButtonTypePushOnPushOff];
            b.state=NSControlStateValueOn;
        }
        _speaker=control(previousX,audioIcon,audioPlay,@selector(preview:));
        _spectrumButton=control(previousX,spectrumIcon,spectrumTip,@selector(toggleSpectrum:));
        _spectrum=[[SpectrumView alloc] initInCanvas:canvas];
        _track=[NSSlider sliderWithValue:0 minValue:0 maxValue:1 target:self action:@selector(scrub:)];
        _track.controlSize=NSControlSizeSmall;
        _track.continuous=YES;
        _track.accessibilityLabel=scrub;
        _track.trackFillColor=NSColor.systemTealColor;
        [self addSubview:_track];
        _clock=[NSTextField labelWithString:empty];
        _clock.font=[NSFont monospacedDigitSystemFontOfSize:fontSize weight:NSFontWeightMedium];
        _clock.alignment=NSTextAlignmentCenter;
        [self addSubview:_clock];
        _mode=[NSTextField labelWithString:empty];
        _mode.font=[NSFont systemFontOfSize:modeSize weight:NSFontWeightMedium];
        _mode.alignment=NSTextAlignmentCenter;
        [self addSubview:_mode];
        _selector=[NSSegmentedControl segmentedControlWithLabels:@[liveLabel,bakedLabel]
            trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(chooseMode:)];
        _selector.controlSize=NSControlSizeMini;
        _selector.segmentDistribution=NSSegmentDistributionFillEqually;
        _selector.toolTip=modeTip;
        _selector.accessibilityLabel=chooseMode;
        [self addSubview:_selector];
        _actual=[NSTextField labelWithString:idle];
        _actual.font=_clock.font;
        _actual.alignment=NSTextAlignmentCenter;
        _actual.textColor=NSColor.secondaryLabelColor;
        [self addSubview:_actual];
        _rate=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(speedX,7,speedWidth,26) pullsDown:NO];
        for (NSNumber *rate in rates) [self addRate:rate];
        [_rate selectItemAtIndex:defaultRate];
        _rate.controlSize=NSControlSizeSmall;
        _rate.toolTip=speed;
        _rate.accessibilityLabel=speed;
        _rate.target=self;
        _rate.action=@selector(rateChanged:);
        [self addSubview:_rate];
    }
    return self;
}
- (NSDictionary *)sample { return _samples.count?_samples[_sampleIndex]:nil; }
- (BOOL)vectors { return !_vectorButton.hidden && _vectorButton.state==NSControlStateValueOn; }
- (BOOL)gas { return !_pressureButton.hidden && _pressureButton.state==NSControlStateValueOn; }

- (void)updateOverlayButtons {
    _vectorButton.toolTip=_vectorButton.accessibilityLabel=self.vectors ? hideVectors : showVectors;
    _vectorButton.contentTintColor=self.vectors ? NSColor.systemTealColor : NSColor.secondaryLabelColor;
    _pressureButton.toolTip=_pressureButton.accessibilityLabel=self.gas ? hideGas : showGas;
    _pressureButton.contentTintColor=self.gas ? NSColor.systemTealColor : NSColor.secondaryLabelColor;
}
- (void)toggleOverlay:(id)sender {
    [self updateOverlayButtons];
    if (_seek && self.sample) _seek(self.sample);
}

// Only connect the output device once a live, audible frame has arrived.
// No Objective-C calls, allocation or locks on the real-time render thread.
- (void)stopLiveAudio {
    [_output stop];
    _output=nil;
    _audioQueue.reset();
}
- (BOOL)startLiveAudio {
    // A missing system audio component can raise during output-node
    // creation, before startAndReturnError: has an opportunity to fail.
    @try { return [self connectAudioOutput]; }
    @catch (NSException *exception) { return NO; }
}
- (BOOL)connectAudioOutput {
    auto engine=[AVAudioEngine new];
    auto device=[engine.outputNode outputFormatForBus:0];
    if (!device.channelCount || !device.sampleRate) return NO;
    auto format=[[AVAudioFormat alloc] initStandardFormatWithSampleRate:viewer::audio::sampleRate channels:mono];
    auto queue=std::make_shared<viewer::audio::Queue>();
    auto source=[[AVAudioSourceNode alloc] initWithFormat:format renderBlock:
        ^OSStatus(BOOL *silence,const AudioTimeStamp *,AVAudioFrameCount frames,AudioBufferList *buffers) {
            auto data=static_cast<float *>(buffers->mBuffers[0].mData);
            *silence=queue->pull(data,frames)==0;
            return noErr;
        }];
    [engine attachNode:source];
    [engine connect:source to:engine.mainMixerNode format:format];
    if (![engine startAndReturnError:nil]) return NO;
    _audioQueue=queue;
    _output=engine;
    return YES;
}
- (void)updateSpeaker {
    NSString *title=_soundEnabled ? muteSound : enableSound;
    _speaker.image=symbol(_soundEnabled ? audioIcon : mutedIcon,title);
    _speaker.toolTip=_speaker.accessibilityLabel=title;
    _speaker.contentTintColor=_soundEnabled ? NSColor.systemTealColor : NSColor.labelColor;
}
- (void)refreshSpectrum {
    _spectrumButton.contentTintColor=_spectrum.hidden ? NSColor.labelColor : NSColor.systemTealColor;
    [_spectrum resetLive:_live];
    if (!_live && !_spectrum.hidden) {
        [_spectrum showWav:_bakedWav];
        [_spectrum seekToMs:[self.sample[field::ms] doubleValue]];
    }
}
- (void)toggleSpectrum:(id)sender {
    _spectrum.hidden=!_spectrum.hidden;
    [self refreshSpectrum];
}
- (void)playChunk:(NSString *)encoded {
    if ((_spectrum.hidden && !_soundEnabled) || !_timer || !encoded.length) return;
    NSData *bytes=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
    if (!bytes.length || bytes.length%sizeof(float)) return;
    const std::span chunk{static_cast<const float *>(bytes.bytes),bytes.length/sizeof(float)};
    if (!_spectrum.hidden) [_spectrum appendPCM:chunk];
    if (!_soundEnabled) return;
    if (!_output.running && ![self startLiveAudio]) {
        _soundEnabled=NO;
        [self stopLiveAudio];
        [self updateSpeaker];
        _speaker.toolTip=_speaker.accessibilityLabel=audioUnavailable;
        return;
    }
    if (!_audioQueue->push(chunk)) [self stopLiveAudio];
}

// Recorded audio plays once at physical speed, independent of scrubbing.
- (void)showPreviewPlaying:(BOOL)playing {
    NSString *title=playing ? audioStop : audioPlay;
    _speaker.image=symbol(playing ? stopIcon : audioIcon,title);
    _speaker.toolTip=_speaker.accessibilityLabel=title;
    _speaker.contentTintColor=playing ? NSColor.systemTealColor : NSColor.labelColor;
}
- (void)stopPreview {
    _sound.delegate=nil;
    [_sound stop];
    [self showPreviewPlaying:NO];
}
- (void)preview:(id)sender {
    if (_live) {
        _soundEnabled=!_soundEnabled;
        if (!_soundEnabled) [self stopLiveAudio];
        [self updateSpeaker];
        return;
    }
    if (_sound.playing) { [self stopPreview]; return; }
    _sound.currentTime=0;
    _sound.delegate=self;
    if ([_sound play]) [self showPreviewPlaying:YES];
    else _speaker.toolTip=_speaker.accessibilityLabel=audioUnavailable;
}
- (void)sound:(NSSound *)sound didFinishPlaying:(BOOL)flag {
    if (sound==_sound && !sound.playing) [self showPreviewPlaying:NO];
}
- (void)windowClosing:(NSNotification *)notification {
    [self stopPreview];
    [self pause];
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
    [super viewWillMoveToWindow:window];
    NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
    [center removeObserver:self name:NSWindowWillCloseNotification object:nil];
    if (window) [center addObserver:self selector:@selector(windowClosing:) name:NSWindowWillCloseNotification object:window];
    else { [self pause]; [self stopPreview]; }
}

- (void)addRate:(NSNumber *)rate {
    [_rate addItemWithTitle:[NSString stringWithFormat:rateFormat,rate.doubleValue]];
    _rate.lastItem.representedObject=rate;
}
- (void)load:(NSArray<NSDictionary *> *)samples {
    [self loadMotion:samples ? @{field::samples:samples} : nil];
}
- (void)loadMotion:(NSDictionary *)motion {
    [self loadMotion:motion controls:nil];
}
- (void)chooseMode:(NSSegmentedControl *)sender {
    if (!_edit || sender.selectedSegment<0) return;
    [self pause];
    [self stopPreview];
    _edit(sender.tag,sender.selectedSegment);
}
- (void)loadMotion:(NSDictionary *)motion controls:(NSArray<NSDictionary *> *)controls {
    [self pause];
    [self stopPreview];
    _live=[motion[field::live] boolValue];
    _done=NO;
    NSString *encoded=_live ? nil : motion[field::audioWav];
    NSData *bytes=encoded.length ? [[NSData alloc] initWithBase64EncodedString:encoded options:0] : nil;
    _sound=bytes.length ? [[NSSound alloc] initWithData:bytes] : nil;
    const BOOL streaming=_live && [motion[field::audioHz] unsignedIntegerValue]==viewer::audio::sampleRate;
    _soundEnabled=streaming && _soundEnabled;
    _speaker.hidden=!streaming && !_sound;
    _bakedWav=bytes;
    _spectrumButton.hidden=!streaming && !bytes.length;
    if (_spectrumButton.hidden || ![motion[field::samples] count]) _spectrum.hidden=YES;
    _spectrumButton.title=streaming ? spectrumTitle : empty;
    _spectrumButton.imagePosition=streaming ? NSImageLeft : NSImageOnly;
    [_spectrumButton setFrameSize:NSMakeSize(streaming ? spectrumWidth : buttonSize,buttonSize)];
    [self refreshSpectrum];
    _speaker.title=streaming ? soundTitle : empty;
    _speaker.imagePosition=streaming ? NSImageLeft : NSImageOnly;
    [_speaker setFrameSize:NSMakeSize(streaming ? speakerWidth : buttonSize,buttonSize)];
    if (streaming) [self updateSpeaker];
    NSArray<NSDictionary *> *samples=motion[field::samples];
    NSNumber *scale=motion[field::scale];
    if (_defaultScale!=scale && ![_defaultScale isEqual:scale]) {
        NSInteger index=[_rate indexOfItemWithRepresentedObject:scale ?: rates.firstObject];
        if (index<0) {
            [self addRate:scale];
            index=_rate.numberOfItems-1;
        }
        [_rate selectItemAtIndex:index];
        _defaultScale=scale;
    }
    _samples=samples;
    self.hidden=!samples.count;
    _sampleIndex=NSNotFound;
    _spark.hidden=_live || samples.firstObject[field::spark]==nil;
    _vectorButton.hidden=samples.firstObject[field::vectors]==nil;
    _pressureButton.hidden=samples.firstObject[field::gas]==nil;
    if (!samples.count) return;
    const BOOL loadSweep=samples.firstObject[field::load]!=nil;
    NSArray *keys=[controls valueForKey:field::key];
    const auto modeIndex=keys ? [keys indexOfObject:field::runMode] : NSNotFound;
    _selector.hidden=modeIndex==NSNotFound || !_edit;
    _mode.hidden=!_selector.hidden;
    if (!_selector.hidden) {
        _selector.tag=modeIndex;
        _selector.selectedSegment=[controls[modeIndex][field::value] integerValue];
    }
    _loadIndex=_live && loadSweep && _edit && keys ? [keys indexOfObject:field::load] : NSNotFound;
    const BOOL adjustLoad=_loadIndex!=NSNotFound;
    _play.hidden=_rate.hidden=loadSweep;
    _play.image=symbol(playIcon,play);
    _play.toolTip=_play.accessibilityLabel=play;
    _rate.toolTip=_rate.accessibilityLabel=_live ? liveSpeed : speed;
    _previous.hidden=_peak.hidden=_live;
    _next.hidden=_live && loadSweep;
    _track.hidden=_live && !adjustLoad;
    _actual.hidden=!_live;
    _actual.stringValue=loadSweep ? loadLabel : idle;
    CGFloat left=previousX;
    for (NSButton *button in @[_previous,_play,_next,_peak,_spark,_vectorButton,_pressureButton,_speaker,_spectrumButton]) {
        if (button.hidden) continue;
        [button setFrameOrigin:NSMakePoint(left,buttonY)];
        left+=NSWidth(button.frame);
    }
    left+=trackGap;
    const CGFloat right=loadSweep ? NSMaxX(_rate.frame)-clockWidth : clockX;
    _mode.stringValue=_live ? liveLabel : bakedLabel;
    _mode.toolTip=[motion[stalledKey] boolValue] ? stalled : _mode.stringValue;
    _mode.textColor=_live ? NSColor.systemTealColor : NSColor.secondaryLabelColor;
    _mode.frame=NSMakeRect(right,modeY,clockWidth,modeHeight);
    _selector.frame=NSMakeRect(right,modeY,clockWidth,selectorHeight);
    _clock.frame=NSMakeRect(right,clockY,clockWidth,clockHeight);
    _actual.frame=NSMakeRect(left,readoutY,adjustLoad ? loadTitleWidth : right-left-trackGap,clockHeight);
    if (adjustLoad) left+=loadTitleWidth+trackGap;
    _track.frame=NSMakeRect(left,trackY,right-left-trackGap,trackHeight);
    _track.accessibilityLabel=loadSweep ? scrubLoad : scrub;
    _track.toolTip=adjustLoad ? solveLoad : nil;
    [self updateOverlayButtons];
    _track.minValue=adjustLoad ? [controls[_loadIndex][field::min] doubleValue] : 0;
    _track.maxValue=adjustLoad ? [controls[_loadIndex][field::max] doubleValue] : samples.count-1;
    const bool hasStress=samples.firstObject[field::stress]!=nil;
    NSString *metric=hasStress ? field::stress : scale ? field::pressure : field::peak;
    _peak.toolTip=_peak.accessibilityLabel=hasStress ? peakStress : scale ? peakPressure : peak;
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
}
- (void)updateLive:(NSDictionary *)sample done:(BOOL)done {
    if (!_live || !sample) return;
    [self playChunk:sample[field::audioPCM]];
    _samples=@[sample];
    _done=done;
    if (_done) {
        [self pause];
        _actual.stringValue=sample[field::rpm] ? stalled : completed;
        _play.image=symbol(restartIcon,restartTip);
        _play.toolTip=_play.accessibilityLabel=restartTip;
    } else if (_timer) {
        const double wallMs=(NSProcessInfo.processInfo.systemUptime-_started)*msPerSecond;
        const double elapsed=[sample[field::ms] doubleValue]-_startMs;
        if (wallMs>0) {
            _actual.toolTip=[NSString stringWithFormat:actualFormat,elapsed/wallMs];
            _actual.stringValue=_spectrumButton.hidden ? _actual.toolTip : [NSString stringWithFormat:shortRate,elapsed/wallMs];
        }
    }
    [self moveTo:0];
}
- (void)moveTo:(NSInteger)index {
    _sampleIndex=std::clamp<NSInteger>(index,0,_samples.count-1);
    if (!_live && !_spectrum.hidden) [_spectrum seekToMs:[self.sample[field::ms] doubleValue]];
    _spark.contentTintColor=[_sparks containsIndex:_sampleIndex] ? NSColor.systemYellowColor : NSColor.labelColor;
    if (_loadIndex!=NSNotFound) _track.doubleValue=[self.sample[field::load] doubleValue];
    else _track.integerValue=_sampleIndex;
    _previous.enabled=_sampleIndex>0;
    _next.enabled=_live ? !_done : _sampleIndex+1<(NSInteger)_samples.count;
    NSNumber *load=self.sample[field::load];
    _clock.stringValue=load ? [NSString stringWithFormat:loadDisplay,load.doubleValue]
                            : simulationTime([self.sample[field::ms] doubleValue]);
    if (_seek) _seek(self.sample);
}
- (void)returnToDesign:(id)sender { [self pause]; if (_design) _design(); }
- (void)scrub:(id)sender {
    if (_loadIndex!=NSNotFound && _edit) {
        _edit(_loadIndex,std::round(_track.doubleValue));
        return;
    }
    [self pause];
    [self moveTo:std::lround(_track.doubleValue)];
}
- (void)step:(id)sender {
    [self pause];
    if (_live) {
        if (sender==_next && !_done && _advance) _advance(0,0);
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
- (void)pause {
    [self stopLiveAudio];
    if (!_timer) return;
    [_timer invalidate];
    _timer=nil;
    _actual.stringValue=idle;
    _play.image=symbol(playIcon,play);
    _play.toolTip=_play.accessibilityLabel=play;
}
- (void)rateChanged:(id)sender {
    [self stopLiveAudio];
    if (_live && sender) [_spectrum resetLive:YES];
    _lastTick=_started=NSProcessInfo.processInfo.systemUptime;
    _startMs=[self.sample[field::ms] doubleValue];
}
- (void)toggle:(id)sender {
    if (_play.hidden) return;
    if (_timer) { [self pause]; return; }
    if (_live && _done) {
        if (_restart) _restart();
        return;
    }
    if (!_live && !_next.enabled) [self moveTo:0];
    if (_live) _actual.stringValue=running;
    [self rateChanged:nil];
    _play.image=symbol(pauseIcon,pauseTip);
    _play.toolTip=_play.accessibilityLabel=pauseTip;
    _timer=[NSTimer scheduledTimerWithTimeInterval:refresh target:self selector:@selector(tick:) userInfo:nil repeats:YES];
}
- (void)tick:(id)sender {
    const double now=NSProcessInfo.processInfo.systemUptime;
    const double scale=[_rate.selectedItem.representedObject doubleValue];
    if (_live) {
        // Include worker latency once. Bound catch-up if the solver or UI falls behind.
        const double dt=std::min(now-_lastTick,maxLiveInterval);
        const BOOL audioRequested=_soundEnabled || !_spectrum.hidden;
        if (dt>0 && _advance && _advance(dt*msPerSecond*scale,audioRequested ? scale : 0)) _lastTick=now;
        return;
    }
    const double ms=_startMs+(now-_started)*msPerSecond*scale;
    NSInteger i=_sampleIndex;
    while (i+1<(NSInteger)_samples.count && [_samples[i+1][field::ms] doubleValue]<=ms) ++i;
    if (i!=_sampleIndex) [self moveTo:i];
    if (!_next.enabled) [self pause];
}
- (BOOL)handleKey:(NSEvent *)event {
    if (self.hidden) return NO;
    NSString *key=event.charactersIgnoringModifiers;
    if ([key isEqual:space] && !_play.hidden) [self toggle:nil];
    else if (!_live && key.length==1 && [key characterAtIndex:0]==NSLeftArrowFunctionKey) [self step:_previous];
    else if (!_next.hidden && key.length==1 && [key characterAtIndex:0]==NSRightArrowFunctionKey) [self step:_next];
    else return NO;
    return YES;
}
@end
