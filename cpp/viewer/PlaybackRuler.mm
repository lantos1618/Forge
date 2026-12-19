#import "PlaybackRuler.h"
#include <algorithm>
#include <cmath>

namespace {
constexpr CGFloat inset=16, railY=25, railWidth=3, markerSize=5, thumbBorder=1;
constexpr CGFloat majorHeight=6, minorHeight=3, tickWidth=1, tickGap=2;
constexpr CGFloat labelY=1, fontSize=10, labelGap=8, majorSpacing=72;
constexpr CGFloat readoutPad=6, readoutCorner=4, focusSize=2;
constexpr unsigned active=0x28d4df, remaining=0x505e6f, majorTick=0x8392a4, minorTick=0x485563;
constexpr unsigned caption=0xb3c0d0, highlight=0xebfeff, background=0x252b35;
constexpr CGFloat byte=255;
constexpr double msPerSecond=1000, decimalBase=10, intervals[]={1,2,5,10};
constexpr int maxDecimals=6, divisions=5;
constexpr double keySteps=100, largeKeySteps=10;
enum class Axis { Time, Load, Dimensionless };
NSString *const milliseconds=@"%.*f ms", *const seconds=@"%.*f s", *const newtons=@"%.*f N";
NSString *const dimensionless=@"%.*f";
NSString *const dimensionlessHint=@"Dimensionless time. Drag to review solved frames. Home and End jump to the first and last available frames.";
NSString *const loadHint=@"Drag to set load. Home and End jump to the first and last available loads.";
NSString *const title=@"Playback position", *const hint=@"Drag to seek. Home and End jump to the first and last available times.";

NSColor *color(unsigned rgb) {
    return [NSColor colorWithSRGBRed:(rgb>>16)/byte green:((rgb>>8)&255)/byte blue:(rgb&255)/byte alpha:1];
}

// Major marks stay on absolute elapsed times as a live history window slides.
double majorInterval(double span,CGFloat width) {
    const auto target=span/std::max(1.,width/majorSpacing);
    const auto scale=std::pow(decimalBase,std::floor(std::log10(target)));
    for (double multiplier:intervals) if (scale*multiplier>=target) return scale*multiplier;
    return target;
}
NSString *timestamp(double value,double spacing,bool inSeconds,Axis axis) {
    const double unit=axis==Axis::Dimensionless || (axis==Axis::Time && inSeconds) ? msPerSecond : 1;
    int precision=std::clamp(int(std::ceil(std::log10(unit/spacing))),0,maxDecimals);
    auto ticks=std::round(value/unit*std::pow(decimalBase,precision));
    while (precision && std::fmod(ticks,decimalBase)==0) { ticks/=decimalBase; --precision; }
    NSString *format=axis==Axis::Dimensionless ? dimensionless : axis==Axis::Load ? newtons : inSeconds ? seconds : milliseconds;
    return [NSString stringWithFormat:format,precision,value/unit];
}
CGFloat trackLength(NSRect bounds) { return std::max<CGFloat>(1,NSWidth(bounds)-2*inset); }
}

@interface PlaybackRuler () <NSAccessibilitySlider>
@end

@implementation PlaybackRuler {
    Axis _axis;
    double _start, _end, _current;
    BOOL _hovering, _dragging;
    CGFloat _pointer;
    NSTrackingArea *_tracking;
    NSDictionary *_labels, *_readout;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {
        self.accessibilityElement=YES;
        self.accessibilityRole=NSAccessibilitySliderRole;
        self.accessibilityHelp=hint;
        auto font=[NSFont monospacedDigitSystemFontOfSize:fontSize weight:NSFontWeightMedium];
        _labels=@{NSFontAttributeName:font,NSForegroundColorAttributeName:color(caption)};
        _readout=@{NSFontAttributeName:font,NSForegroundColorAttributeName:color(background)};
    }
    return self;
}

- (void)setAxis:(Axis)axis {
    if (_axis==axis) return;
    _axis=axis;
    self.accessibilityHelp=axis==Axis::Dimensionless ? dimensionlessHint : axis==Axis::Load ? loadHint : hint;
    _dragging=_hovering=NO;
    self.needsDisplay=YES;
}
- (BOOL)loadAxis { return _axis==Axis::Load; }
- (void)setLoadAxis:(BOOL)load { [self setAxis:load ? Axis::Load : Axis::Time]; }
- (BOOL)dimensionlessAxis { return _axis==Axis::Dimensionless; }
- (void)setDimensionlessAxis:(BOOL)dimensionless { [self setAxis:dimensionless ? Axis::Dimensionless : Axis::Time]; }

