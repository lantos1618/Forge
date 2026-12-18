#import "StudyPlayer.h"
#import "PlaybackRuler.h"
#include "PlaybackControls.h"
#import "RunDetails.h"
#import "SpectrumView.h"
#include "AudioNavigationTest.hpp"
#import "Schema.h"
#import "HousingDecoder.h"
#import "StudyReadouts.h"
#include "AirPlayback.hpp"
#include "LiveAudio.hpp"
#include <simd/simd.h>
#include <cmath>
#include <cassert>
#include <cstdio>

namespace {
NSString *const sparkTitle=@"Jump to next spark", *const hideVectors=@"Hide velocity vectors", *const hideGas=@"Hide chamber pressure";
NSString *const peakTitle=@"First sample at peak cylinder pressure", *const fullLoad=@"100 N";
constexpr double seekMs=12.75, seekBackMs=6.25, clipEndMs=30;
constexpr NSInteger cameraMic=0, chamberMic=1, monitorMic=2;
constexpr float nearMicMM=120, farMicMM=500, middleMM=10;
constexpr double chamberHeightM=0.020, chamberRadiusM=0.012;
constexpr double staticPa=100000, peakPa=150000, frameMs=1, partialMs=0.75;
constexpr double slowRate=0.05;
constexpr double inspectionRate=0.0001;
constexpr double wallMM=3, endPlateMM=5, barrelMM=90, dampingRatio=0.02;
constexpr double shellKgM3=2700, youngPa=69e9, poissonRatio=0.33;
NSString *const stressUnit=@"MPa", *const stressTitle=@"Stress", *const expectedStress=@"Stress 12.34 MPa";
NSString *const phaseText=@"Engaged", *const expectedSpeed=@"Velocity 1.500 m/s";
constexpr auto testSummary="Study player passed for Live/Baked switching, readouts, live load edits, load sweep, spark, audio, vectors, pressure and adaptive air";
constexpr double perMPa=1.e-6, stressPa=12.34e6;
NSString *const forceInput=@"driveN";
NSString *const nextTitle=@"Next sample   →", *const clockStart=@"0 ms";
NSString *const bakedLabel=@"Baked", *const liveLabel=@"Live", *const playTitle=@"Play motion   Space";
NSString *const editedLoad=@"237 N";
constexpr NSInteger liveMode=0, bakedMode=1, loadIndex=0, modeIndex=1;
constexpr double loadStartN=100, loadLimitN=600, draggedN=236.75, solvedN=237;
constexpr double loadTickSeconds=1, sweepEndSeconds=10, bakedMiddleN=36.5;
NSString *const loadUnit=@" N";
NSString *const secondsReading=@"16.650 s", *const minuteReading=@"1:08.40", *const rolloverReading=@"2:00.00";
constexpr double secondsMs=16650, minuteMs=68400, rolloverMs=119999;
// 16 silent 16-bit samples at 48 kHz. Verify decoding without playing audio.
NSString *const silentWAV=@"UklGRkQAAABXQVZFZm10IBAAAAABAAEAgLsAAAB3AQACABAAZGF0YSAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA==";
constexpr double maxTickMs=1000.0/30;
NSDictionary *ticket(NSInteger identifier,NSInteger oldest=1) {
    return @{field::checkpointID:@(identifier),field::oldest:@(oldest),field::inputs:@{}};
}
NSArray *armControls(NSInteger mode, double load) {
    // Reversed order makes this exercise key lookup rather than fixed indices.
    return @[@{field::key:field::load,field::min:@0,field::max:@(loadLimitN),field::value:@(load)},
             @{field::key:field::runMode,field::options:@[liveLabel,bakedLabel],field::value:@(mode)}];
}
void checkLayout(StudyPlayer *bar) {
    for (NSView *view in bar.subviews) {
        if (view.hidden) continue;
        if ([view isMemberOfClass:NSButton.class]) assert(((NSButton *)view).image);
        assert(NSContainsRect(bar.bounds,view.frame));
        for (NSView *other in bar.subviews)
            if (view!=other && !other.hidden) assert(!NSIntersectsRect(view.frame,other.frame));
    }
}
}

// Exercise the view's state transitions in memory, without a window or the
// user's live document. A plateau in the peak must jump to its first sample.
@interface StudyPlayer (Testing)
- (void)jump:(id)sender;
- (void)toggle:(id)sender;
- (void)tickLoad:(double)now scale:(double)scale;
- (void)tick:(id)sender;
- (void)chooseListener:(NSMenuItem *)item;
- (viewer::audio::Recording)selectedRecording;
- (float)listenerGain;
@end

// No device or Metal surface is needed to exercise listener changes.
@interface TestListener : NSObject
@property(nonatomic) simd_float3 listenerPositionMM, marker;
@property(nonatomic) BOOL installed;
@end
@implementation TestListener
- (void)showMicrophoneAtMM:(simd_float3)position { _marker=position; _installed=YES; }
- (void)hideMicrophone { _installed=NO; }
@end

