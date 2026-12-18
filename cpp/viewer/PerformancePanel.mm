#import "PerformancePanel.h"
#import "Schema.h"
#import <QuartzCore/QuartzCore.h>
#include <cmath>
#include <deque>
#include <optional>

namespace {
constexpr CGFloat left=16, top=68, corner=9, pad=11, buttonSize=28, iconSize=12;
constexpr CGFloat width=276, compactWidth=242, height=90, row=19, baseline=7, labelHeight=16;
constexpr CGFloat titleWidth=48, labelWidth=71, fontSize=11, metricSize=12;
constexpr NSTimeInterval refreshInterval=0.25, windowSeconds=1, milliseconds=1000;
constexpr unsigned background=0x252b35, text=0xf0f3f7, muted=0xb4c1d2, liveTint=0x64d8c2, bakedTint=0x82c5ff;
NSString *const empty=@"", *const dash=@"—", *const live=@"Live", *const baked=@"Baked";
NSString *const title=@"Performance", *const render=@"Render", *const simulation=@"Simulation";
NSString *const playback=@"Playback", *const cached=@"Cached", *const msFormat=@"%.2f ms", *const fpsFormat=@"%.1f FPS";
NSString *const expand=@"Show performance", *const collapse=@"Collapse performance";
NSString *const showIcon=@"chart.bar.fill", *const hideIcon=@"chevron.up";
NSString *const renderTip=@"Average time between frames presented on screen and the corresponding frame rate.";
NSString *const simulationTip=@"Last computation time and new simulation results delivered in the past second. Cached results are excluded.";
NSString *const playbackTip=@"Playback displays recorded samples. A static bake reports the original solve time.";

NSColor *color(unsigned rgb) {
    return [NSColor colorWithSRGBRed:(rgb>>16)/255.0 green:((rgb>>8)&255)/255.0 blue:(rgb&255)/255.0 alpha:1];
}
NSString *msLabel(double ms) { return [NSString stringWithFormat:msFormat,ms]; }
NSString *fpsLabel(double fps) { return [NSString stringWithFormat:fpsFormat,fps]; }

struct Events {
    std::deque<double> times;
    void trim(double now) {
        while (!times.empty() && times.front()<=now-windowSeconds) times.pop_front();
    }
    void add(double seconds) {
        if (!std::isfinite(seconds) || seconds<=0 || (!times.empty() && seconds<=times.back())) return;
        trim(seconds);
        times.push_back(seconds);
    }
    double interval() const {
        return times.size()>1 ? (times.back()-times.front())/(times.size()-1) : 0;
    }
};
}

@implementation PerformancePanel {
    NSTextField *_mode,*_analysis,*_resolution,*_render,*_simulation;
    NSTextField *_frameTime,*_frameRate,*_solveTime,*_solveRate;
    NSButton *_fold;
    BOOL _collapsed,_live;
    Events _frames,_solves;
    std::optional<double> _pendingTime;
    NSTimer *_timer;
}

- (instancetype)initInCanvas:(NSView *)canvas {
    if (!(self=[super initWithFrame:NSZeroRect])) return nil;
    self.wantsLayer=YES;
    self.layer.backgroundColor=color(background).CGColor;
    self.layer.cornerRadius=corner;
    self.autoresizingMask=NSViewMinYMargin|NSViewMaxXMargin;
    self.hidden=YES;
    [canvas addSubview:self];
    auto label=[&](NSString *value,unsigned tint,BOOL number=NO) {
        NSTextField *field=[NSTextField labelWithString:value];
        field.font=number ? [NSFont monospacedDigitSystemFontOfSize:metricSize weight:NSFontWeightMedium]
                          : [NSFont systemFontOfSize:fontSize weight:NSFontWeightMedium];
        field.textColor=color(tint);
        field.lineBreakMode=NSLineBreakByTruncatingTail;
        if (number) field.alignment=NSTextAlignmentRight;
        [self addSubview:field];
        return field;
    };
    _mode=label(empty,liveTint);
    _mode.font=[NSFont systemFontOfSize:metricSize weight:NSFontWeightBold];
    _analysis=label(empty,text);
    _resolution=label(empty,muted);
    _render=label(render,muted);
    _simulation=label(simulation,muted);
    _render.toolTip=renderTip;
    _frameTime=label(dash,text,YES);
    _frameRate=label(dash,text,YES);
    _solveTime=label(dash,text,YES);
    _solveRate=label(dash,text,YES);
    _fold=[NSButton buttonWithTitle:empty target:self action:@selector(toggle:)];
    _fold.bordered=NO;
    _fold.refusesFirstResponder=YES;
    _fold.imagePosition=NSImageOnly;
    _fold.contentTintColor=color(muted);
    [self addSubview:_fold];
    return self;
}