- (void)showStart:(double)startMs end:(double)endMs current:(double)ms {
    if (!std::isfinite(startMs) || !std::isfinite(endMs) || !std::isfinite(ms)) return;
    _start=startMs;
    _end=std::max(startMs,endMs);
    _current=std::clamp(ms,_start,_end);
    if (_end==_start) _dragging=NO;
    self.needsDisplay=YES;
}

- (double)timeAtX:(CGFloat)x {
    const double fraction=std::clamp((x-inset)/trackLength(self.bounds),0.,1.);
    return std::lerp(_start,_end,fraction);
}

- (void)drawRect:(NSRect)dirty {
    const CGFloat width=trackLength(self.bounds), right=inset+width;
    const double span=_end-_start;
    const CGFloat x=_dragging ? std::clamp(_pointer,inset,right) :
        inset+(span>0 ? (_current-_start)/span : 0)*width;
    auto rail=[](CGFloat length,unsigned rgb) {
        [color(rgb) setFill];
        const auto radius=railWidth/2;
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(inset,railY-radius,length,railWidth)
                                        xRadius:radius yRadius:radius] fill];
    };
    rail(width,remaining);
    if (x>inset) rail(x-inset,active);
    if (span<=0) {
        [timestamp(_start,1,_end>=msPerSecond,_axis) drawAtPoint:NSMakePoint(inset,labelY) withAttributes:_labels];
        return;
    }

    const double step=majorInterval(span,width), resolution=span/width;
    auto label=[&](double ms,double spacing) { return timestamp(ms,spacing,_end>=msPerSecond,_axis); };
    auto labelRect=[&](NSString *value,CGFloat center,NSDictionary *style) {
        const auto size=[value sizeWithAttributes:style];
        const auto left=std::clamp(center-size.width/2,inset,std::max(inset,right-size.width));
        return NSMakeRect(std::round(left),labelY,std::ceil(size.width),std::ceil(size.height));
    };
    NSRect readout=NSZeroRect;
    if (_hovering || _dragging) {
        const CGFloat hover=std::clamp(_pointer,inset,right);
        auto time=label([self timeAtX:hover],resolution);
        const auto rect=labelRect(time,hover,_readout);
        readout=NSInsetRect(rect,-readoutPad,-labelY);
        [color(active) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:readout xRadius:readoutCorner yRadius:readoutCorner] fill];
        [time drawInRect:rect withAttributes:_readout];
        [color(highlight) setFill];
        NSRectFill(NSMakeRect(std::round(hover),NSMaxY(readout),tickWidth,railY+markerSize-NSMaxY(readout)));
    }

    // Reserve the endpoints and hover chip before placing interior labels.
    auto first=label(_start,resolution), last=label(_end,resolution);
    const auto leftRect=labelRect(first,inset,_labels), rightRect=labelRect(last,right,_labels);
    auto fits=[&](NSRect rect) { return !NSIntersectsRect(NSInsetRect(rect,-labelGap,0),readout); };
    if (fits(leftRect)) [first drawInRect:leftRect withAttributes:_labels];
    if (![first isEqual:last] && fits(rightRect) && NSMaxX(leftRect)+labelGap<=NSMinX(rightRect))
        [last drawInRect:rightRect withAttributes:_labels];
    CGFloat next=NSMaxX(leftRect)+labelGap;
    const auto base=std::floor(_start/step)*step;
    const auto count=divisions*(int(std::ceil(span/step))+1);
    NSString *previous=first;
    NSColor *longTick=color(majorTick), *shortTick=color(minorTick);
    for (int i=1;i<=count;++i) {
        const auto ms=base+i*step/divisions;
        if (ms<=_start || ms>=_end) continue;
        const auto px=inset+width*(ms-_start)/span;
        const bool numbered=i%divisions==0;
        const auto height=numbered ? majorHeight : minorHeight;
        const auto tick=NSMakeRect(std::round(px),railY-tickGap-height,tickWidth,height);
        if (!NSIntersectsRect(tick,readout)) {
            [numbered ? longTick : shortTick setFill];
            NSRectFill(tick);
        }
        if (!numbered) continue;
        auto text=label(ms,step);
        if ([text isEqual:previous] || [text isEqual:last]) continue;
        const auto rect=labelRect(text,px,_labels);
        if (NSMinX(rect)<next || NSMaxX(rect)+labelGap>NSMinX(rightRect) || !fits(rect)) continue;
        [text drawInRect:rect withAttributes:_labels];
        previous=text;
        next=NSMaxX(rect)+labelGap;
    }

    const bool focused=self.window.keyWindow && self.window.firstResponder==self;
    auto disc=[&](CGFloat radius,unsigned rgb) {
        [color(rgb) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x-radius,railY-radius,2*radius,2*radius)] fill];
    };
    if (focused) disc(markerSize+thumbBorder+focusSize,active);
    disc(markerSize+thumbBorder,background);
    disc(markerSize,_dragging ? highlight : active);
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    const auto options=NSTrackingMouseEnteredAndExited|NSTrackingMouseMoved|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect;
    _tracking=[[NSTrackingArea alloc] initWithRect:NSZeroRect options:options owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}
