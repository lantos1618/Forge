#import "WaveStudy.h"
#include "cad/wave.hpp"
#include <algorithm>
#include <cmath>
#include <memory>
#include <vector>

namespace {
using Run = std::shared_ptr<const cad::wave::Solution>;
using cad::wave::Frame;
using LiveGrid = cad::wave::detail::Grid;
constexpr CGFloat width=920, height=604, minWidth=756, minHeight=496;
constexpr CGFloat margin=22, header=84, footer=97, corner=11;
constexpr CGFloat panelLeft=55, panelRight=26, panelTop=52, panelBottom=56, panelGap=53;
constexpr CGFloat pressureShare=0.64, lineWidth=2, areaOpacity=0.085, numberSize=11;
constexpr CGFloat legendLength=20, legendInset=28, dash[]={4,4};
constexpr CGFloat modeWidth=132, reactionWidth=112, cellsWidth=184, controlGap=20, titleWidth=230;
constexpr CGFloat buttonSize=32, controlsY=48, trackLeft=138, timeWidth=182;
constexpr unsigned background=0x151921, panel=0x1d222b, grid=0x363d49, active=0x304865;
constexpr unsigned text=0xf0f3f7, muted=0xa5b2c4, pressure=0x82c5ff, reacted=0x64d8c2, marker=0xffb86b;
constexpr double initialScale=2, tickStep=0.5, normalisedMax=1;
constexpr int positions=8;
constexpr NSInteger defaultMesh=1, reactionOn=1, liveSegment=0;
constexpr NSTimeInterval playDuration=5, refresh=1./60.;
constexpr NSTimeInterval liveInterval=playDuration/(cad::wave::frameCount-1);
NSString *const windowTitle=@"Forge   /   Detonation wave", *const heading=@"Detonation wave";
NSString *const subtitle=@"1D benchmark   ·   Dimensionless";
NSString *const note=@"The wave is already moving at the start. The reaction uses an idealized source term.";
NSString *const reactionLabel=@"Reaction", *const cellsLabel=@"Cells";
NSString *const runModeLabel=@"Run mode", *const liveHint=@"Live   ·   Space to play or pause   ·   → to solve the next sample";
NSArray<NSString *> *const runModes=@[@"Live",@"Baked"];
NSArray<NSString *> *const modes=@[@"Off",@"On"], *const meshes=@[@"200",@"400",@"800"];
NSString *const pressureLabel=@"Pressure", *const reactedLabel=@"Reacted fraction", *const position=@"Position  x";
NSString *const frontFormat=@"Front   x = %.3f", *const tickFormat=@"%.1f";
NSString *const playIcon=@"play.fill", *const pauseIcon=@"pause.fill";
NSString *const previousIcon=@"backward.frame.fill", *const nextIcon=@"forward.frame.fill";
NSString *const play=@"Play   Space", *const pauseTitle=@"Pause   Space", *const scrub=@"Baked sample";
NSString *const restartIcon=@"arrow.counterclockwise", *const restart=@"Reset to initial state";
NSString *const previous=@"Previous sample   ←", *const next=@"Next sample   →", *const space=@" ";
NSString *const keyFormat=@"%C";
NSString *const timeFormat=@"t = %.3f     %ld / %ld", *const empty=@"", *const loading=@"Solving wave…";
NSString *const failure=@"Could not solve this wave.", *const sampleFormat=@"Time %.3f, front position %.3f";

NSColor *ink(unsigned rgb) {
    constexpr unsigned byte=255;
    return [NSColor colorWithSRGBRed:(rgb>>16)/CGFloat(byte) green:((rgb>>8)&byte)/CGFloat(byte)
                                blue:(rgb&byte)/CGFloat(byte) alpha:1];
}
void type(NSString *s, CGFloat x, CGFloat y, unsigned rgb, CGFloat size=numberSize, CGFloat align=0) {
    auto font=[NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightMedium];
    auto attrs=@{NSFontAttributeName:font, NSForegroundColorAttributeName:ink(rgb)};
    const auto extent=[s sizeWithAttributes:attrs];
    [s drawAtPoint:NSMakePoint(x-align*extent.width,y-extent.height/2) withAttributes:attrs];
}
void line(CGFloat x, CGFloat y, CGFloat toX, CGFloat toY, unsigned rgb, BOOL dashed=NO) {
    auto path=[NSBezierPath bezierPath];
    [path moveToPoint:NSMakePoint(x,y)];
    [path lineToPoint:NSMakePoint(toX,toY)];
    if (dashed) [path setLineDash:dash count:std::size(dash) phase:0];
    path.lineWidth=rgb==grid ? 1 : lineWidth;
    [ink(rgb) setStroke];
    [path stroke];
}
void legend(NSString *label, unsigned rgb, CGFloat x, CGFloat y) {
    line(x,y,x+legendLength,y,rgb,rgb==marker);
    type(label,x+legendInset,y,rgb,13);
}
double pressureScale(const Frame& frame) {
    const double peak=*std::max_element(frame.pressure.begin(),frame.pressure.end());
    return std::ceil(peak/tickStep)*tickStep;
}

// The two profiles share the same horizontal scale. Cell centres carry the
// sampled values. The dashed marker uses the solver's absolute front position.
void profile(NSRect r, const std::vector<double>& values, unsigned rgb, double limit, double front) {
    const auto left=NSMinX(r), right=NSMaxX(r), bottom=NSMinY(r), top=NSMaxY(r);
    const auto range=cad::wave::xMax-cad::wave::xMin;
    for (int i=0;i<=positions;++i) {
        const auto fraction=double(i)/positions;
        const auto x=left+r.size.width*fraction;
        line(x,bottom,x,top,grid);
        if (rgb==reacted) type([NSString stringWithFormat:tickFormat,cad::wave::xMin+range*fraction],
                                x,bottom-16,muted,numberSize,0.5);
    }
    for (double value=0;value<=limit;value+=tickStep) {
        const auto y=bottom+r.size.height*value/limit;
        line(left,y,right,y,grid);
        type([NSString stringWithFormat:tickFormat,value],left-10,y,muted,numberSize,1);
    }
    auto path=[NSBezierPath bezierPath];
    const auto dx=r.size.width/values.size();
    for (size_t i=0;i<values.size();++i) {
        auto p=NSMakePoint(left+dx*(i+0.5),bottom+r.size.height*values[i]/limit);
        if (i) [path lineToPoint:p];
        else [path moveToPoint:p];
    }
    path.lineWidth=lineWidth;
    path.lineJoinStyle=NSLineJoinStyleRound;
    [ink(rgb) setStroke];
    [path stroke];
    [path lineToPoint:NSMakePoint(right-dx/2,bottom)];
    [path lineToPoint:NSMakePoint(left+dx/2,bottom)];
    [path closePath];
    [[ink(rgb) colorWithAlphaComponent:areaOpacity] setFill];
    [path fill];
    const auto x=left+r.size.width*(front-cad::wave::xMin)/range;
    if (x>=left && x<=right) line(x,bottom,x,top,marker,YES);
}

NSImage *icon(NSString *name,NSString *title) {
    auto image=[NSImage imageWithSystemSymbolName:name accessibilityDescription:title];
    return [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightMedium]];
}
}

