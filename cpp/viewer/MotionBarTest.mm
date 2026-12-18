#import "MotionBar.h"
#import "SpectrumView.h"
#include "Spectrogram.hpp"
#import "Schema.h"
#include "AirPlayback.hpp"
#include "LiveAudio.hpp"
#include <cmath>
#include <cassert>
#include <cstdio>

namespace {
NSString *const sparkTitle=@"Jump to next spark", *const hideVectors=@"Hide velocity vectors", *const hideGas=@"Hide chamber pressure";
NSString *const peakTitle=@"First sample at peak cylinder pressure", *const fullLoad=@"100 N";
NSString *const audioTitle=@"Play recorded signal once at 1× physical speed";
NSString *const liveSoundTitle=@"Sound", *const muteTitle=@"Mute live exhaust sound";
NSString *const spectrumTitle=@"Spectrogram";
constexpr double toneHz=192,highToneHz=3400, toneLevel=0.1;
constexpr auto testWindow=viewer::audio::windowSamples;
constexpr double slowRate=0.05;
NSString *const nextTitle=@"Next sample   →", *const clockStart=@"0 ms";
NSString *const bakedLabel=@"Baked", *const liveLabel=@"Live", *const playTitle=@"Play motion   Space";
NSString *const editedLoad=@"237 N";
constexpr NSInteger liveMode=0, bakedMode=1, loadIndex=0, modeIndex=1;
constexpr double loadStartN=100, loadLimitN=600, draggedN=236.75, solvedN=237;
NSString *const secondsReading=@"16.650 s", *const minuteReading=@"1:08.40", *const rolloverReading=@"2:00.00";
constexpr double secondsMs=16650, minuteMs=68400, rolloverMs=119999;
// 16 silent 16-bit samples at 48 kHz. Verify decoding without playing audio.
NSString *const silentWAV=@"UklGRkQAAABXQVZFZm10IBAAAAABAAEAgLsAAAB3AQACABAAZGF0YSAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA==";
constexpr double maxTickMs=1000.0/30;
NSArray *armControls(NSInteger mode, double load) {
    // Reversed order makes this exercise key lookup rather than fixed indices.
    return @[@{field::key:field::load,field::min:@0,field::max:@(loadLimitN),field::value:@(load)},
             @{field::key:field::runMode,field::options:@[liveLabel,bakedLabel],field::value:@(mode)}];
}
void checkLayout(MotionBar *bar) {
    for (NSView *view in bar.subviews) {
        if (view.hidden) continue;
        assert(NSContainsRect(bar.bounds,view.frame));
        for (NSView *other in bar.subviews)
            if (view!=other && !other.hidden) assert(!NSIntersectsRect(view.frame,other.frame));
    }
}
}

// Exercise the view's state transitions in memory, without a window or the
// user's live document. A plateau in the peak must jump to its first sample.
@interface MotionBar (Testing)
- (void)jump:(id)sender;
- (void)toggle:(id)sender;
- (void)scrub:(id)sender;
- (void)tick:(id)sender;
@end

// Drive the same playback clock as Interaction with synthetic worker costs.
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

static std::vector<float> tone(double hz) {
    std::vector<float> pcm(testWindow);
    for (size_t i=0;i<pcm.size();++i)
        pcm[i]=toneLevel*std::sin(2*std::numbers::pi*hz*i/viewer::audio::sampleRate);
    return pcm;
}

