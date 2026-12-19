#import "SlicePanel.h"
#import "Schema.h"
#import "Viewport.h"
#include "ScalarSlice.hpp"

namespace {
using viewer::slice::Section;
using viewer::slice::dimensions;
using viewer::slice::axes;
using viewer::slice::sample;
enum class Scalar { Pressure, Mixture };
constexpr CGFloat panelHeight=353, inset=14, segmentHeight=26, buttonWidth=58, gap=6;
constexpr CGFloat fieldY=1, scaleY=34, rampH=8, rampInset=51, planeY=59;
constexpr CGFloat depthY=95, sliderY=114, sliderH=20, followY=144, followH=20;
constexpr CGFloat cellY=174, pressureY=198, mixY=221, profileTitleY=251;
constexpr CGFloat plotY=273, plotH=50, hintY=330, dividerY=139;
constexpr CGFloat typeSize=12, small=11, line=1, stroke=1.6, dot=3, roundness=4;
constexpr unsigned rampSteps=16, byte=255, maxVolumeAxis=4096;
constexpr unsigned ink=0xe9f0f7, muted=0xabbcd0, cold=0x78baff, warm=0xffba60;
constexpr unsigned violet=0xc2aaff, teal=0x65daca, graphBG=0x151d27, border=0x3c4856;
constexpr double percent=100;
constexpr double right=1, left=0, middle=0.5;
NSString *const planeTitle=@"Section plane", *const fieldTitle=@"Section field";
NSArray *const planeNames=@[@"XZ",@"XY",@"YZ"], *const names=@[@"X",@"Y",@"Z"];
NSString *const pressure=@"Pressure", *const mixture=@"Gas mix", *const fresh=@"Fresh", *const reacted=@"Reacted";
NSString *const zero=@"0", *const upperScale=@"%.3g", *const section=@"%@ layer", *const position=@"%u / %u";
NSString *const follow=@"Follow front", *const trackHint=@"Follow the largest pressure drop between adjacent gas cells along X.";
NSString *const align=@"Align", *const alignHint=@"Look perpendicular to this section.";
NSString *const cellTitle=@"Cell    X %u    Y %u    Z %u", *const pressureValue=@"%.3f";
NSString *const freshFormat=@"Fresh %.1f%%", *const reactedFormat=@"Reacted %.1f%%";
NSString *const along=@"Along X", *const hint=@"Click the slice or graph to probe";
NSString *const depthHint=@"Move the section through the solved grid.";
NSString *const probeSummary=@"%@. Pressure %@. %@. %@.";
NSString *const solid=@"Solid", *const solidSummary=@"%@. Solid.", *const solidHint=@"Select a gas cell for readings";
NSString *const blockedHint=@"No gas along this row";
NSString *const invalid=@"Volume data unavailable";

NSColor *rgb(unsigned hex) {
    return [NSColor colorWithSRGBRed:CGFloat(hex>>16)/byte green:CGFloat((hex>>8)&byte)/byte
                              blue:CGFloat(hex&byte)/byte alpha:1];
}
void caption(NSString *text,CGFloat x,CGFloat y,unsigned colour,CGFloat anchor=left,CGFloat size=typeSize) {
    auto font=[NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightMedium];
    NSDictionary *style=@{NSFontAttributeName:font,NSForegroundColorAttributeName:rgb(colour)};
    [text drawAtPoint:NSMakePoint(std::round(x-anchor*[text sizeWithAttributes:style].width),y) withAttributes:style];
}

bool vectorOfNumbers(NSArray *v) {
    if (![v isKindOfClass:NSArray.class] || v.count!=dimensions) return false;
    for (NSNumber *x in v) if (![x isKindOfClass:NSNumber.class] || !std::isfinite(x.floatValue)) return false;
    return true;
}
}

@implementation SlicePanel {
    __weak Viewport *_viewport;
    NSSegmentedControl *_field, *_plane;
    NSSlider *_depth;
    NSButton *_follow;
    NSData *_data;
    id _encoded;
    NSGradient *_ramp;
    NSString *_cellText, *_pressureText, *_freshText, *_reactedText;
    Section _section;
    simd_uint3 _probe;
    float _limit, _baseLimit;
    BOOL _trackingPlot, _aligned;
}

