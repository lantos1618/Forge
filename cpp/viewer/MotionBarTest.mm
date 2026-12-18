#import "MotionBar.h"
#import "Schema.h"
#include "AirPlayback.hpp"
#include <cmath>
#include <cassert>
#include <cstdio>

// Exercise the view's state transitions in memory, without a window or the
// user's live document. A plateau in the peak must jump to its first sample.
@interface MotionBar (Testing)
- (void)jump:(id)sender;
- (void)toggle:(id)sender;
- (void)scrub:(id)sender;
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

int main() {
    checkAirPlayback();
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
        std::puts("Motion bar passed: final pose, peak, scrub, replay, unload and adaptive air playback");
    }
}