static void checkSpectrum() {
    using namespace viewer::audio;
    auto fft=std::make_unique<Spectrum>();
    auto low=tone(toneHz);
    const auto fragment=std::span(low).first(updateSamples-1);
    assert(!fft->push(fragment));
    assert(fft->push(std::span(low).subspan(fragment.size())));
    assert(std::abs(fft->peakHz-toneHz)<binHz);
    const auto column=std::lround(position(toneHz,Band::Detail)*(columns-1));
    assert(fft->detail[column]>-3 && fft->detail[column]<0);
    // A full window of new audio replaces all old peaks, even at wrap.
    fft->push(fragment);
    fft->push(tone(highToneHz));
    assert(std::abs(fft->peakHz-highToneHz)<binHz);
    assert(fft->detail[column]==floorDB);
    fft->push(std::vector<float>(testWindow));
    assert(fft->peakHz==0);
    fft->reset();
    assert(!fft->count);

    // Inspect levels, time order and the rolling window after wraparound.
    constexpr size_t lowRow=47, upperRow=103;
    constexpr double referenceDB=-20, dbTolerance=1;
    auto history=std::make_unique<Spectrogram>();
    const auto high=tone(Spectrogram::frequency(upperRow,Band::Detail));
    const auto mid=tone(Spectrogram::frequency(lowRow,Band::Detail));
    auto level=[&](size_t x,size_t y){ return history->at(x,y,Band::Detail); };
    auto strong=[&](size_t x,size_t y){ return std::abs(level(x,y)-referenceDB)<dbTolerance; };
    assert(!history->push(std::span(low).first(halfLength-1)));
    history->reset();
    for (size_t n=0;n<=columns*hop/testWindow;++n) history->push(mid);
    assert(history->size()==columns && strong(0,lowRow) && strong(columns-1,lowRow));
    history->push(high);
    assert(strong(0,lowRow) && strong(columns-1,upperRow));
    assert(level(columns-1,lowRow)<floorDB);
    auto clip=mid;
    clip.insert(clip.end(),high.begin(),high.end());
    history->bake(clip);
    assert(strong(columns/4,lowRow) && strong(3*columns/4,upperRow));
    assert(level(columns/4,upperRow)<floorDB && level(3*columns/4,lowRow)<floorDB);
    constexpr size_t trebleRow=112;
    history->push(tone(Spectrogram::frequency(trebleRow,Band::Wide)));
    assert(std::abs(history->at(columns-1,trebleRow,Band::Wide)-referenceDB)<dbTolerance);
    history->reset();
    assert(!history->size() && level(columns-1,upperRow)==quietDB);
}