- (void)arrange {
    const BOOL hasMesh=_resolution.stringValue.length>0;
    const CGFloat w=_collapsed ? buttonSize : (hasMesh ? width : compactWidth);
    const CGFloat h=_collapsed ? buttonSize : (hasMesh ? height : height-row);
    self.frame=NSMakeRect(left,NSHeight(self.superview.bounds)-top-h,w,h);
    for (NSView *child in self.subviews) child.hidden=_collapsed && child!=_fold;
    _fold.frame=NSMakeRect(w-buttonSize,h-buttonSize,buttonSize,buttonSize);
    _fold.toolTip=_collapsed ? expand : collapse;
    _fold.accessibilityLabel=_fold.toolTip;
    NSImage *image=[NSImage imageWithSystemSymbolName:_collapsed ? showIcon : hideIcon accessibilityDescription:_fold.toolTip];
    _fold.image=[image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:iconSize weight:NSFontWeightMedium]];
    if (_collapsed) return;
    const CGFloat titleY=h-baseline-labelHeight, metricWidth=(w-2*pad-labelWidth)/2;
    _mode.frame=NSMakeRect(pad,titleY,titleWidth,labelHeight);
    _analysis.frame=NSMakeRect(pad+titleWidth,titleY,w-pad-titleWidth-buttonSize,labelHeight);
    _resolution.hidden=!hasMesh;
    _resolution.frame=NSMakeRect(pad,titleY-row,w-2*pad,labelHeight);
    auto place=[&](NSTextField *name,NSTextField *time,NSTextField *rate,CGFloat y) {
        name.frame=NSMakeRect(pad,y,labelWidth,labelHeight);
        time.frame=NSMakeRect(pad+labelWidth,y,metricWidth,labelHeight);
        rate.frame=NSMakeRect(w-pad-metricWidth,y,metricWidth,labelHeight);
    };
    place(_render,_frameTime,_frameRate,baseline+row);
    place(_simulation,_solveTime,_solveRate,baseline);
}

- (void)stopTimer {
    [_timer invalidate];
    _timer=nil;
}

- (void)dealloc { [_timer invalidate]; }

- (void)refresh {
    const double now=CACurrentMediaTime();
    _frames.trim(now);
    _solves.trim(now);
    const double interval=_frames.interval();
    _frameTime.stringValue=interval ? msLabel(interval*milliseconds) : dash;
    _frameRate.stringValue=fpsLabel(interval ? 1/interval : 0);
    if (_pendingTime) {
        _solveTime.stringValue=msLabel(*_pendingTime);
        _pendingTime.reset();
    }
    _solveRate.stringValue=_live ? fpsLabel(_solves.times.size()/windowSeconds) : playback;
    if (_frames.times.empty() && _solves.times.empty()) [self stopTimer];
}

- (void)startTimer {
    if (_timer || _collapsed || self.hidden) return;
    __weak PerformancePanel *owner=self;
    _timer=[NSTimer timerWithTimeInterval:refreshInterval repeats:YES block:^(NSTimer *){ [owner refresh]; }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)toggle:(id)sender {
    _collapsed=!_collapsed;
    [self arrange];
    if (_collapsed) [self stopTimer];
    else { [self refresh]; [self startTimer]; }
}

- (void)loadMotion:(NSDictionary *)motion {
    NSDictionary *sample=[motion[field::samples] firstObject];
    const BOOL isLive=[motion[field::live] boolValue];
    NSString *analysis=sample[field::analysis] ?: title;
    if (!sample || isLive!=_live || ![analysis isEqual:_analysis.stringValue]) {
        _solves.times.clear();
        _pendingTime.reset();
        _solveTime.stringValue=dash;
    }
    self.hidden=!sample;
    if (!sample) {
        [self stopTimer];
        _frames.times.clear();
        return;
    }
    _live=isLive;
    _mode.stringValue=_live ? live : baked;
    _mode.textColor=color(_live ? liveTint : bakedTint);
    _analysis.stringValue=analysis;
    _resolution.stringValue=sample[field::resolution] ?: empty;
    _simulation.toolTip=_live ? simulationTip : playbackTip;
    [self arrange];
    if ([sample[field::cached] boolValue]) {
        if ([_solveTime.stringValue isEqual:dash]) _solveTime.stringValue=cached;
    } else if (NSNumber *elapsed=sample[field::solveMs]) {
        if (_live) [self solvedIn:elapsed.doubleValue];
        else _solveTime.stringValue=msLabel(elapsed.doubleValue);
    }
    [self refresh];
}

- (void)framePresented:(double)atSeconds {
    if (self.hidden) return;
    _frames.add(atSeconds);
    [self startTimer];
}

- (void)solvedIn:(double)ms {
    if (!_live || self.hidden || !std::isfinite(ms) || ms<0) return;
    // Rendering labels at solver frequency would distort the measurement.
    _pendingTime=ms;
    _solves.add(CACurrentMediaTime());
    [self startTimer];
}
@end
