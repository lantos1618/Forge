#import "MotionBar.h"
#import "Schema.h"
#include <algorithm>
#include <cmath>

namespace {
constexpr CGFloat width=528, height=40, inset=16, buttonSize=30, buttonY=5, corner=9;
constexpr CGFloat backX=6, backWidth=63, previousX=72, playX=102, nextX=132, peakX=162;
constexpr CGFloat trackX=198, trackWidth=160, clockX=362, clockWidth=92, speedX=457, speedWidth=65;
constexpr NSTimeInterval refresh=1.0/60.0, msPerSecond=1000;
constexpr CGFloat symbolSize=13, fontSize=12;
constexpr auto defaultRate=0;
constexpr double rates[]={1, 0.1, 0.01};
NSArray<NSString *> *const labels=@[@"1×",@"0.1×",@"0.01×"];
NSString *const design=@"Design", *const previous=@"Previous sample   ←", *const next=@"Next sample   →";
NSString *const play=@"Play motion   Space", *const pauseTip=@"Pause motion   Space";
NSString *const peak=@"First recorded sample at peak reaction", *const scrub=@"Motion sample";
NSString *const speed=@"Playback speed", *const display=@"%.4g ms";
NSString *const prevIcon=@"backward.frame.fill", *const nextIcon=@"forward.frame.fill";
NSString *const playIcon=@"play.fill", *const pauseIcon=@"pause.fill", *const peakIcon=@"bolt.fill";
NSString *const space=@" ", *const empty=@"";
NSImage *symbol(NSString *name,NSString *title) {
    auto image=[NSImage imageWithSystemSymbolName:name accessibilityDescription:title];
    return [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:symbolSize weight:NSFontWeightMedium]];
}
}

@implementation MotionBar {
    NSArray<NSDictionary *> *_samples;
    NSSlider *_track;
    NSTextField *_clock;
    NSButton *_play, *_previous, *_next, *_peak;
    NSPopUpButton *_rate;
    NSTimer *_timer;
    NSTimeInterval _started, _startMs;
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
        _play=control(playX,playIcon,play,@selector(toggle:));
        _play.contentTintColor=NSColor.systemTealColor;
        _next=control(nextX,nextIcon,next,@selector(step:));
        _peak=control(peakX,peakIcon,peak,@selector(jump:));
        _peak.contentTintColor=NSColor.systemOrangeColor;
        _track=[NSSlider sliderWithValue:0 minValue:0 maxValue:1 target:self action:@selector(scrub:)];
        _track.frame=NSMakeRect(trackX,10,trackWidth,20);
        _track.controlSize=NSControlSizeSmall;
        _track.continuous=YES;
        _track.accessibilityLabel=scrub;
        _track.trackFillColor=NSColor.systemTealColor;
        [self addSubview:_track];
        _clock=[NSTextField labelWithString:empty];
        _clock.font=[NSFont monospacedDigitSystemFontOfSize:fontSize weight:NSFontWeightMedium];
        _clock.alignment=NSTextAlignmentCenter;
        _clock.frame=NSMakeRect(clockX,11,clockWidth,18);
        [self addSubview:_clock];
        _rate=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(speedX,7,speedWidth,26) pullsDown:NO];
        [_rate addItemsWithTitles:labels];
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

- (void)load:(NSArray<NSDictionary *> *)samples {
    [self pause];
    _samples=samples;
    self.hidden=!samples.count;
    _sampleIndex=NSNotFound;
    if (!samples.count) return;
    _track.maxValue=samples.count-1;
    _peak.enabled=[samples.lastObject[field::peak] doubleValue]>0;
    [self moveTo:samples.count-1];
}
- (void)moveTo:(NSInteger)index {
    _sampleIndex=std::clamp<NSInteger>(index,0,_samples.count-1);
    _track.integerValue=_sampleIndex;
    _previous.enabled=_sampleIndex>0;
    _next.enabled=_sampleIndex+1<(NSInteger)_samples.count;
    _clock.stringValue=[NSString stringWithFormat:display,[self.sample[field::ms] doubleValue]];
    if (_seek) _seek(self.sample);
}
- (void)returnToDesign:(id)sender { [self pause]; if (_design) _design(); }
- (void)scrub:(id)sender { [self pause]; [self moveTo:std::lround(_track.doubleValue)]; }
- (void)step:(id)sender { [self pause]; [self moveTo:_sampleIndex+(sender==_next?1:-1)]; }
- (void)jump:(id)sender {
    [self pause];
    const double highest=[_samples.lastObject[field::peak] doubleValue];
    for (NSUInteger i=0;i<_samples.count;++i) {
        if ([_samples[i][field::peak] doubleValue]>=highest) { [self moveTo:i]; break; }
    }
}
- (void)pause {
    if (!_timer) return;
    [_timer invalidate];
    _timer=nil;
    _play.image=symbol(playIcon,play);
    _play.toolTip=_play.accessibilityLabel=play;
}
- (void)rateChanged:(id)sender {
    _started=NSProcessInfo.processInfo.systemUptime;
    _startMs=[self.sample[field::ms] doubleValue];
}
- (void)toggle:(id)sender {
    if (_timer) { [self pause]; return; }
    if (!_next.enabled) [self moveTo:0];
    [self rateChanged:nil];
    _play.image=symbol(pauseIcon,pauseTip);
    _play.toolTip=_play.accessibilityLabel=pauseTip;
    _timer=[NSTimer scheduledTimerWithTimeInterval:refresh target:self selector:@selector(tick:) userInfo:nil repeats:YES];
}
- (void)tick:(id)sender {
    const double elapsed=NSProcessInfo.processInfo.systemUptime-_started;
    const double ms=_startMs+elapsed*msPerSecond*rates[_rate.indexOfSelectedItem];
    NSInteger i=_sampleIndex;
    while (i+1<(NSInteger)_samples.count && [_samples[i+1][field::ms] doubleValue]<=ms) ++i;
    if (i!=_sampleIndex) [self moveTo:i];
    if (!_next.enabled) [self pause];
}
- (BOOL)handleKey:(NSEvent *)event {
    if (self.hidden) return NO;
    NSString *key=event.charactersIgnoringModifiers;
    if ([key isEqual:space]) [self toggle:nil];
    else if (key.length==1 && [key characterAtIndex:0]==NSLeftArrowFunctionKey) [self step:_previous];
    else if (key.length==1 && [key characterAtIndex:0]==NSRightArrowFunctionKey) [self step:_next];
    else return NO;
    return YES;
}
@end