int main() {
    checkSpectrum();
    checkAirPlayback();
    checkAudioQueue();
    @autoreleasepool {
        [NSApplication sharedApplication];
        auto canvas=[[NSView alloc] initWithFrame:NSMakeRect(0,0,800,600)];
        auto bar=[[MotionBar alloc] initInCanvas:canvas];
        __block NSInteger current=-1;
        bar.seek=^(NSDictionary *sample) { current=[sample[field::ms] integerValue]; };
        [bar load:nil];
        assert(bar.hidden && bar.sampleIndex==NSNotFound && !bar.sample);
        [bar load:@[@{field::ms:@0,field::peak:@0},@{field::ms:@1,field::peak:@2},
                    @{field::ms:@2,field::peak:@8},@{field::ms:@4,field::peak:@8}]];
        assert(!bar.hidden && bar.sampleIndex==3 && current==4);
        [bar jump:nil];
        assert(bar.sampleIndex==2 && current==2);
        for (NSView *view in bar.subviews) if ([view isKindOfClass:NSSlider.class]) {
            NSSlider *slider=(NSSlider *)view;
            slider.doubleValue=0.9;
            [bar scrub:slider];
            assert(bar.sampleIndex==1 && current==1);
            slider.doubleValue=slider.maxValue;
            [bar scrub:slider];
        }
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
        NSTextField *clock=nil, *mode=nil;
        NSSegmentedControl *selector=nil;
        NSSlider *track=nil;
        NSPopUpButton *speed=nil;
        for (NSView *view in bar.subviews) {
            if ([view isKindOfClass:NSTextField.class]) {
                NSTextField *label=(NSTextField *)view;
                if ([label.stringValue isEqual:clockStart]) clock=label;
                if ([label.stringValue isEqual:bakedLabel]) mode=label;
            }
            if ([view isKindOfClass:NSSegmentedControl.class]) selector=(NSSegmentedControl *)view;
            if ([view isKindOfClass:NSSlider.class]) track=(NSSlider *)view;
            if ([view isKindOfClass:NSPopUpButton.class]) speed=(NSPopUpButton *)view;
            if ([view.toolTip isEqual:sparkTitle]) spark=(NSButton *)view;
            if ([view.toolTip isEqual:hideVectors]) vectors=(NSButton *)view;
            if ([view.toolTip isEqual:peakTitle]) peak=(NSButton *)view;
            if ([view.toolTip isEqual:nextTitle]) next=(NSButton *)view;
            if ([view.toolTip isEqual:playTitle]) play=(NSButton *)view;
            if ([view.toolTip isEqual:audioTitle]) speaker=(NSButton *)view;
            if ([view.toolTip isEqual:hideGas]) gas=(NSButton *)view;
        }
        assert(spark.image && spark.enabled && vectors.image && bar.vectors && peak.image);
        assert(speaker.image && !speaker.hidden && !bar.live && mode && track && next && play);
        assert(selector.hidden && !mode.hidden);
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
        [speed selectItemAtIndex:0];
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
        [bar loadMotion:@{field::scale:@1,field::samples:@[
            @{field::load:@0,field::stress:@0},@{field::load:@100,field::stress:@5}]}];
        checkLayout(bar);
        assert(bar.sampleIndex==1 && [clock.stringValue isEqual:fullLoad] && speed.hidden);
        [bar toggle:nil];
        assert(bar.sampleIndex==1);
        // Live static analysis edits the force, then waits for a solved
        // sample before updating its readout. Baked scrubs only the sweep.
        __block NSInteger editIndex=NSNotFound;
        __block double editValue=0;
        bar.edit=^(NSInteger index,double value) { editIndex=index; editValue=value; };
        auto arm=[&](double load) {
            return @{field::live:@YES,field::scale:@1,
                     field::samples:@[@{field::ms:@0,field::load:@(load),field::stress:@1}]};
        };
        [bar loadMotion:arm(loadStartN) controls:armControls(liveMode,loadStartN)];
        checkLayout(bar);
        assert(bar.live && bar.sampleIndex==0 && play.hidden && next.hidden && speed.hidden);
        assert(mode.hidden && !selector.hidden && selector.selectedSegment==liveMode);
        assert([[selector labelForSegment:liveMode] isEqual:liveLabel]);
        assert([[selector labelForSegment:bakedMode] isEqual:bakedLabel]);
        assert(!track.hidden && track.minValue==0 && track.maxValue==loadLimitN && track.doubleValue==loadStartN);
        track.doubleValue=draggedN;
        [track sendAction:track.action to:track.target];
        assert(editIndex==loadIndex && editValue==solvedN && [clock.stringValue isEqual:fullLoad]);
        [bar loadMotion:arm(solvedN) controls:armControls(liveMode,solvedN)];
        assert(track.doubleValue==solvedN && [clock.stringValue isEqual:editedLoad]);
        selector.selectedSegment=bakedMode;
        [selector sendAction:selector.action to:selector.target];
        assert(editIndex==modeIndex && editValue==bakedMode);
        [bar loadMotion:@{field::scale:@1,field::samples:@[
            @{field::load:@0,field::stress:@0},@{field::load:@(solvedN),field::stress:@1}]}
            controls:armControls(bakedMode,solvedN)];
        checkLayout(bar);
        assert(!bar.live && !selector.hidden && selector.selectedSegment==bakedMode);
        assert(!track.hidden && track.maxValue==1 && bar.sampleIndex==1);
        editIndex=NSNotFound;
        track.doubleValue=0;
        [track sendAction:track.action to:track.target];
        assert(bar.sampleIndex==0 && editIndex==NSNotFound);
        selector.selectedSegment=liveMode;
        [selector sendAction:selector.action to:selector.target];
        assert(editIndex==modeIndex && editValue==liveMode);
        [bar loadMotion:engine];
        checkLayout(bar);
        assert(selector.hidden && !mode.hidden && [mode.stringValue isEqual:bakedLabel]);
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
        assert(bar.live && [mode.stringValue isEqual:liveLabel] && bar.sampleIndex==0);
        assert(spark.hidden && speaker.hidden && peak.hidden && track.hidden && next.enabled);
        assert(bar.vectors && bar.gas && current==0);
        [bar toggle:nil];
        [bar tick:nil];
        assert(advance>0 && advance<=maxTickMs && current==0);
        ready=true;
        [bar tick:nil];
        [bar updateLive:cycle[1] done:NO];
        [bar pause];
        assert(bar.sampleIndex==0 && current==5 && bar.sample==cycle[1]);
        [next performClick:nil];
        assert(advance==0 && current==5);
        [bar updateLive:cycle.lastObject done:YES];
        assert(current==30 && !next.enabled);
        [bar toggle:nil];
        assert(restart);
        [bar loadMotion:@{field::live:@YES,field::scale:@1,field::samples:@[cycle.firstObject]}];
        [bar updateLive:@{field::ms:@(secondsMs)} done:NO];
        assert([clock.stringValue isEqual:secondsReading]);
        [bar updateLive:@{field::ms:@(minuteMs)} done:NO];
        assert([clock.stringValue isEqual:minuteReading]);
        [bar updateLive:@{field::ms:@(rolloverMs)} done:NO];
        assert([clock.stringValue isEqual:rolloverReading]);
        [bar loadMotion:@{field::live:@YES,field::scale:@(slowRate),field::audioHz:@(viewer::audio::sampleRate),
                          field::samples:@[cycle.firstObject]}];
        checkLayout(bar);
        assert(!speaker.hidden && [speaker.title isEqual:liveSoundTitle]);
        NSButton *analyser=nil;
        SpectrumView *spectrum=nil;
        for (NSView *view in bar.subviews)
            if ([view isKindOfClass:NSButton.class] && [[(NSButton *)view title] isEqual:spectrumTitle]) analyser=(NSButton *)view;
        for (NSView *view in canvas.subviews)
            if ([view isKindOfClass:SpectrumView.class]) spectrum=(SpectrumView *)view;
        assert(analyser && !analyser.hidden && spectrum && spectrum.hidden);
        [bar toggle:nil];
        [bar tick:nil];
        assert(audioRate==0);
        [analyser performClick:nil];
        [bar tick:nil];
        assert(!spectrum.hidden && audioRate==slowRate);
        const auto pcm=tone(toneHz);
        NSData *toneData=[NSData dataWithBytes:pcm.data() length:pcm.size()*sizeof(float)];
        [bar updateLive:@{field::ms:@1,field::audioPCM:[toneData base64EncodedStringWithOptions:0]} done:NO];
        assert(std::abs(spectrum.peakHz-toneHz)<viewer::audio::binHz);
        [analyser performClick:nil];
        [bar tick:nil];
        assert(spectrum.hidden && audioRate==0);
        [speaker performClick:nil];
        [bar tick:nil];
        assert(audioRate==slowRate && [speaker.toolTip isEqual:muteTitle]);
        [next performClick:nil];
        assert(advance==0 && audioRate==0);
        [bar toggle:nil];
        [bar tick:nil];
        assert(audioRate==slowRate);
        [speaker performClick:nil];
        [bar tick:nil];
        assert(audioRate==0);
        [speed selectItemAtIndex:0];
        [bar loadMotion:engine];
        [bar updateLive:cycle.lastObject done:NO];
        checkLayout(bar);
        assert(!bar.live && current==0 && !track.hidden && !speaker.hidden);
        [analyser performClick:nil];
        assert(!spectrum.hidden && spectrum.peakHz==0);
        [bar load:nil];
        assert(spectrum.hidden);
        assert([speed.selectedItem.representedObject isEqual:@1]);
        std::puts("Motion bar passed for Live/Baked switching, live load edits, load sweep, spark, audio, vectors, pressure and adaptive air");
    }
}