static void checkListeners() {
    auto readouts=@[@{field::readoutKey:field::stress,field::label:stressTitle,field::multiplier:@(perMPa),
                      field::digits:@2,field::unit:stressUnit}];
    assert(!viewer::readouts::format(readouts,@{}));
    assert([viewer::readouts::format(readouts,@{field::stress:@(stressPa)}) isEqual:expectedStress]);
    NSDictionary *spec=readouts.firstObject;
    auto twoRows=viewer::readouts::format(@[spec,spec,spec,spec],@{field::stress:@(stressPa),field::phaseLabel:phaseText});
    assert([twoRows hasPrefix:phaseText] && [twoRows hasSuffix:expectedStress]);
    assert([twoRows componentsSeparatedByString:viewer::readouts::lineBreak].count==2);
    assert([viewer::readouts::format(nil,@{field::velocity:@1.5}) isEqual:expectedSpeed]);
    using namespace viewer::audio;
    auto canvas=[[NSView alloc] initWithFrame:NSMakeRect(0,0,800,600)];
    auto bar=[[StudyPlayer alloc] initInCanvas:canvas];
    auto listener=[TestListener new];
    bar.viewport=(Viewport *)listener;
    auto choose=[&](NSInteger mode) {
        auto item=[NSMenuItem new];
        item.tag=mode;
        [bar chooseListener:item];
    };
    auto gas=[](double pa){ return @[@0,@(chamberHeightM),@(chamberRadiusM),@(pa)]; };
    auto first=@{field::ms:@0,field::gas:gas(staticPa)};
    // Both displayed frames are at rest. The pressure peak occurs in between.
    auto last=@{field::ms:@(frameMs),field::gas:gas(staticPa)};
    auto trace=@[@0,@(staticPa),@(frameMs/8),@(peakPa),@(frameMs),@(staticPa)];
    auto bake=@{field::scale:@1,field::samples:@[first,last],field::audioWav:silentWAV,field::chamberTrace:trace};
    [bar loadMotion:bake];
    checkLayout(bar);
    listener.listenerPositionMM=simd_float3{0,0,nearMicMM};
    const auto near=[bar listenerGain];
    listener.listenerPositionMM=simd_float3{0,0,farMicMM};
    assert(near>[bar listenerGain] && near<1 && !listener.installed);
    auto exterior=[bar selectedRecording];
    assert(exterior && std::ranges::all_of(exterior->pcm,[](float x){return x==0;}));
    choose(chamberMic);
    assert(listener.installed && listener.marker.z==middleMM && [bar listenerGain]==1);
    assert(std::ranges::any_of([bar selectedRecording]->pcm,[](float x){return x>0;}));
    choose(monitorMic);
    assert(!listener.installed && [bar listenerGain]==1 && [bar selectedRecording]==exterior);
    choose(chamberMic);
    auto live=@{field::live:@YES,field::samples:@[first],field::audioHz:@(sampleRate)};
    [bar loadMotion:live controls:nil checkpoint:ticket(1)];
    auto chunk=[&](double step,double start,double end,double pa) {
        const NSUInteger size=std::lround((end-start)*framesPerMs)*sizeof(float);
        auto silence=[[NSMutableData dataWithLength:size] base64EncodedStringWithOptions:0];
        return @{field::ms:@(step),field::gas:gas(pa),field::chamberTrace:@[@(step),@(pa)],
                 field::audioPCM:silence,field::audioStart:@(start),field::audioEnd:@(end)};
    };
    [bar updateLive:chunk(frameMs,0,partialMs,peakPa) done:NO checkpoint:ticket(2)];
    auto complete=[&] {
        [bar updateLive:chunk(frameMs,partialMs,frameMs,peakPa) done:NO];
        [bar updateLive:chunk(2*frameMs,frameMs,2*frameMs,staticPa) done:NO checkpoint:ticket(3)];
    };
    complete();
    auto saved=[bar selectedRecording];
    assert(saved && saved->pcm.size()==2*frameMs*framesPerMs && listener.installed);
    for (NSView *view in bar.subviews)
        if ([view isKindOfClass:PlaybackRuler.class]) ((PlaybackRuler *)view).seek(frameMs);
    assert(bar.reviewing);
    checkLayout(bar);
    auto branch=[bar beginRestorePlaying:NO];
    assert(branch.integerValue==2);
    [bar finishRestore:branch];
    complete();
    assert(saved->pcm==[bar selectedRecording]->pcm);
    choose(cameraMic);
    assert(!listener.installed && std::ranges::all_of([bar selectedRecording]->pcm,[](float x){return x==0;}));

    // The same silent outlet now has an elastic source. The raw outlet
    // must still be available for comparisons and the two paths must
    // stay independent through a rewind and a resumed live run.
    namespace key=viewer::audio::shellField;
    auto material=@{key::density:@(shellKgM3),key::young:@(youngPa),key::poisson:@(poissonRatio)};
    NSMutableDictionary *shell=[material mutableCopy];
    [shell addEntriesFromDictionary:@{key::radius:@(chamberRadiusM*key::mmPerMetre),key::length:@(barrelMM),
        key::thickness:@(wallMM),key::cap:@(endPlateMM),key::damping:@(dampingRatio),key::material:material}];
    auto withHousing=^(NSDictionary *input) {
        NSMutableDictionary *output=[input mutableCopy];
        output[key::shell]=shell;
        return output;
    };
    [bar loadMotion:withHousing(bake)];
    auto bakedMix=[bar selectedRecording];
    choose(monitorMic);
    assert([bar selectedRecording]->pcm==exterior->pcm && bakedMix->pcm!=exterior->pcm);
    choose(cameraMic);
    [bar loadMotion:withHousing(live) controls:nil checkpoint:ticket(1)];
    [bar updateLive:chunk(frameMs,0,partialMs,peakPa) done:NO checkpoint:ticket(2)];
    complete();
    const auto firstMix=[bar selectedRecording];
    assert(firstMix && firstMix->pcm!=saved->pcm);
    for (NSView *view in bar.subviews)
        if ([view isKindOfClass:PlaybackRuler.class]) ((PlaybackRuler *)view).seek(frameMs);
    [bar finishRestore:[bar beginRestorePlaying:NO]];
    complete();
    assert(firstMix->pcm==[bar selectedRecording]->pcm);
    __block bool restarted=false;
    bar.restart=^{ restarted=true; };
    assert(bar.canRestart);
    [bar restartRun];
    assert(restarted && !bar.canRestart);
}

