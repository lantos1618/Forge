#pragma once
#import <Cocoa/Cocoa.h>
#import "PlaybackRuler.h"
#import "RatePicker.h"
#include <algorithm>
#include <cmath>
#include <memory>

// Shared bottom strip for solver sessions, static studies and recordings.
// Accessory controls may vary, but the clock, rate and transport stay put.
namespace viewer::transport {
inline constexpr CGFloat width=604, height=40, inset=16, buttonSize=28, buttonInset=(height-buttonSize)/2, corner=9;
inline constexpr CGFloat trackY=10, trackHeight=20, clockX=422, clockWidth=92, speedX=517, speedWidth=81;
inline constexpr CGFloat trackGap=4, rulerHeight=36, rateHeight=26, rateY=(height-rateHeight)/2;
inline constexpr CGFloat rulerButtonY=height+(rulerHeight-buttonSize)/2;
inline constexpr CGFloat infoLeft=buttonInset, infoOffset=infoLeft+buttonSize;
inline constexpr CGFloat minStatusWidth=48;
inline NSString *const playKey=@" ";
inline constexpr CGFloat symbolSize=13, fontSize=12, clockHeight=17, readoutY=11;
inline constexpr NSTimeInterval msPerSecond=1000;
inline constexpr long long secondsPerMinute=60, hundredthsPerSecond=100;
inline NSString *const iconOnly=@"";
inline NSString *const msFormat=@"%.4g ms", *const secondsFormat=@"%.3f s", *const minutesFormat=@"%lld:%02lld.%02lld";
inline NSString *const prevIcon=@"backward.frame.fill", *const nextIcon=@"forward.frame.fill";
inline NSString *const playIcon=@"play.fill", *const pauseIcon=@"pause.fill";
inline NSString *const resetRunIcon=@"arrow.counterclockwise", *const resetRunKey=@"r";
inline NSString *const detailsIcon=@"info.circle";
inline NSString *const resetRunTip=@"Reset simulation   R", *const rewindTip=@"Reset playback   R";
inline NSString *const resetLoadTip=@"Reset load sweep   R";
inline NSString *const previous=@"Previous sample   ←", *const next=@"Next sample   →";
inline NSString *const play=@"Play motion   Space", *const pauseTip=@"Pause motion   Space";
inline NSString *const historyPlay=@"Review saved frames   Space", *const review=@"History · paused", *const replay=@"History · playing";
inline NSString *const latestIcon=@"forward.end.fill", *const latestTip=@"Return to the latest solved sample";
inline NSString *const idle=@"Paused", *const running=@"Solving…", *const completed=@"Finished", *const actualFormat=@"Actual %.3g× real time";
inline NSString *const liveLabel=@"Live", *const bakedLabel=@"Baked", *const chooseMode=@"Run mode";
inline NSString *const modeTip=@"Live solves as you play. Baked replays a recorded timeline.";
inline NSString *const speed=@"Playback speed", *const liveSpeed=@"Target simulation speed. Actual speed depends on solver throughput";
inline NSString *const audioIcon=@"speaker.wave.2.fill", *const mutedIcon=@"speaker.slash.fill", *const spectrumIcon=@"waveform";
inline NSString *const spectrumTip=@"Show spectrogram and spectrum. Works while muted.";
inline NSString *const enableSound=@"Enable sound during playback", *const muteSound=@"Mute sound";
inline constexpr CGFloat audioSpeedWidth=48;
inline constexpr CGFloat activeTint=0.16, idleTint=0.06, audioCorner=6;
inline NSString *const physicalRateTitle=@"1×", *const physicalRateIcon=@"ear";
inline NSString *const matchAudioSpeed=@"Match audio to motion speed", *const playOriginalSpeed=@"Play audio at 1×";
inline NSString *const physicalRateOn=@"Audio at 1×. Live sound arrives in bursts as it is solved. Click to follow motion speed.";
inline NSString *const physicalRateOff=@"Audio follows motion. Click to hear sound at 1× while keeping the same simulation speed.";
inline NSString *const velocitySpectrumTip=@"Show velocity spectrum in physical time";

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
inline void setPhysicalAudio(NSButton *button,BOOL physical) {
    button.state=physical ? NSControlStateValueOn : NSControlStateValueOff;
    button.contentTintColor=physical ? NSColor.systemTealColor : NSColor.secondaryLabelColor;
    button.layer.backgroundColor=[(physical ? NSColor.systemTealColor : NSColor.whiteColor)
        colorWithAlphaComponent:physical ? activeTint : idleTint].CGColor;
    button.toolTip=button.accessibilityLabel=physical ? physicalRateOn : physicalRateOff;
}
inline NSButton *audioSpeedButton(NSView *parent,id target,SEL action) {
    auto toggle=button(parent,target,physicalRateIcon,physicalRateOff,action);
    toggle.title=physicalRateTitle;
    toggle.imagePosition=NSImageLeft;
    toggle.imageHugsTitle=YES;
    toggle.wantsLayer=YES;
    toggle.layer.cornerRadius=audioCorner;
    [toggle setButtonType:NSButtonTypePushOnPushOff];
    [toggle setFrameSize:NSMakeSize(audioSpeedWidth,buttonSize)];
    setPhysicalAudio(toggle,NO);
    return toggle;
}
inline NSRect rateFrame() { return NSMakeRect(speedX,rateY,speedWidth,rateHeight); }
inline NSRect clockFrame() { return NSMakeRect(clockX,readoutY,clockWidth,clockHeight); }
inline NSRect statusFrame(CGFloat left,CGFloat right=clockX) {
    return NSMakeRect(left,readoutY,std::max<CGFloat>(0,right-left-trackGap),clockHeight);
}

// The host owns control creation, order, keyboard stepping and accessibility.
// Players implement commands against their own solver or saved frames.
struct Controls {
    NSSegmentedControl *mode;
    NSButton *back,*toggle,*forward,*latest,*reset;
    NSTextField *position,*status;
    RatePicker *rate;
    PlaybackRuler *ruler;
    // Reserve room for optional history actions without moving the transport
    // or changing the ruler under the pointer as a seek begins.
    CGFloat statusLeft=0;
    Controls(NSView *panel,id target,SEL changeMode,SEL step,SEL playPause,SEL goLatest,SEL rateChanged,SEL resetRun) {
        mode=[NSSegmentedControl segmentedControlWithLabels:@[liveLabel,bakedLabel]
            trackingMode:NSSegmentSwitchTrackingSelectOne target:target action:changeMode];
        mode.segmentDistribution=NSSegmentDistributionFillEqually;
        mode.accessibilityLabel=chooseMode;
        mode.toolTip=modeTip;
        reset=button(panel,target,resetRunIcon,resetRunTip,resetRun);
        toggle=button(panel,target,playIcon,play,playPause);
        back=button(panel,target,prevIcon,previous,step);
        forward=button(panel,target,nextIcon,next,step);
        [toggle setFrameOrigin:NSMakePoint(NSMaxX(reset.frame),buttonInset)];
        [back setFrameOrigin:NSMakePoint(NSMaxX(toggle.frame),buttonInset)];
        [forward setFrameOrigin:NSMakePoint(NSMaxX(back.frame),buttonInset)];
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
        ruler=[[PlaybackRuler alloc] initWithFrame:NSMakeRect(buttonInset,height,width-buttonInset,rulerHeight)];
        __weak NSButton *before=back,*after=forward;
        ruler.stepSample=^BOOL(BOOL advance) {
            NSButton *control=advance ? after : before;
            if (!control.enabled || control.hiddenOrHasHiddenAncestor) return NO;
            return [control sendAction:control.action to:control.target];
        };
        [panel addSubview:ruler];
        layout(@[]);
    }