@interface WavePlot : NSView
- (void)message:(NSString *)value;
- (void)sample:(const Frame&)sample scale:(double)limit;
@end

@implementation WavePlot {
    Frame _frameData;
    double _limit;
    NSString *_message;
}
- (void)message:(NSString *)value {
    _message=value;
    self.accessibilityLabel=value;
    self.needsDisplay=YES;
}
- (void)sample:(const Frame&)sample scale:(double)limit {
    _message=nil;
    _frameData=sample;
    _limit=limit;
    self.accessibilityLabel=[NSString stringWithFormat:sampleFormat,sample.time,sample.front];
    self.needsDisplay=YES;
}
- (void)drawRect:(NSRect)dirty {
    auto b=self.bounds;
    [ink(panel) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:corner yRadius:corner] fill];
    if (_message) { type(_message,NSMidX(b),NSMidY(b),muted,14,0.5); return; }
    if (_frameData.pressure.empty()) return;
    const auto w=b.size.width-panelLeft-panelRight;
    const auto h=b.size.height-panelTop-panelGap-panelBottom;
    const auto lower=NSMakeRect(panelLeft,panelBottom,w,h*(1-pressureShare));
    const auto upper=NSMakeRect(panelLeft,NSMaxY(lower)+panelGap,w,h*pressureShare);
    legend(pressureLabel,pressure,panelLeft,NSMaxY(upper)+27);
    legend(reactedLabel,reacted,panelLeft,NSMaxY(lower)+26);
    legend([NSString stringWithFormat:frontFormat,_frameData.front],marker,NSMaxX(upper)-164,NSMaxY(upper)+27);
    profile(upper,_frameData.pressure,pressure,_limit,_frameData.front);
    profile(lower,_frameData.reacted,reacted,normalisedMax,_frameData.front);
    type(position,NSMidX(lower),18,text,12,0.5);
}
@end