- (BOOL)isFlipped { return YES; }
- (instancetype)initWithViewport:(Viewport *)viewport width:(CGFloat)width {
    if (!(self=[super initWithFrame:NSMakeRect(0,0,width,panelHeight)])) return nil;
    self.hidden=YES;
    _viewport=viewport;
    __weak SlicePanel *owner=self;
    viewport.probeSlice=^(simd_uint3 cell){ [owner pin:cell]; };
    const CGFloat span=width-2*inset;
    auto segments=[&](NSArray *items,NSString *title,CGFloat y,CGFloat w) {
        auto c=[NSSegmentedControl segmentedControlWithLabels:items trackingMode:NSSegmentSwitchTrackingSelectOne
                                                     target:self action:@selector(changed:)];
        c.accessibilityLabel=title;
        c.segmentDistribution=NSSegmentDistributionFillEqually;
        c.frame=NSMakeRect(inset,y,w,segmentHeight);
        c.font=[NSFont systemFontOfSize:typeSize weight:NSFontWeightMedium];
        [self addSubview:c];
        return c;
    };
    _field=segments(@[pressure,mixture],fieldTitle,fieldY,span);
    _field.selectedSegment=NSInteger(Scalar::Mixture);
    _plane=segments(planeNames,planeTitle,planeY,span-buttonWidth-gap);
    _plane.selectedSegment=NSInteger(SlicePlane::XZ);
    NSButton *button=[NSButton buttonWithTitle:align target:self action:@selector(face:)];
    button.frame=NSMakeRect(width-inset-buttonWidth,planeY,buttonWidth,segmentHeight);
    button.toolTip=alignHint;
    [self addSubview:button];
    _depth=[NSSlider sliderWithValue:0 minValue:0 maxValue:1 target:self action:@selector(changed:)];
    _depth.frame=NSMakeRect(inset,sliderY,span,sliderH);
    _depth.continuous=YES;
    _depth.toolTip=depthHint;
    [self addSubview:_depth];
    _follow=[NSButton checkboxWithTitle:follow target:self action:@selector(changed:)];
    _follow.frame=NSMakeRect(inset,followY,span,followH);
    _follow.state=NSControlStateValueOn;
    _follow.toolTip=trackHint;
    [self addSubview:_follow];
    return self;
}
// Axis presets and plane controls stay perpendicular to one another.
// Orbiting or choosing Iso releases the camera without losing the probe.
- (void)matchCamera:(NSInteger)preset {
    _aligned=preset!=NSNotFound && preset!=NSInteger(viewer::View::Iso);
    if (!_aligned || !_data) return;
    const SlicePlane plane=preset==NSInteger(viewer::View::Top) ? SlicePlane::XY :
        preset==NSInteger(viewer::View::Right) ? SlicePlane::YZ : SlicePlane::XZ;
    if (_plane.selectedSegment==NSInteger(plane)) return;
    _plane.selectedSegment=NSInteger(plane);
    [self updateSection];
}
- (void)face:(id)sender {
    if (!_alignCamera) return;
    switch (SlicePlane(_plane.selectedSegment)) {
        case SlicePlane::XZ: _alignCamera(viewer::View::Front); break;
        case SlicePlane::XY: _alignCamera(viewer::View::Top); break;
        case SlicePlane::YZ: _alignCamera(viewer::View::Right); break;
    }
}
- (void)clearField {
    _encoded=nil;
    _data=nil;
    self.hidden=YES;
    [_viewport applyScalarSlice:nil shape:{} lowerMM:{} upperMM:{} plane:SlicePlane::XZ
                          layer:0 mixture:NO pressureMax:0 probe:{}];
}
- (void)configure:(NSDictionary *)volume {
    [self clearField];
    const auto previous=_section.shape;
    _section={};
    if (![volume isKindOfClass:NSDictionary.class]) return;
    NSArray *shape=volume[field::shape], *lo=volume[field::lowerMM], *hi=volume[field::upperMM];
    NSNumber *maxP=volume[field::pressureMax];
    if (!vectorOfNumbers(shape) || !vectorOfNumbers(lo) || !vectorOfNumbers(hi) ||
        ![maxP isKindOfClass:NSNumber.class] || !(maxP.floatValue>0 && std::isfinite(maxP.floatValue))) return;
    Section next{};
    for (unsigned d=0;d<dimensions;++d) {
        const double n=[shape[d] doubleValue];
        if (n<1 || n>maxVolumeAxis || std::trunc(n)!=n) return;
        next.shape[d]=unsigned(n);
        next.lower[d]=[lo[d] floatValue];
        next.upper[d]=[hi[d] floatValue];
    }
    if (!simd_equal(previous,next.shape)) _probe=next.shape/2u;
    _section=next;
    _limit=_baseLimit=maxP.floatValue;
}
- (void)displayData:(id)encoded {
    [self displayData:encoded peak:0];
}
- (void)displayData:(id)encoded peak:(float)peak {
    // Reflections can exceed the unobstructed scale. Derive the range
    // from this frame so rewind and direct playback use the same colours.
    const float limit=std::isfinite(peak) ? std::max(_baseLimit,std::ceil(peak)) : _baseLimit;
    if (!_section.shape.x || (_data && _encoded==encoded && _limit==limit)) return;
    _limit=limit;
    NSData *data=[encoded isKindOfClass:NSData.class] ? encoded :
        [encoded isKindOfClass:NSString.class] ? [[NSData alloc] initWithBase64EncodedString:encoded options:0] : nil;
    _section.axis=axes(SlicePlane(_plane.selectedSegment));
    _section.layer=_probe[_section.axis.z];
    if (!data || !_section.valid(data.length)) {
        [self clearField];
        return;
    }
    _data=data;
    _encoded=encoded;
    self.hidden=NO;
    [self updateSection];
}
- (void)pin:(simd_uint3)point {
    if (!_data || simd_any(point>=_section.shape)) return;
    _follow.state=NSControlStateValueOff;
    _probe=point;
    [self updateSection];
}
- (void)changed:(NSControl *)sender {
    if (!_data) return;
    if (sender==_field) _ramp=nil;
    if (sender==_depth) {
        auto normal=_section.axis.z;
        if (!normal) _follow.state=NSControlStateValueOff;
        _probe[normal]=unsigned(std::lround(_depth.doubleValue))-1;
    }
    [self updateSection];
    if (sender==_plane && _aligned) [self face:sender];
}
- (void)updateSection {
    const auto plane=SlicePlane(_plane.selectedSegment);
    _section.axis=axes(plane);
    const unsigned normal=_section.axis.z;
    if (_follow.state==NSControlStateValueOn) {
        // A gas-to-wall transition would otherwise win over a real front.
        // On a flat row, stay on the closest gas cell if the wall moved.
        const auto first=_section.index({0,_probe.y,_probe.z});
        const auto data=_data.bytes;
        auto previous=sample(data,first);
        float steepest=0;
        unsigned best=_probe.x,distance=_section.shape.x;
        for (unsigned x=0;x<_section.shape.x;++x) {
            const auto q=sample(data,first+x);
            if (q.valid() && !q.solid()) {
                const auto gap=std::max(x,_probe.x)-std::min(x,_probe.x);
                if (!steepest && gap<distance) { best=x; distance=gap; }
                const float drop=previous.p-q.p;
                if (x && previous.valid() && !previous.solid() && drop>steepest) {
                    best=x-1;
                    steepest=drop;
                }
            }
            previous=q;
        }
        _probe.x=best;
    }
    _section.layer=_probe[normal];
    _depth.minValue=1;
    _depth.maxValue=_section.shape[normal];
    _depth.integerValue=_section.layer+1;
    _depth.accessibilityLabel=[NSString stringWithFormat:section,names[normal]];
    const BOOL mix=_field.selectedSegment==NSInteger(Scalar::Mixture);
    [_viewport applyScalarSlice:_data shape:_section.shape lowerMM:_section.lower upperMM:_section.upper
                          plane:plane layer:_section.layer mixture:mix pressureMax:_limit probe:_probe];
    _cellText=[NSString stringWithFormat:cellTitle,_probe.x+1,_probe.y+1,_probe.z+1];
    const auto q=sample(_data.bytes,_section.index(_probe));
    if (!q.valid() || q.solid()) {
        _pressureText=_freshText=_reactedText=nil;
        _follow.accessibilityHelp=q.valid() ? [NSString stringWithFormat:solidSummary,_cellText] : invalid;
    } else {
        const auto burnt=std::clamp<double>(q.reacted,0,1);
        _pressureText=[NSString stringWithFormat:pressureValue,q.p];
        _freshText=[NSString stringWithFormat:freshFormat,percent*(1-burnt)];
        _reactedText=[NSString stringWithFormat:reactedFormat,percent*burnt];
        _follow.accessibilityHelp=[NSString stringWithFormat:probeSummary,_cellText,_pressureText,_freshText,_reactedText];
    }
    self.needsDisplay=YES;
}