- (void)resetCursorRects { [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor]; }
- (BOOL)seekTo:(double)ms {
    if (!_seek || _end<=_start || !std::isfinite(ms)) return NO;
    _current=std::clamp(ms,_start,_end);
    self.needsDisplay=YES;
    _seek(_current);
    return YES;
}
- (void)mouseMoved:(NSEvent *)event {
    const auto point=[self convertPoint:event.locationInWindow fromView:nil];
    _pointer=point.x;
    _hovering=NSPointInRect(point,self.bounds);
    self.needsDisplay=YES;
}
- (void)mouseEntered:(NSEvent *)event { [self mouseMoved:event]; }
- (void)mouseExited:(NSEvent *)event { _hovering=NO; self.needsDisplay=YES; }
- (void)mouseDown:(NSEvent *)event {
    if (_end<=_start || !_seek) return;
    [self.window makeFirstResponder:self];
    _dragging=YES;
    [self mouseDragged:event];
}
- (void)mouseDragged:(NSEvent *)event {
    if (!_dragging) return;
    [self mouseMoved:event];
    [self seekTo:[self timeAtX:_pointer]];
}
- (void)mouseUp:(NSEvent *)event {
    if (!_dragging) return;
    const auto prior=_pointer;
    [self mouseMoved:event];
    _dragging=NO;
    if (_pointer!=prior) [self seekTo:[self timeAtX:_pointer]];
}

- (BOOL)acceptsFirstResponder { return self.isAccessibilityEnabled; }
- (BOOL)becomeFirstResponder { self.needsDisplay=YES; return YES; }
- (BOOL)resignFirstResponder { _dragging=NO; self.needsDisplay=YES; return YES; }
- (BOOL)stepForward:(BOOL)forward large:(BOOL)large {
    if (_stepSample && !large) return _stepSample(forward);
    const double increment=(_end-_start)/(large ? largeKeySteps : keySteps);
    return [self seekTo:_current+(forward ? increment : -increment)];
}
- (void)keyDown:(NSEvent *)event {
    const auto keys=event.charactersIgnoringModifiers;
    const BOOL large=(event.modifierFlags & NSEventModifierFlagShift)!=0;
    if (keys.length==1) switch ([keys characterAtIndex:0]) {
        case NSHomeFunctionKey: [self seekTo:_start]; return;
        case NSEndFunctionKey: [self seekTo:_end]; return;
        case NSLeftArrowFunctionKey: case NSDownArrowFunctionKey: [self stepForward:NO large:large]; return;
        case NSRightArrowFunctionKey: case NSUpArrowFunctionKey: [self stepForward:YES large:large]; return;
    }
    [super keyDown:event];
}
- (NSString *)accessibilityLabel { return [super accessibilityLabel] ?: title; }
- (BOOL)isAccessibilityEnabled { return _end>_start && _seek; }
- (id)accessibilityMinValue { return @(_start); }
- (id)accessibilityMaxValue { return @(_end); }
- (id)accessibilityValue { return @(_current); }
- (NSString *)accessibilityValueDescription {
    return timestamp(_current,_end>_start ? (_end-_start)/trackLength(self.bounds) : 1,_end>=msPerSecond,_axis);
}
- (BOOL)accessibilityPerformIncrement { return [self stepForward:YES large:NO]; }
- (BOOL)accessibilityPerformDecrement { return [self stepForward:NO large:NO]; }
@end
