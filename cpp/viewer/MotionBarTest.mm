#import "MotionBar.h"
#import "Schema.h"
#include <cassert>
#include <cstdio>

// Exercise the view's state transitions in memory, without a window or the
// user's live document. A plateau in the peak must jump to its first sample.
@interface MotionBar (Testing)
- (void)jump:(id)sender;
- (void)toggle:(id)sender;
- (void)scrub:(id)sender;
@end

int main() {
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
        std::puts("Motion bar passed: final pose, peak, scrub, replay and unload");
    }
}