// Drive the same playback clock as MechanismPlayer with synthetic worker costs.
// A delayed callback counts against achieved speed, never as additional gas time.
static void checkAirPlayback() {
    constexpr double fast=2, slow=0.04, tolerance=1.e-8;
    constexpr double stalledSeconds=10, previousCap=200.e-6;
    viewer::air::Playback clock;
    double now=0;
    clock.start(now);
    auto advance=[&](double scale,double throughput,bool switching=false) {
        const auto batch=clock.request(now,scale,switching);
        const double work=batch.advance/throughput;
        now=std::max(now+work,batch.displayAt);
        clock.complete(batch,work,now);
    };
    for (double scale : {1.,0.1,0.02,0.005,1.}) {
        const double until=now+1;
        while (now<until) advance(scale,fast);
        assert(std::abs(clock.liveRate-scale)<tolerance);
    }
    assert(clock.lastAdvance>previousCap);
    const double before=clock.elapsed;
    now+=stalledSeconds;
    advance(1,slow,true);
    assert(clock.elapsed-before>=stalledSeconds && clock.liveRate<slow);
    const double until=now+1;
    while (now<until) advance(1,slow);
    assert(std::abs(clock.liveRate-slow)<tolerance);
    assert(clock.lastAdvance>previousCap);
    const double activeTime=clock.elapsed;
    now+=stalledSeconds;
    clock.start(now);
    advance(1,fast);
    assert(std::abs(clock.elapsed-activeTime-clock.lastAdvance)<tolerance);
    clock={};
    assert(!clock.running && !clock.elapsed && !clock.liveRate);
}

static void checkAudioQueue() {
    using namespace viewer::audio;
    Queue queue;
    std::array<float,prefill> pulse, output;
    constexpr auto half=prefill/2;
    constexpr float level=0.1f;
    pulse.fill(level);
    assert(queue.push({pulse.data(),half}));
    assert(queue.pull(output.data(),half)==0 && output.front()==0);
    assert(queue.push({pulse.data(),half}));
    // Exercise circular wrap and overflow without sending anything to a device.
    for (size_t i=0;i<capacity/prefill;++i) {
        assert(queue.pull(output.data(),prefill)==prefill && output==pulse);
        assert(queue.push(pulse));
    }
    assert(queue.pull(output.data(),half)==half);
    assert(queue.pull(output.data(),prefill)==half && output[half-1]==level && output[half]==0);
    assert(queue.pull(output.data(),prefill)==0);
    for (size_t i=0;i<capacity/prefill;++i) assert(queue.push(pulse));
    assert(!queue.push(pulse));
}

static void checkBakedAudio() {
    using namespace viewer::audio;
    constexpr uint64_t start=700, nextBuffer=800;
    constexpr double playRate=1, halfRate=0.5, offset=1/framesPerMs, elapsed=5;
    const auto signal=recorded({0,1,0,-1});
    std::array<float,4> result{};
    Clip regular(signal,0,playRate);
    assert(!regular.hostStart());
    assert(regular.pull(result.data(),result.size(),start)==result.size());
    assert(regular.hostStart()==start && std::equal(result.begin(),result.end(),signal->pcm.begin()));
    assert(!regular.pull(result.data(),result.size(),nextBuffer));
    assert(regular.hostStart()==start && std::all_of(result.begin(),result.end(),[](auto v){return v==0;}));
    Clip slow(signal,offset,halfRate);
    assert(slow.timeMs(elapsed)==offset+elapsed*halfRate);
    const decltype(result) expected{1,0.5f,0,-0.5f}, tail{-1,-0.5f,0,0};
    assert(slow.pull(result.data(),result.size(),start)==result.size() && result==expected);
    assert(slow.pull(result.data(),result.size(),nextBuffer)==2 && result==tail);
}

