#import "RatePicker.h"
#include <algorithm>
#include <cmath>

namespace {
constexpr CGFloat dragThreshold=3, pointsPerDecade=72, arrowWidth=17, arrowSize=3, arrowGap=1.5;
constexpr CGFloat backgroundInset=3, corner=5, textSize=11, lineWidth=1.3;
constexpr CGFloat idleAlpha=0.08, hoverAlpha=0.14, dragAlpha=0.22, disabledAlpha=0.45;
constexpr double base=10;
constexpr int significantFigures=3;
NSArray<NSNumber *> *const presets=@[@1,@0.5,@0.25,@0.1,@0.05,@0.01,@0.001,@0.0001];
NSString *const presetFormat=@"%g×";
NSString *const format=@"%.*g×";
NSString *const help=@"Click for presets. Drag left to slow down or right to speed up.";
NSString *const toolFormat=@"%@. %@";

double value(NSMenuItem *item) { return [item.representedObject doubleValue]; }
}

@implementation RatePicker {
    NSMenuItem *_custom;
    NSTrackingArea *_tracking;
    CGFloat _origin;
    double _start;
    BOOL _hover, _pressed;
}

- (void)loadPresets {
    [self removeAllItems];
    _custom=nil;
    for (NSNumber *rate in presets) [self selectMultiplier:rate.doubleValue];
    [self selectItemAtIndex:0];
}

- (void)setShowsTarget:(BOOL)target {
    if (_showsTarget==target) return;
    _showsTarget=target;
    self.needsDisplay=YES;
}

- (void)selectMultiplier:(double)rate {
    if (!std::isfinite(rate) || rate<=0) return;
    const NSInteger index=[self indexOfItemWithRepresentedObject:@(rate)];
    if (index>=0 && index!=NSNotFound) [self selectItemAtIndex:index];
    else {
        [self addItemWithTitle:[NSString stringWithFormat:presetFormat,rate]];
        self.lastItem.representedObject=@(rate);
        [self selectItem:self.lastItem];
    }
    self.needsDisplay=YES;
}

- (void)setToolTip:(NSString *)toolTip {
    [super setToolTip:toolTip.length ? [NSString stringWithFormat:toolFormat,toolTip,help] : help];
    self.accessibilityHelp=help;
}

- (void)resetCursorRects {
    NSRect number,arrow;
    NSDivideRect(self.bounds,&arrow,&number,arrowWidth,NSMaxXEdge);
    [self addCursorRect:number cursor:NSCursor.resizeLeftRightCursor];
    [self addCursorRect:arrow cursor:NSCursor.pointingHandCursor];
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    const auto options=NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect;
    _tracking=[[NSTrackingArea alloc] initWithRect:NSZeroRect options:options owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}
- (void)mouseEntered:(NSEvent *)event { _hover=YES; self.needsDisplay=YES; }
- (void)mouseExited:(NSEvent *)event { _hover=NO; self.needsDisplay=YES; }

- (void)drawRect:(NSRect)dirtyRect {
    const NSRect rect=NSInsetRect(self.bounds,0,backgroundInset);
    const BOOL editing=_dragging || _pressed || self.highlighted;
    NSColor *ink=editing ? NSColor.systemTealColor : NSColor.whiteColor;
    [[ink colorWithAlphaComponent:editing ? dragAlpha : _hover ? hoverAlpha : idleAlpha] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:corner yRadius:corner] fill];
    if (!self.enabled) ink=[ink colorWithAlphaComponent:disabledAlpha];
    NSRect number,arrow;
    NSDivideRect(rect,&arrow,&number,arrowWidth,NSMaxXEdge);
    NSString *title=self.titleOfSelectedItem;
    if (_showsTarget) title=[@"Target " stringByAppendingString:title];
    auto font=[NSFont monospacedDigitSystemFontOfSize:textSize weight:NSFontWeightMedium];
    const auto natural=[title sizeWithAttributes:@{NSFontAttributeName:font}].width;
    const auto space=NSWidth(number)-4;
    if (natural>space) font=[NSFont monospacedDigitSystemFontOfSize:textSize*space/natural weight:NSFontWeightMedium];
    auto style=@{NSForegroundColorAttributeName:ink,NSFontAttributeName:font};
    auto size=[title sizeWithAttributes:style];
    [title drawAtPoint:NSMakePoint(std::round(NSMidX(number)-size.width/2),std::round(NSMidY(rect)-size.height/2))
        withAttributes:style];
    const CGFloat x=NSMidX(arrow),y=NSMidY(arrow);
    auto path=[NSBezierPath bezierPath];
    path.lineWidth=lineWidth;
    path.lineJoinStyle=NSLineJoinStyleRound;
    path.lineCapStyle=NSLineCapStyleRound;
    for (CGFloat sign:{-1.,1.}) {
        [path moveToPoint:NSMakePoint(x-arrowSize,y+sign*arrowGap)];
        [path lineToPoint:NSMakePoint(x,y+sign*(arrowGap+arrowSize))];
        [path lineToPoint:NSMakePoint(x+arrowSize,y+sign*arrowGap)];
    }
    [ink setStroke];
    [path stroke];
}