- (NSRect)plot { return NSMakeRect(inset,plotY,NSWidth(self.bounds)-2*inset,plotH); }
- (void)drawRect:(NSRect)rect {
    if (!_data) return;
    const bool mix=_field.selectedSegment==NSInteger(Scalar::Mixture);
    const CGFloat end=NSWidth(self.bounds)-inset;
    if (!_ramp) {
        NSMutableArray *colours=[NSMutableArray array];
        for (unsigned i=0;i<=rampSteps;++i) {
            const auto c=viewer::slice::color(float(i)/rampSteps,mix);
            [colours addObject:[NSColor colorWithSRGBRed:c.x green:c.y blue:c.z alpha:1]];
        }
        _ramp=[[NSGradient alloc] initWithColors:colours];
    }
    caption(mix ? fresh : zero,inset,scaleY,muted,left,small);
    caption(mix ? reacted : [NSString stringWithFormat:upperScale,_limit],end,scaleY,muted,right,small);
    [_ramp drawInBezierPath:[NSBezierPath bezierPathWithRoundedRect:
        NSMakeRect(rampInset+inset,scaleY+roundness,end-inset-2*rampInset,rampH)
        xRadius:roundness yRadius:roundness] angle:0];
    caption(_depth.accessibilityLabel,inset,depthY,muted);
    caption([NSString stringWithFormat:position,_section.layer+1,_section.shape[_section.axis.z]],end,depthY,ink,right);
    [rgb(border) setFill];
    NSRectFill(NSMakeRect(inset,dividerY,end-inset,line));
    const auto data=_data.bytes;
    const auto q=sample(data,_section.index(_probe));
    if (!q.valid()) {
        caption(invalid,inset,cellY,warm);
        return;
    }
    caption(_cellText,inset,cellY,muted);
    if (q.solid()) {
        caption(solid,inset,pressureY,ink);
        caption(solidHint,inset,mixY,muted);
    } else {
        caption(pressure,inset,pressureY,cold);
        caption(_pressureText,end,pressureY,ink,right);
        caption(_freshText,inset,mixY,violet);
        caption(_reactedText,end,mixY,teal,right);
    }
    caption(along,inset,profileTitleY,muted,left,small);
    caption(pressure,NSMidX(self.bounds),profileTitleY,cold,middle,small);
    caption(reacted,end,profileTitleY,teal,right,small);
    auto plot=self.plot;
    [rgb(graphBG) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:plot xRadius:roundness yRadius:roundness] fill];
    const auto lineStart=_section.index({0,_probe.y,_probe.z});
    const auto width=NSWidth(plot)/_section.shape.x;
    const auto probeX=inset+(_probe.x+middle)*width;
    [rgb(border) setFill];
    unsigned solidCells=0;
    for (unsigned i=0;i<_section.shape.x;) {
        if (!sample(data,lineStart+i).solid()) { ++i; continue; }
        const auto start=i;
        do { ++i; } while (i<_section.shape.x && sample(data,lineStart+i).solid());
        solidCells+=i-start;
        NSRectFill(NSMakeRect(inset+start*width,plotY,(i-start)*width,plotH));
    }
    [rgb(warm) setFill];
    NSRectFill(NSMakeRect(probeX,plotY,line,plotH));
    if (solidCells==_section.shape.x) {
        caption(blockedHint,NSMidX(self.bounds),hintY,muted,middle,small);
        return;
    }
    for (bool fraction:{false,true}) {
        auto trace=[NSBezierPath bezierPath];
        trace.lineWidth=stroke;
        CGFloat probeY=0;
        bool connected=false;
        for (unsigned i=0;i<_section.shape.x;++i) {
            const auto s=sample(data,lineStart+i);
            if (s.solid()) { connected=false; continue; }
            const float level=fraction ? s.reacted : s.p/_limit;
            if (!std::isfinite(level)) return;
            const auto y=plotY+roundness+(1-std::clamp(level,0.f,1.f))*(plotH-2*roundness);
            const auto centre=NSMakePoint(inset+(i+middle)*width,y);
            if (i==_probe.x) probeY=y;
            if (!connected) [trace moveToPoint:NSMakePoint(inset+i*width,y)];
            [trace lineToPoint:centre];
            connected=i+1<_section.shape.x && !sample(data,lineStart+i+1).solid();
            if (!connected) [trace lineToPoint:NSMakePoint(inset+(i+1)*width,y)];
        }
        [rgb(fraction ? teal : cold) set];
        [trace stroke];
        if (!q.solid()) [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(probeX-dot,probeY-dot,2*dot,2*dot)] fill];
    }
    caption(hint,NSMidX(self.bounds),hintY,muted,middle,small);
}
- (void)mouseDown:(NSEvent *)event {
    _trackingPlot=NSPointInRect([self convertPoint:event.locationInWindow fromView:nil],self.plot);
    if (_trackingPlot) [self mouseDragged:event];
}
- (void)mouseDragged:(NSEvent *)event {
    if (!_data || !_trackingPlot) return;
    const CGFloat x=[self convertPoint:event.locationInWindow fromView:nil].x;
    const CGFloat fraction=std::clamp((x-inset)/NSWidth(self.plot),0.,1.);
    auto cell=_probe;
    cell.x=std::min(unsigned(fraction*_section.shape.x),_section.shape.x-1);
    [self pin:cell];
}
- (void)mouseUp:(NSEvent *)event { _trackingPlot=NO; }
@end