static void checkAudioHistory() {
    using namespace viewer::audio;
    History tape;
    constexpr double start=125, halfRate=0.5, fullRate=1;
    constexpr int frames=48;
    const auto first=tone(toneHz);
    const auto second=tone(highToneHz);
    constexpr double end=start+fullRate+halfRate;
    assert(tape.append(start,start+fullRate,std::span(first).first(frames)));
    assert(tape.append(start+fullRate,end,std::span(second).first(frames)));
    auto saved=tape.snapshot();
    assert(saved->timeAt(frames)==start+fullRate && saved->timeAt(frames*2)==end);
    assert(saved->frameAt(start+fullRate)==frames && saved->frameAt(end)==frames*2);
    std::array<float,frames> out;
    constexpr double tolerance=1e-6;
    Clip playback(saved,start+fullRate,halfRate);
    assert(playback.pull(out.data(),frames,1)==frames);
    for (int i=0;i<frames;++i) assert(std::abs(out[i]-second[i])<tolerance);
    // Branching replaces only the new take. An output callback still
    // holding the previous take can drain it without touching UI state.
    tape.truncate(start+fullRate);
    assert(tape.snapshot()->endMs()==start+fullRate && saved->endMs()==end);
    assert(tape.append(start+fullRate,end,std::span(first).first(frames)));
    assert(tape.snapshot()->pcm.back()==first[frames-1]);
    tape.discardBefore(start+fullRate);
    assert(tape.snapshot()->pcm.size()==frames);
    tape.discardBefore(end);
    assert(tape.empty() && !tape.snapshot());
    constexpr double diskScale=0.001;
    auto baked=recorded({first.begin(),first.begin()+frames},diskScale);
    assert(baked->endMs()==diskScale);
    Clip disk(baked,0,diskScale);
    assert(disk.pull(out.data(),frames,1)==frames);
    for (int i=0;i<frames;++i) assert(std::abs(out[i]-first[i])<tolerance);
}