@interface WaveStudy () <NSWindowDelegate>
@end
@implementation WaveStudy {
    WavePlot *_plot;
    NSSegmentedControl *_runMode, *_reaction, *_cells;
    NSButton *_play, *_prev, *_next;
    NSSlider *_track;
    NSTextField *_clock, *_liveHint;
    NSTimer *_timer;
    NSTimeInterval _origin;
    Run _run;
    std::unique_ptr<LiveGrid> _live;
    NSInteger _index;
    NSUInteger _request;
    double _scale;
}

- (instancetype)init {
    auto style=NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable|NSWindowStyleMaskMiniaturizable;
    auto window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,width,height) styleMask:style
                                             backing:NSBackingStoreBuffered defer:NO];
    if (!(self=[super initWithWindow:window])) return nil;
    window.title=windowTitle;
    window.contentMinSize=NSMakeSize(minWidth,minHeight);
    window.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    window.backgroundColor=ink(background);
    window.releasedWhenClosed=NO;
    window.delegate=self;
    [window center];
    NSView *root=window.contentView;
    auto label=[&](NSString *s,NSRect frame,CGFloat size,unsigned rgb,NSAutoresizingMaskOptions mask) {
        auto field=[NSTextField labelWithString:s];
        field.frame=frame;
        field.autoresizingMask=mask;
        field.font=[NSFont systemFontOfSize:size weight:NSFontWeightMedium];
        field.textColor=ink(rgb);
        [root addSubview:field];
        return field;
    };
    label(heading,NSMakeRect(margin,height-44,titleWidth,28),21,text,NSViewMinYMargin);
    label(subtitle,NSMakeRect(margin,height-65,titleWidth,18),12,muted,NSViewMinYMargin);
    label(note,NSMakeRect(margin,14,width-2*margin,19),12,muted,NSViewWidthSizable);
    auto choice=[&](NSArray *items,NSString *title,CGFloat left,CGFloat size,NSInteger initial) {
        auto c=[NSSegmentedControl segmentedControlWithLabels:items trackingMode:NSSegmentSwitchTrackingSelectOne
                                                      target:self action:@selector(solve:)];
        c.selectedSegment=initial;
        c.frame=NSMakeRect(left,height-66,size,26);
        c.autoresizingMask=NSViewMinYMargin|NSViewMinXMargin;
        c.accessibilityLabel=title;
        [root addSubview:c];
        label(title,NSMakeRect(left+2,height-38,size,18),12,muted,c.autoresizingMask);
        return c;
    };
    const auto cellLeft=width-margin-cellsWidth;
    const auto reactionLeft=cellLeft-reactionWidth-controlGap;
    _cells=choice(meshes,cellsLabel,cellLeft,cellsWidth,defaultMesh);
    _reaction=choice(modes,reactionLabel,reactionLeft,reactionWidth,reactionOn);
    _runMode=choice(runModes,runModeLabel,reactionLeft-modeWidth-controlGap,modeWidth,liveSegment);
    auto plotFrame=NSMakeRect(margin,footer,width-2*margin,height-header-footer);
    _plot=[[WavePlot alloc] initWithFrame:plotFrame];
    _plot.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    _plot.accessibilityElement=YES;
    _plot.accessibilityRole=NSAccessibilityImageRole;
    [root addSubview:_plot];
    auto button=[&](CGFloat x,NSString *name,NSString *title,SEL action,NSString *key) {
        auto b=[NSButton buttonWithTitle:empty target:self action:action];
        b.frame=NSMakeRect(x,controlsY,buttonSize,buttonSize);
        b.image=icon(name,title);
        b.accessibilityLabel=b.toolTip=title;
        b.keyEquivalent=key;
        b.keyEquivalentModifierMask=0;
        b.bordered=NO;
        b.contentTintColor=ink(text);
        [root addSubview:b];
        return b;
    };
    _prev=button(margin,previousIcon,previous,@selector(step:),[NSString stringWithFormat:keyFormat,unichar(NSLeftArrowFunctionKey)]);
    _play=button(margin+buttonSize,playIcon,play,@selector(toggle:),space);
    _next=button(margin+2*buttonSize,nextIcon,next,@selector(step:),[NSString stringWithFormat:keyFormat,unichar(NSRightArrowFunctionKey)]);
    _play.contentTintColor=ink(pressure);
    _play.wantsLayer=YES;
    _play.layer.backgroundColor=ink(active).CGColor;
    _play.layer.cornerRadius=corner;
    _track=[NSSlider sliderWithValue:0 minValue:0 maxValue:1 target:self action:@selector(scrub:)];
    _track.frame=NSMakeRect(trackLeft,controlsY+4,width-trackLeft-timeWidth-margin,24);
    _track.autoresizingMask=NSViewWidthSizable;
    _track.trackFillColor=ink(reacted);
    _track.continuous=YES;
    _track.accessibilityLabel=scrub;
    [root addSubview:_track];
    _liveHint=label(liveHint,_track.frame,12,muted,NSViewWidthSizable);
    _clock=label(empty,NSMakeRect(width-timeWidth-margin,controlsY+6,timeWidth,20),13,text,NSViewMinXMargin);
    _clock.font=[NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightMedium];
    _clock.alignment=NSTextAlignmentRight;
    return self;
}

