#pragma once
#import <Cocoa/Cocoa.h>
#import "PlaybackRuler.h"
#import "RatePicker.h"
#include <cmath>

// Shared bottom strip for solver sessions, static studies and recordings.
// Accessory controls may vary, but the clock, rate and transport stay put.
namespace viewer::transport {
inline constexpr CGFloat width=604, height=40, inset=16, buttonSize=28, buttonInset=(height-buttonSize)/2, corner=9;
inline constexpr CGFloat trackY=10, trackHeight=20, clockX=422, clockWidth=92, speedX=517, speedWidth=81;
inline constexpr CGFloat trackGap=4, rulerHeight=36, rateHeight=26, rateY=(height-rateHeight)/2;
inline constexpr CGFloat infoLeft=buttonInset, infoOffset=infoLeft+buttonSize;
inline constexpr CGFloat symbolSize=13, fontSize=12, clockHeight=17, readoutY=11;
inline constexpr NSTimeInterval msPerSecond=1000;
inline constexpr long long secondsPerMinute=60, hundredthsPerSecond=100;
inline NSString *const iconOnly=@"";
inline NSString *const msFormat=@"%.4g ms", *const secondsFormat=@"%.3f s", *const minutesFormat=@"%lld:%02lld.%02lld";
inline NSString *const prevIcon=@"backward.frame.fill", *const nextIcon=@"forward.frame.fill";
inline NSString *const playIcon=@"play.fill", *const pauseIcon=@"pause.fill";
inline NSString *const previous=@"Previous sample   ←", *const next=@"Next sample   →";
inline NSString *const play=@"Play motion   Space", *const pauseTip=@"Pause motion   Space";
inline NSString *const historyPlay=@"Review saved frames   Space", *const review=@"History · paused", *const replay=@"History · playing";
inline NSString *const latestIcon=@"forward.end.fill", *const latestTip=@"Return to the latest solved sample";
inline NSString *const idle=@"Paused", *const running=@"Solving…", *const completed=@"Finished", *const actualFormat=@"Actual %.3g× real time";
inline NSString *const liveLabel=@"Live", *const bakedLabel=@"Baked", *const chooseMode=@"Run mode";
inline NSString *const modeTip=@"Live solves as you play. Baked replays a recorded timeline.";
inline NSString *const speed=@"Playback speed", *const liveSpeed=@"Requested simulation speed";
inline NSString *const audioIcon=@"speaker.wave.2.fill", *const mutedIcon=@"speaker.slash.fill", *const spectrumIcon=@"waveform";
inline NSString *const spectrumTip=@"Show spectrogram and spectrum. Works while muted.";
inline NSString *const enableSound=@"Enable sound during playback", *const muteSound=@"Mute sound";

inline NSString *simulationTime(double ms) {
    if (ms<msPerSecond) return [NSString stringWithFormat:msFormat,ms];
    const double seconds=ms/msPerSecond;
    if (seconds<secondsPerMinute) return [NSString stringWithFormat:secondsFormat,seconds];
    const auto ticks=std::llround(seconds*hundredthsPerSecond);
    const auto whole=ticks/hundredthsPerSecond;
    return [NSString stringWithFormat:minutesFormat,whole/secondsPerMinute,whole%secondsPerMinute,ticks%hundredthsPerSecond];
}
inline NSImage *symbol(NSString *name,NSString *title) {
    auto image=[NSImage imageWithSystemSymbolName:name accessibilityDescription:title];
    return [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:symbolSize weight:NSFontWeightMedium]];
}
inline NSButton *button(NSView *parent,id target,NSString *icon,NSString *title,SEL action) {
    auto b=[NSButton buttonWithTitle:iconOnly target:target action:action];
    b.image=symbol(icon,title);
    b.imagePosition=NSImageOnly;
    b.frame=NSMakeRect(buttonInset,buttonInset,buttonSize,buttonSize);
    b.bordered=NO;
    b.toolTip=b.accessibilityLabel=title;
    b.refusesFirstResponder=YES;
    b.font=[NSFont systemFontOfSize:fontSize weight:NSFontWeightMedium];
    b.contentTintColor=NSColor.labelColor;
    [parent addSubview:b];
    return b;
}
inline NSRect rateFrame() { return NSMakeRect(speedX,rateY,speedWidth,rateHeight); }
inline NSRect clockFrame() { return NSMakeRect(clockX,readoutY,clockWidth,clockHeight); }
inline NSRect statusFrame(CGFloat left,CGFloat right=clockX) {
    return NSMakeRect(left,readoutY,right-left-trackGap,clockHeight);
}

// The host owns control creation, order, keyboard stepping and accessibility.
// Players implement commands against their own solver or saved frames.
struct Controls {
    NSSegmentedControl *mode;
    NSButton *back,*toggle,*forward,*latest;
    NSTextField *position,*status;
    RatePicker *rate;
    PlaybackRuler *ruler;
    Controls(NSView *panel,id target,SEL changeMode,SEL step,SEL playPause,SEL goLatest,SEL rateChanged) {
        mode=[NSSegmentedControl segmentedControlWithLabels:@[liveLabel,bakedLabel]
            trackingMode:NSSegmentSwitchTrackingSelectOne target:target action:changeMode];
        mode.segmentDistribution=NSSegmentDistributionFillEqually;
        mode.accessibilityLabel=chooseMode;
        mode.toolTip=modeTip;
        back=button(panel,target,prevIcon,previous,step);
        toggle=button(panel,target,playIcon,play,playPause);
        forward=button(panel,target,nextIcon,next,step);
        [toggle setFrameOrigin:NSMakePoint(NSMaxX(back.frame),buttonInset)];
        [forward setFrameOrigin:NSMakePoint(NSMaxX(toggle.frame),buttonInset)];
        latest=button(panel,target,latestIcon,latestTip,goLatest);
        [latest setFrameOrigin:NSMakePoint(clockX-buttonSize-trackGap,buttonInset)];
        latest.hidden=YES;
        latest.contentTintColor=toggle.contentTintColor=NSColor.systemTealColor;

        position=[NSTextField labelWithString:iconOnly];
        position.font=[NSFont monospacedDigitSystemFontOfSize:fontSize weight:NSFontWeightMedium];
        position.frame=clockFrame();
        status=[NSTextField labelWithString:idle];
        status.font=position.font;
        status.textColor=NSColor.secondaryLabelColor;
        status.alignment=position.alignment=NSTextAlignmentCenter;
        [panel addSubview:position];
        [panel addSubview:status];
        rate=[[RatePicker alloc] initWithFrame:rateFrame() pullsDown:NO];
        [rate loadPresets];
        rate.controlSize=NSControlSizeSmall;
        rate.toolTip=rate.accessibilityLabel=speed;
        rate.target=target;
        rate.action=rateChanged;
        [panel addSubview:rate];
        ruler=[[PlaybackRuler alloc] initWithFrame:NSMakeRect(0,height,width,rulerHeight)];
        __weak NSButton *before=back,*after=forward;
        ruler.stepSample=^BOOL(BOOL advance) {
            NSButton *control=advance ? after : before;
            if (!control.enabled || control.hiddenOrHasHiddenAncestor) return NO;
            return [control sendAction:control.action to:control.target];
        };
        [panel addSubview:ruler];
    }
};
}