int main() {
    checkAudioNavigation();
    checkAirPlayback();
    checkAudioQueue();
    checkBakedAudio();
    checkAudioHistory();
    @autoreleasepool {
        [NSApplication sharedApplication];
        checkListeners();
        auto canvas=[[NSView alloc] initWithFrame:NSMakeRect(0,0,800,600)];
        auto bar=[[StudyPlayer alloc] initInCanvas:canvas];
        __block NSInteger current=-1;
        bar.seek=^(NSDictionary *sample) { current=[sample[field::ms] integerValue]; };
        [bar load:nil];
        assert(bar.hidden && bar.sampleIndex==NSNotFound && !bar.sample);
        [bar load:@[@{field::ms:@0,field::peak:@0},@{field::ms:@1,field::peak:@2},
                    @{field::ms:@2,field::peak:@8},@{field::ms:@4,field::peak:@8}]];
        assert(!bar.hidden && bar.sampleIndex==3 && current==4);
        [bar jump:nil];
        assert(bar.sampleIndex==2 && current==2);
        PlaybackRuler *ruler=nil;
        for (NSView *view in bar.subviews) if ([view isKindOfClass:PlaybackRuler.class]) ruler=(PlaybackRuler *)view;
        assert(ruler.seek && !ruler.hidden);
        ruler.seek(1.5);
        assert(bar.sampleIndex==1 && current==1);
        ruler.seek(4);
        assert(bar.sampleIndex==3);
        [bar toggle:nil];
        assert(bar.sampleIndex==0 && current==0);
        [bar load:nil];
        assert(bar.hidden && !bar.sample && bar.sampleIndex==NSNotFound);
        // Cycle and sheet studies open at sample zero. The final sample
        // need not be the peak. Preserve a manual playback rate on rebuild.
        NSArray *cycle=@[@{field::ms:@0,field::pressure:@1,field::spark:@0,field::vectors:@[],field::gas:@[]},
                         @{field::ms:@5,field::pressure:@6,field::spark:@1,field::vectors:@[],field::gas:@[]},
                         @{field::ms:@10,field::pressure:@20,field::spark:@0,field::vectors:@[],field::gas:@[]},
                         @{field::ms:@15,field::pressure:@9,field::spark:@1,field::vectors:@[],field::gas:@[]},
                         @{field::ms:@30,field::pressure:@3,field::spark:@0,field::vectors:@[],field::gas:@[]}];
        NSDictionary *engine=@{field::scale:@0.05,field::samples:cycle,field::audioWav:silentWAV};
        [bar loadMotion:engine];
        assert(!bar.hidden && bar.sampleIndex==0 && current==0);
        checkLayout(bar);
        NSButton *spark=nil, *vectors=nil, *peak=nil, *speaker=nil, *next=nil, *gas=nil, *play=nil;
        NSTextField *clock=nil;
        NSSegmentedControl *selector=bar.runMode;
        assert(selector && !selector.superview && selector.controlSize==NSControlSizeRegular);
        [canvas addSubview:selector];
        NSButton *back=nil;
        NSPopUpButton *speed=nil;
        for (NSView *view in bar.subviews) {
            if ([view isKindOfClass:NSTextField.class]) {
                NSTextField *label=(NSTextField *)view;
                if ([label.stringValue isEqual:clockStart]) clock=label;
            }
            assert(![view isKindOfClass:NSSegmentedControl.class]);
            if ([view.toolTip isEqual:viewer::transport::previous]) back=(NSButton *)view;
            if ([view isKindOfClass:NSPopUpButton.class]) speed=(NSPopUpButton *)view;
            if ([view.toolTip isEqual:sparkTitle]) spark=(NSButton *)view;
            if ([view.toolTip isEqual:hideVectors]) vectors=(NSButton *)view;
            if ([view.toolTip isEqual:peakTitle]) peak=(NSButton *)view;
            if ([view.toolTip isEqual:nextTitle]) next=(NSButton *)view;
            if ([view.toolTip isEqual:playTitle]) play=(NSButton *)view;
            if ([view.toolTip isEqual:viewer::transport::muteSound]) speaker=(NSButton *)view;
            if ([view.toolTip isEqual:hideGas]) gas=(NSButton *)view;
        }
        assert(spark.image && spark.enabled && vectors.image && bar.vectors && peak.image);
        assert(speaker.image && !speaker.hidden && !bar.live && back && next && play);
        const NSRect backFrame=back.frame, playFrame=play.frame, nextFrame=next.frame;
        const auto checkTransport=[&] {
            checkLayout(bar);
            assert(!back.hidden && !play.hidden && !next.hidden && !speed.hidden && !ruler.hidden);
            assert(NSEqualRects(backFrame,back.frame) && NSEqualRects(playFrame,play.frame) && NSEqualRects(nextFrame,next.frame));
            assert(NSEqualRects(speed.frame,viewer::transport::rateFrame()) && NSEqualRects(clock.frame,viewer::transport::clockFrame()));
            assert(NSWidth(bar.bounds)==viewer::transport::width && NSMinY(ruler.frame)>=NSMaxY(play.frame));
        };
        assert(!selector.hidden && !selector.enabled && selector.selectedSegment==bakedMode);
        assert(gas.image && bar.gas);
        [peak performClick:nil];
        assert(bar.sampleIndex==2 && current==10);
        [spark performClick:nil];
        assert(bar.sampleIndex==3 && current==15);
        [spark performClick:nil];
        assert(bar.sampleIndex==1 && current==5);
        current=-1;
        [vectors performClick:nil];
        assert(!bar.vectors && bar.sampleIndex==1 && current==5);
        [vectors performClick:nil];
        assert(bar.vectors);
        [gas performClick:nil];
        assert(!bar.gas && bar.vectors && current==5);
        [gas performClick:nil];
        assert(bar.gas);
        [bar loadMotion:@{field::scale:@0.05,field::samples:@[cycle.firstObject,cycle.lastObject]}];
        assert(!spark.hidden && !spark.enabled && bar.vectors);
        [bar loadMotion:@{field::scale:@0.05,field::samples:@[cycle[1],cycle.lastObject]}];
        assert(spark.enabled);
        [spark performClick:nil];
        assert(bar.sampleIndex==0 && current==5);
        assert([speed.selectedItem.representedObject isEqual:@0.05]);
        const NSInteger inspectionPreset=[speed indexOfItemWithRepresentedObject:@(inspectionRate)];
        assert(inspectionPreset>=0 && inspectionPreset<speed.numberOfItems);
        [speed selectItemAtIndex:0];
        assert([speed accessibilityPerformDecrement]);
        assert([speed accessibilityPerformIncrement]);
        assert([speed.selectedItem.representedObject isEqual:@1]);
        [bar loadMotion:engine];
        assert([speed.selectedItem.representedObject isEqual:@1]);
        [bar loadMotion:@{field::scale:@0.001,field::samples:@[
            @{field::ms:@0,field::stress:@0,field::pressure:@1},
            @{field::ms:@1,field::stress:@10,field::pressure:@2},
            @{field::ms:@2,field::stress:@5,field::pressure:@4}]}];
        assert([speed.selectedItem.representedObject isEqual:@0.001]);
        checkLayout(bar);
        assert(spark.hidden && vectors.hidden && !bar.vectors);
        assert(bar.sampleIndex==0 && current==0);
        [bar jump:nil];
        assert(bar.sampleIndex==1 && current==1);
        [bar loadMotion:@{field::kind:field::equilibrium,field::scale:@1,field::samples:@[
            @{field::load:@0,field::stress:@0},@{field::load:@100,field::stress:@5}]}];
        checkTransport();
        assert(bar.sampleIndex==1 && [clock.stringValue isEqual:fullLoad] && ruler.loadAxis);
        [bar toggle:nil];
        assert(bar.playing && bar.sampleIndex==0);
        [bar tickLoad:NSProcessInfo.processInfo.systemUptime+sweepEndSeconds scale:1];
        assert(!bar.playing && bar.sampleIndex==1);
        // Live static analysis edits the force, then waits for a solved
        // sample before updating its readout. Baked scrubs only the sweep.
        __block NSInteger editIndex=NSNotFound;
        __block double editValue=0;
        bar.edit=^(NSInteger index,double value) { editIndex=index; editValue=value; };
        auto arm=[&](double load) {
            return @{field::kind:field::equilibrium,field::live:@YES,field::scale:@1,
                     field::samples:@[@{field::ms:@0,field::load:@(load),field::stress:@1}]};
        };
        [bar loadMotion:nil controls:armControls(liveMode,loadStartN)];
        assert(bar.hidden && selector.enabled && !selector.hidden);
        [bar loadMotion:arm(loadStartN) controls:armControls(liveMode,loadStartN)];
        checkTransport();
        assert(bar.live && bar.sampleIndex==0 && ruler.loadAxis && next.enabled && back.enabled);
        assert(selector.enabled && !selector.hidden && selector.selectedSegment==liveMode);
        assert([[selector labelForSegment:liveMode] isEqual:liveLabel]);
        assert([[selector labelForSegment:bakedMode] isEqual:bakedLabel]);
        assert([ruler.accessibilityMinValue doubleValue]==0 && [ruler.accessibilityMaxValue doubleValue]==loadLimitN);
        assert([ruler.accessibilityValue doubleValue]==loadStartN && [ruler.accessibilityValueDescription hasSuffix:loadUnit]);
        ruler.seek(draggedN);
        assert(editIndex==loadIndex && editValue==solvedN && [clock.stringValue isEqual:fullLoad]);
        [bar loadMotion:arm(solvedN) controls:armControls(liveMode,solvedN)];
        assert([ruler.accessibilityValue doubleValue]==solvedN && [clock.stringValue isEqual:editedLoad]);
        [next performClick:nil];
        assert(editIndex==loadIndex && editValue==solvedN+1);
        [bar loadMotion:arm(editValue) controls:armControls(liveMode,editValue)];
        [back performClick:nil];
        assert(editValue==solvedN);
        [bar loadMotion:arm(editValue) controls:armControls(liveMode,editValue)];
        // The automatic sweep waits for the worker before requesting another
        // equilibrium and leaves the solved load visible through the delay.
        [bar play];
        const auto start=NSProcessInfo.processInfo.systemUptime;
        [bar tickLoad:start+loadTickSeconds scale:1];
        assert(bar.playing && editValue>solvedN && editValue<loadLimitN);
        const double requestedLoad=editValue;
        [bar tickLoad:start+sweepEndSeconds scale:1];
        assert(editValue==requestedLoad && [clock.stringValue isEqual:editedLoad]);
        [bar loadMotion:arm(editValue) controls:armControls(liveMode,editValue)];
        assert(bar.playing && [ruler.accessibilityValue doubleValue]==requestedLoad);
        [bar tickLoad:start+sweepEndSeconds scale:1];
        assert(editValue==loadLimitN);
        [bar loadMotion:arm(editValue) controls:armControls(liveMode,editValue)];
        [bar tickLoad:start+sweepEndSeconds scale:1];
        assert(!bar.playing && !next.enabled && back.enabled);
        [bar play];
        assert(bar.playing && editValue==0);
        [bar loadMotion:arm(editValue) controls:armControls(liveMode,editValue)];
        ruler.seek(solvedN);
        assert(!bar.playing && editValue==solvedN);
        [bar loadMotion:arm(editValue) controls:armControls(liveMode,editValue)];
        selector.selectedSegment=bakedMode;
        [selector sendAction:selector.action to:selector.target];
        assert(editIndex==modeIndex && editValue==bakedMode);
        [bar loadMotion:@{field::kind:field::equilibrium,field::scale:@1,field::samples:@[
            @{field::load:@0,field::stress:@0},@{field::load:@(bakedMiddleN),field::stress:@0.5},
            @{field::load:@(solvedN),field::stress:@1}]}
            controls:armControls(bakedMode,solvedN)];
        checkTransport();
        assert(!bar.live && !selector.hidden && selector.selectedSegment==bakedMode);
        assert(ruler.loadAxis && [ruler.accessibilityMaxValue doubleValue]==solvedN && bar.sampleIndex==2);
        editIndex=NSNotFound;
        ruler.seek(bakedMiddleN+1);
        assert(bar.sampleIndex==1 && [ruler.accessibilityValue doubleValue]==bakedMiddleN && editIndex==NSNotFound);
        assert([ruler accessibilityPerformIncrement]);
        assert(bar.sampleIndex==2 && [ruler.accessibilityValue doubleValue]==solvedN);
        assert([ruler accessibilityPerformDecrement]);
        assert(bar.sampleIndex==1 && [ruler.accessibilityValue doubleValue]==bakedMiddleN);
        [back performClick:nil];
        assert(bar.sampleIndex==0 && editIndex==NSNotFound);
        [bar play];
        [bar tickLoad:NSProcessInfo.processInfo.systemUptime+sweepEndSeconds scale:1];
        assert(!bar.playing && bar.sampleIndex==2 && editIndex==NSNotFound);
        [bar loadMotion:@{field::kind:field::equilibrium,field::samples:@[@{field::load:@0},@{field::load:@0}]}
            controls:armControls(bakedMode,0)];
        checkTransport();
        [bar play];
        assert(!bar.playing && !back.enabled && !play.enabled && !next.enabled && !speed.enabled);
        selector.selectedSegment=liveMode;
        [selector sendAction:selector.action to:selector.target];
        assert(editIndex==modeIndex && editValue==liveMode);
        [bar loadMotion:engine];
        checkTransport();
        assert(!ruler.loadAxis && speed.enabled && play.enabled);
        assert(!selector.hidden && !selector.enabled && selector.selectedSegment==bakedMode);
        assert(bar.sampleIndex==0 && !speed.hidden && !spark.hidden && bar.vectors);
        // Live mode consumes a single worker sample and never scrubs or
        // starts sound. Busy ticks must never advance the visible clock.
        __block double advance=-1;
        __block bool ready=false, restart=false;
        __block double audioRate=-1;
        bar.advance=^BOOL(double ms,double rate) { advance=ms; audioRate=rate; return ready; };
        bar.restart=^{ restart=true; };
        [bar loadMotion:@{field::live:@YES,field::scale:@1,field::samples:@[cycle.firstObject]}];
        checkLayout(bar);
        assert(!ruler.hidden && NSMinX(play.frame)>NSMinY(play.frame));
        assert(bar.live && selector.selectedSegment==liveMode && bar.sampleIndex==0);
        assert(spark.hidden && speaker.hidden && peak.hidden && next.enabled);
        assert(bar.vectors && bar.gas && current==0);
        [bar toggle:nil];
        [bar tick:nil];
        assert(advance>0 && advance<=maxTickMs && current==0);
        ready=true;
        [bar tick:nil];
        [bar updateLive:cycle[1] done:NO];
        [bar pause];
        assert(bar.sampleIndex==1 && current==5 && bar.sample==cycle[1]);
        ruler.seek(0);
        assert(bar.reviewing && current==0 && !bar.playing);
        [bar updateLive:cycle[2] done:NO];
        assert(bar.reviewing && current==0);
        checkLayout(bar);
        [bar play];
        assert(bar.reviewing && bar.playing);
        [bar pause];
        assert(bar.reviewing && !bar.playing && current==0);
        [bar goToLatest];
        assert(!bar.reviewing && current==10 && !bar.playing);
        ruler.seek(5);
        assert(bar.reviewing && current==5);
        [bar goToLatest];
        [next performClick:nil];
        assert(advance==0 && current==10);
        [bar updateLive:cycle.lastObject done:YES];
        assert(current==30 && !next.enabled);
        ruler.seek(5);
        assert(bar.reviewing && current==5 && next.enabled);
        [bar goToLatest];
        assert(!bar.reviewing && current==30 && !next.enabled);
        [bar toggle:nil];
        assert(restart);
        [bar loadMotion:@{field::live:@YES,field::scale:@1,field::samples:@[cycle.firstObject]}];
        assert(bar.playing && current==0);
        [bar pause];
        [bar updateLive:@{field::ms:@(secondsMs)} done:NO];
        assert([clock.stringValue isEqual:secondsReading]);
        [bar updateLive:@{field::ms:@(minuteMs)} done:NO];
        assert([clock.stringValue isEqual:minuteReading]);
        [bar updateLive:@{field::ms:@(rolloverMs)} done:NO];
        assert([clock.stringValue isEqual:rolloverReading]);
        ruler.seek(0);
        [bar play];
        [bar clearHistory];
        assert(!bar.reviewing && !bar.playing && current==rolloverMs);
        // A late worker reply must neither move the playhead nor truncate
        // history before the restore is accepted. Rejection keeps all poses.
        __block NSNumber *requested=nil;
        bar.resumeHere=^(NSNumber *checkpoint){ requested=checkpoint; };
        NSDictionary *initial=@{field::live:@YES,field::scale:@1,field::audioHz:@(viewer::audio::sampleRate),
            field::samples:@[cycle.firstObject]};
        [bar loadMotion:initial controls:nil checkpoint:ticket(1)];
        [bar updateLive:cycle[1] done:NO checkpoint:ticket(2)];
        [bar updateLive:cycle[2] done:NO checkpoint:ticket(3)];
        ruler.seek(6);
        assert([bar.selectedCheckpoint isEqual:@2] && current==5);
        checkLayout(bar);
        assert([[bar beginRestorePlaying:NO] isEqual:@2]);
        [bar updateLive:cycle[3] done:NO checkpoint:ticket(4)];
        ruler.seek(0);
        assert(bar.restoring && current==5 && !bar.playing);
        [bar finishRestore:nil];
        assert(bar.reviewing && !bar.restoring && current==5);
        RunDetails *details=[bar valueForKey:@"details"];
        NSButton *compare=[details valueForKey:@"compare"];
        assert(compare.hidden);
        [bar goToLatest];
        assert(current==15);
        ruler.seek(5);
        NSButton *branch=[bar valueForKey:@"branch"];
        [branch performClick:nil];
        assert([requested isEqual:@2] && bar.restoring);
        [bar finishRestore:requested];
        assert(bar.playing && !bar.reviewing && current==5);
        assert(!compare.hidden && compare.state==NSControlStateValueOn);
        NSArray *reference=[details valueForKey:@"reference"];
        assert(([[reference valueForKey:field::ms] isEqual:@[@5,@10,@15]]));
        assert(!reference.lastObject[field::checkpoint]);
        [bar pause];
        [bar updateLive:cycle[2] done:NO checkpoint:ticket(5,2)];
        ruler.seek(0);
        assert(current==5 && [bar.selectedCheckpoint isEqual:@2]);
        [bar beginRestorePlaying:NO];
        [bar finishRestore:@2];
        assert(!bar.reviewing && !bar.playing && current==5);
        [bar goToLatest];
        assert(current==5);
        NSButton *info=[bar valueForKey:@"info"];
        NSDictionary *drive=@{field::key:forceInput,field::value:@45,field::live:@YES};
        [bar loadMotion:initial controls:@[drive] checkpoint:ticket(1)];
        assert(compare.hidden && ![details valueForKey:@"reference"]);
        NSDictionary *changed=@{field::checkpointID:@2,field::oldest:@1,field::inputs:@{forceInput:@15}};
        [bar updateLive:cycle[1] done:NO checkpoint:changed];
        [bar updateLive:cycle[2] done:NO checkpoint:ticket(3)];
        [info performClick:nil];
        checkLayout(bar);
        assert(!details.hidden && details.changes.count==2);
        [[bar valueForKey:@"earlierEdit"] performClick:nil];
        assert(current==5 && bar.reviewing);
        [[bar valueForKey:@"laterEdit"] performClick:nil];
        assert(current==10 && !bar.reviewing);
        [info performClick:nil];
        assert(details.hidden && current==10);
        checkLayout(bar);
        [speed selectItemAtIndex:[speed indexOfItemWithRepresentedObject:@(inspectionRate)]];
        [bar play];
        [bar tick:nil];
        assert(advance>0 && advance<=maxTickMs*inspectionRate);
        [bar pause];
        [bar loadMotion:@{field::live:@YES,field::scale:@(slowRate),field::audioHz:@(viewer::audio::sampleRate),
                          field::samples:@[cycle.firstObject]}];
        checkLayout(bar);
        assert(!speaker.hidden && speaker.image && !speaker.title.length && speaker.accessibilityLabel.length);
        // Keep synthetic tones off the audio device while testing the
        // spectrogram, then explicitly enable sound after reviewing history.
        assert([speaker.toolTip isEqual:viewer::transport::muteSound]);
        [speaker performClick:nil];
        assert([speaker.toolTip isEqual:viewer::transport::enableSound]);
        NSButton *analyser=nil;
        SpectrumView *spectrum=nil;
        for (NSView *view in bar.subviews)
            if ([view isKindOfClass:NSButton.class] && [(NSButton *)view action]==@selector(toggleSpectrum:)) analyser=(NSButton *)view;
        for (NSView *view in canvas.subviews)
            if ([view isKindOfClass:SpectrumView.class]) spectrum=(SpectrumView *)view;
        assert(analyser && !analyser.hidden && spectrum && spectrum.hidden);
        assert(analyser.image && !analyser.title.length && analyser.accessibilityLabel.length);
        assert(NSEqualSizes(analyser.frame.size,speaker.frame.size));
        [bar toggle:nil];
        [bar tick:nil];
        assert(audioRate==slowRate);
        [analyser performClick:nil];
        [bar tick:nil];
        assert(!spectrum.hidden && audioRate==slowRate);
        const auto pcm=tone(toneHz);
        NSData *toneData=[NSData dataWithBytes:pcm.data() length:pcm.size()*sizeof(float)];
        const auto encoded=[toneData base64EncodedStringWithOptions:0];
        [bar updateLive:@{field::ms:@1,field::audioStart:@0,field::audioEnd:@0.5,field::audioPCM:encoded} done:NO];
        assert(std::abs(spectrum.peakHz-toneHz)<viewer::audio::binHz);
        [info performClick:nil];
        assert(!details.hidden && !spectrum.hidden && !NSIntersectsRect(bar.frame,spectrum.frame));
        for (auto size:{NSMakeSize(1440,840),NSMakeSize(636,560),NSMakeSize(800,600)}) {
            [canvas setFrameSize:size];
            assert(NSContainsRect(canvas.bounds,spectrum.frame) && !NSIntersectsRect(bar.frame,spectrum.frame));
        }
        [bar updateLive:@{field::ms:@1,field::audioStart:@0.5,field::audioEnd:@1,field::audioPCM:encoded} done:NO];
        ruler.seek(0);
        assert(bar.reviewing && !bar.playing && speaker.enabled && analyser.enabled && !spectrum.hidden);
        assert(std::abs(spectrum.peakHz-toneHz)<viewer::audio::binHz);
        [bar play];
        assert(bar.reviewing && bar.playing && !details.hidden && !spectrum.hidden);
        [bar pause];
        [analyser performClick:nil];
        assert(!details.hidden && spectrum.hidden);
        [analyser performClick:nil];
        [info performClick:nil];
        assert(details.hidden && !spectrum.hidden);
        spectrum.seek(1);
        assert(!bar.reviewing && current==1);
        [analyser performClick:nil];
        [bar play];
        [bar tick:nil];
        assert(spectrum.hidden && audioRate==slowRate);
        [speaker performClick:nil];
        [bar tick:nil];
        assert(audioRate==slowRate && [speaker.toolTip isEqual:viewer::transport::muteSound]);
        [next performClick:nil];
        assert(advance==0 && audioRate==0);
        [bar toggle:nil];
        [bar tick:nil];
        assert(audioRate==slowRate);
        [speaker performClick:nil];
        [bar tick:nil];
        assert(audioRate==slowRate && [speaker.toolTip isEqual:viewer::transport::enableSound]);
        [speed selectItemAtIndex:0];
        [bar loadMotion:engine];
        [bar updateLive:cycle.lastObject done:NO];
        checkLayout(bar);
        assert(!bar.live && current==0 && !ruler.loadAxis && !ruler.hidden && !speaker.hidden);
        [analyser performClick:nil];
        assert(!spectrum.hidden && spectrum.peakHz==0);
        assert(spectrum.seek && !bar.playing && !ruler.hidden);
        assert([speaker.toolTip isEqual:viewer::transport::enableSound] && !bar.playing);
        spectrum.seek(seekMs);
        assert(current==10 && [ruler.accessibilityValue doubleValue]==seekMs && !bar.playing);
        [bar play];
        [bar play];
        assert(bar.playing && current==10);
        spectrum.seek(seekBackMs);
        assert(bar.playing && current==5 && [ruler.accessibilityValue doubleValue]==seekBackMs);
        spectrum.seek(clipEndMs);
        assert(!bar.playing && bar.sampleIndex==4);
        [bar play];
        assert(bar.playing && current==0);
        ruler.seek(seekMs);
        assert(!bar.playing && current==10 && [ruler.accessibilityValue doubleValue]==seekMs);
        assert([speed.selectedItem.representedObject isEqual:@(slowRate)]);
        [bar load:nil];
        assert(selector.hidden);
        assert(spectrum.hidden);
        assert([speed.selectedItem.representedObject isEqual:@1]);
        std::puts(testSummary);
    }
}