- (void)showWindow:(id)sender {
    [self.window makeKeyAndOrderFront:sender];
    if (!_run && !_live) [self solve:nil];
}
- (void)windowWillClose:(NSNotification *)note { [self pause]; ++_request; }
- (void)solve:(id)sender {
    [self pause];
    const NSUInteger request=++_request;
    const unsigned cells=meshes[_cells.selectedSegment].intValue;
    const bool reactive=_reaction.selectedSegment==reactionOn;
    const BOOL live=_runMode.selectedSegment==liveSegment;
    _run.reset();
    _live.reset();
    _index=0;
    _scale=initialScale;
    _prev.enabled=_next.enabled=_track.enabled=_play.enabled=NO;
    _prev.toolTip=_prev.accessibilityLabel=live ? restart : previous;
    _prev.image=icon(live ? restartIcon : previousIcon,_prev.toolTip);
    _prev.keyEquivalent=live ? empty : [NSString stringWithFormat:keyFormat,unichar(NSLeftArrowFunctionKey)];
    _track.hidden=live;
    _liveHint.hidden=!live;
    _clock.stringValue=empty;
    if (live) {
        try {
            _live=std::make_unique<LiveGrid>(cells,reactive);
            [self advanceLive];
        } catch (const std::exception& ex) {
            [_plot message:[NSString stringWithUTF8String:ex.what()]];
        }
        return;
    }
    [_plot message:loading];
    __weak WaveStudy *owner=self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        Run result;
        NSString *error=nil;
        try {
            result=std::make_shared<cad::wave::Solution>(cad::wave::solve(cells,reactive));
            if (result->frames.empty()) error=failure;
        } catch (const std::exception& ex) {
            error=[NSString stringWithUTF8String:ex.what()];
        }
        dispatch_async(dispatch_get_main_queue(),^{
            WaveStudy *study=owner;
            if (!study || study->_request!=request) return;
            if (error) { [study->_plot message:error]; return; }
            [study load:result];
        });
    });
}
- (void)load:(Run)result {
    _run=result;
    // Fix the pressure range across time so movement reflects solved values.
    for (const Frame& frame:_run->frames) _scale=std::max(_scale,pressureScale(frame));
    _track.enabled=_play.enabled=YES;
    _track.maxValue=_run->frames.size()-1;
    [self moveTo:_index];
}
- (void)moveTo:(NSInteger)index {
    const auto last=NSInteger(_run->frames.size()-1);
    _index=std::clamp<NSInteger>(index,0,last);
    const Frame& f=_run->frames[_index];
    _track.integerValue=_index;
    _prev.enabled=_index>0;
    _next.enabled=_index<last;
    _clock.stringValue=[NSString stringWithFormat:timeFormat,f.time,long(_index+1),long(last+1)];
    [_plot sample:f scale:_scale];
}
- (void)advanceLive {
    if (!_live || _live->done()) return;
    try {
        const auto f=_live->next();
        // Keep only the current grid. Increase the range from observed data
        // without solving ahead to find the future pressure maximum.
        _scale=std::max(_scale,pressureScale(f));
        [_plot sample:f scale:_scale];
        _prev.enabled=_live->produced()>1;
        _play.enabled=YES;
        _next.enabled=!_live->done();
        _clock.stringValue=[NSString stringWithFormat:timeFormat,f.time,long(_live->produced()),long(cad::wave::frameCount)];
        if (!_next.enabled) [self pause];
    } catch (const std::exception& ex) {
        [self pause];
        _live.reset();
        _play.enabled=_prev.enabled=_next.enabled=NO;
        [_plot message:[NSString stringWithUTF8String:ex.what()]];
    }
}
- (void)pause {
    [_timer invalidate];
    _timer=nil;
    _play.image=icon(playIcon,play);
    _play.toolTip=_play.accessibilityLabel=play;
}
- (void)step:(id)sender {
    [self pause];
    if (_live) {
        if (sender==_next) [self advanceLive];
        else [self solve:nil];
    } else if (_run) [self moveTo:_index+(sender==_next?1:-1)];
}
- (void)scrub:(id)sender {
    if (!_run) return;
    [self pause];
    [self moveTo:std::lround(_track.doubleValue)];
}
- (void)toggle:(id)sender {
    if (_timer) { [self pause]; return; }
    if (_live && _live->done()) [self solve:nil];
    if (!_play.enabled) return;
    if (_run) {
        if (!_next.enabled) [self moveTo:0];
        const auto& frames=_run->frames;
        _origin=NSProcessInfo.processInfo.systemUptime-playDuration*frames[_index].time/frames.back().time;
    }
    _play.image=icon(pauseIcon,pauseTitle);
    _play.toolTip=_play.accessibilityLabel=pauseTitle;
    const auto interval=_live ? liveInterval : refresh;
    _timer=[NSTimer scheduledTimerWithTimeInterval:interval target:self selector:@selector(tick:) userInfo:nil repeats:YES];
}
- (void)tick:(id)sender {
    if (_live) { [self advanceLive]; return; }
    if (!_run) return;
    const auto& frames=_run->frames;
    const double elapsed=NSProcessInfo.processInfo.systemUptime-_origin;
    const double t=frames.back().time*elapsed/playDuration;
    auto i=_index;
    while (i+1<NSInteger(frames.size()) && frames[i+1].time<=t) ++i;
    if (i!=_index) [self moveTo:i];
    if (!_next.enabled) [self pause];
}
@end