    // Host-owned slots. Optional actions cannot replace, rearrange or hide
    // Reset, Play, Previous, Next, the ruler, time readout or speed control.
    void layout(NSArray<NSButton *> *extras, NSButton *branch=nil) {
        CGFloat x=NSMaxX(forward.frame)+trackGap;
        for (NSButton *extra in extras) {
            if (extra.hidden) continue;
            [extra setFrameOrigin:NSMakePoint(x,(height-NSHeight(extra.frame))/2)];
            x=NSMaxX(extra.frame);
        }
        statusLeft=x+trackGap;
        layoutHistory(branch);
    }
    void layoutHistory(NSButton *branch=nil) {
        CGFloat right=latest.hidden ? clockX : NSMinX(latest.frame);
        if (branch && !branch.hidden) {
            right-=NSWidth(branch.frame);
            [branch setFrameOrigin:NSMakePoint(right,buttonInset)];
        }
        NSRect frame=statusFrame(statusLeft,right);
        status.hidden=NSWidth(frame)<minStatusWidth;
        if (!NSEqualRects(frame,status.frame)) status.frame=frame;
    }
    void layoutRuler(CGFloat left, NSArray<NSButton *> *events) {
        CGFloat right=width;
        for (NSButton *event in events.reverseObjectEnumerator) {
            if (event.hidden) continue;
            if (right==width) right-=buttonInset;
            right-=NSWidth(event.frame);
            [event setFrameOrigin:NSMakePoint(right,height+(rulerHeight-NSHeight(event.frame))/2)];
        }
        ruler.frame=NSMakeRect(left,height,right-left,rulerHeight);
    }
    NSButton *detailsButton(NSString *title,SEL action) {
        auto info=button(ruler.superview,toggle.target,detailsIcon,title,action);
        [info setFrameOrigin:NSMakePoint(infoLeft,rulerButtonY)];
        return info;
    }
    void setPlaying(BOOL playing, NSString *label=nil) {
        NSString *hint=label ?: (playing ? pauseTip : play);
        toggle.image=symbol(playing ? pauseIcon : playIcon,hint);
        toggle.toolTip=toggle.accessibilityLabel=hint;
    }
    BOOL handleKey(NSEvent *event) {
        NSString *key=event.charactersIgnoringModifiers.lowercaseString;
        NSButton *command=nil;
        if ([key isEqual:resetRunKey]) command=reset;
        else if ([key isEqual:playKey]) command=toggle;
        else if (key.length==1 && [key characterAtIndex:0]==NSLeftArrowFunctionKey) command=back;
        else if (key.length==1 && [key characterAtIndex:0]==NSRightArrowFunctionKey) command=forward;
        if (!command || command.hiddenOrHasHiddenAncestor) return NO;
        if (command.enabled) [command sendAction:command.action to:command.target];
        return YES;
    }
};
}