// Keep one reusable numeric choice for the continuous rate. A drag across
// several orders of magnitude must not leave hundreds of new menu entries.
- (void)selectRate:(double)rate {
    if (value(self.selectedItem)==rate) return;
    const NSInteger index=[self indexOfItemWithRepresentedObject:@(rate)];
    if (index!=NSNotFound && index>=0) [self selectItemAtIndex:index];
    else {
        NSString *title=[NSString stringWithFormat:format,significantFigures,rate];
        if (_custom.menu!=self.menu || !_custom) {
            [self addItemWithTitle:title];
            _custom=self.lastItem;
        }
        _custom.title=title;
        _custom.representedObject=@(rate);
        [self selectItem:_custom];
    }
    self.needsDisplay=YES;
    [self sendAction:self.action to:self.target];
}
- (void)mouseDown:(NSEvent *)event {
    if (!self.enabled) return;
    const auto point=[self convertPoint:event.locationInWindow fromView:nil];
    if (point.x>=NSMaxX(self.bounds)-arrowWidth) { [super mouseDown:event]; return; }
    _start=value(self.selectedItem);
    _origin=event.locationInWindow.x;
    _pressed=YES;
    self.needsDisplay=YES;
}
- (void)mouseDragged:(NSEvent *)event {
    if (!_pressed || !self.enabled || _start<=0) return;
    const auto dx=event.locationInWindow.x-_origin;
    if (!_dragging && std::abs(dx)<dragThreshold) return;
    _dragging=YES;
    double low=_start,high=_start;
    for (NSMenuItem *item in self.itemArray) {
        const auto rate=value(item);
        if (item==_custom || rate<=0 || !std::isfinite(rate)) continue;
        low=std::min(low,rate);
        high=std::max(high,rate);
    }
    const auto raw=std::clamp(_start*std::pow(base,dx/pointsPerDecade),low,high);
    const auto scale=std::pow(base,significantFigures-1-std::floor(std::log10(raw)));
    [self selectRate:std::clamp(std::round(raw*scale)/scale,low,high)];
}
- (void)mouseUp:(NSEvent *)event {
    if (!_pressed) return;
    const BOOL changed=_dragging;
    _pressed=_dragging=NO;
    self.needsDisplay=YES;
    if (!self.enabled) return;
    if (changed) [self sendAction:self.action to:self.target];
    else if (NSPointInRect([self convertPoint:event.locationInWindow fromView:nil],self.bounds))
        [self performClick:nil];
}

- (BOOL)stepFaster:(BOOL)faster {
    if (!self.enabled) return NO;
    const double current=value(self.selectedItem);
    double next=current;
    for (NSMenuItem *item in self.itemArray) {
        const auto rate=value(item);
        if (item==_custom || rate<=0 || !std::isfinite(rate)) continue;
        if (faster ? rate>current && (next==current || rate<next) :
                     rate<current && (next==current || rate>next)) next=rate;
    }
    if (next==current) return NO;
    [self selectRate:next];
    return YES;
}
- (BOOL)accessibilityPerformIncrement { return [self stepFaster:YES]; }
- (BOOL)accessibilityPerformDecrement { return [self stepFaster:NO]; }
- (void)keyDown:(NSEvent *)event {
    NSString *keys=event.charactersIgnoringModifiers;
    if (keys.length==1) switch ([keys characterAtIndex:0]) {
        case NSUpArrowFunctionKey: [self stepFaster:YES]; return;
        case NSDownArrowFunctionKey: [self stepFaster:NO]; return;
    }
    [super keyDown:event];
}
@end
