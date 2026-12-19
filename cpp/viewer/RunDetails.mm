#import "RunDetails.h"
#import "Schema.h"
#include <algorithm>
#include <cmath>
#include <vector>

namespace {
constexpr CGFloat inset=16, gutter=207, rowHeight=27, header=38, tabHeight=24;
constexpr CGFloat nameWidth=81, rightPad=9, pointRadius=2.6, plotInset=6, lineWidth=1.25;
constexpr CGFloat textSize=11, titleSize=12, textHeight=16, division=1, colourScale=255;
constexpr unsigned white=0xe6edf5, muted=0xafbdcd, separator=0x38424e, cursor=0x2bdbdf;
constexpr unsigned palette[]={0x4bded0,0xf7b96a,0x95baff,0xd69de7,0x75cf96,0xf49087,0x85d7ff};
constexpr double toMPa=1e-6,toMM2=1e6;
constexpr double toPercent=100;
constexpr CGFloat compareWidth=104, dashPattern[]={4,3}, referenceOpacity=0.68;
NSString *const referenceLabel=@"Previous run", *const referenceHint=@"Dashed traces show the previous trajectory at the same simulated times.";
constexpr NSInteger states=0, inputs=1;
NSString *const stateTitle=@"State", *const inputTitle=@"Inputs", *const modeTitle=@"Timeline details";
NSString *const frameTitle=@"Frame %ld of %lu", *const stateHint=@"Per-row scales. Drag a trace to inspect a frame.";
NSString *const inputHint=@"Dots mark input changes. Click a dot to inspect the first frame using that value.";
NSString *const valueFormat=@"%.4g%@", *const blank=@"", *const space=@" ", *const dash=@"—";
NSString *const grip=@"gripNm", *const grabbed=@"grabbed", *const heatAdded=@"heatAdded", *const flow=@"flow";
NSString *const count=@"count", *const choice=@"choice", *const timeSeparator=@"   ·   ";
NSString *const hand=@"Hand torque", *const torqueUnit=@" N·m", *const newtons=@" N";
NSDictionary *const controlNames=@{@"throttlePct":@"Throttle",@"loadMilliNm":@"Brake load",@"loadNm":@"Brake load",
    @"heatJ":@"Heat setting",@"advanceDeg":@"Advance",@"driveN":@"Drive force",
    @"spark":@"Spark",@"bore":@"Bore",@"stress":@"Stress overlay"};
NSDictionary *const controlUnits=@{@"throttlePct":@" %",@"loadMilliNm":@" mN·m",@"loadNm":torqueUnit,
    @"heatJ":@" J",@"advanceDeg":@"°",@"driveN":newtons};
struct Track {
    NSString *key,*label,*suffix;
    double multiplier=1;
    NSDictionary *control=nil;
};
const Track metrics[]={
    {field::peakPressure,@"Peak pressure",@""}, {field::meanReacted,@"Reacted",@" %",toPercent},
    {field::rpm,@"Speed",@" rpm"}, {field::pressure,@"Pressure",@" bar abs"},
    {field::temperature,@"Temperature",@" K"}, {field::torque,@"Gas torque",torqueUnit},
    {field::mm,@"Travel",@" mm"}, {field::velocity,@"Velocity",@" m/s"},
    {field::spring,@"Spring",newtons}, {field::stop,@"Stop",newtons}, {field::peak,@"Peak force",newtons},
    {field::stress,@"Peak stress",@" MPa",toMPa}, {field::opening,@"Opening",@" mm²",toMM2},
    {heatAdded,@"Heat added",@" J"}, {flow,@"Net outflow",@" kg/s"}
};
NSColor *color(unsigned rgb) {
    return [NSColor colorWithSRGBRed:(rgb>>16)/colourScale green:((rgb>>8)&255)/colourScale
        blue:(rgb&255)/colourScale alpha:1];
}
NSDictionary *inputValues(NSDictionary *sample) {
    return sample[field::checkpoint][field::inputs] ?: sample[field::inputs];
}
NSNumber *read(const Track& t,NSDictionary *sample) {
    return t.control ? (inputValues(sample)[t.key] ?: t.control[field::value]) : sample[t.key];
}
NSString *valueText(const Track& t,NSDictionary *sample) {
    auto value=read(t,sample);
    if (!value) return dash;
    NSArray *options=t.control[field::options];
    if (value.unsignedIntegerValue<options.count) return options[value.unsignedIntegerValue];
    return [NSString stringWithFormat:valueFormat,value.doubleValue*t.multiplier,t.suffix];
}
void text(NSString *string,NSRect area,NSColor *ink,BOOL alignRight=NO) {
    auto font=alignRight ? [NSFont monospacedDigitSystemFontOfSize:textSize weight:NSFontWeightMedium] :
        [NSFont systemFontOfSize:textSize weight:NSFontWeightMedium];
    NSMutableParagraphStyle *style=[NSMutableParagraphStyle new];
    style.alignment=alignRight ? NSTextAlignmentRight : NSTextAlignmentLeft;
    style.lineBreakMode=NSLineBreakByTruncatingTail;
    [string drawInRect:area withAttributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:ink,
        NSParagraphStyleAttributeName:style}];
}
}

@implementation RunDetails {
    NSSegmentedControl *_tabs;
    NSButton *_compare;
    NSArray<NSDictionary *> *_samples,*_reference;
    std::vector<Track> _states,_inputs;
    NSMutableIndexSet *_events;
    __weak NSDictionary *_last;
    NSInteger _index;
    double _ms,_end;
    BOOL _dragging;
}
+ (CGFloat)rulerOffset { return gutter-inset; }
- (BOOL)isFlipped { return YES; }
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {
        _tabs=[NSSegmentedControl segmentedControlWithLabels:@[stateTitle,inputTitle]
            trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(changeTab:)];
        _tabs.font=[NSFont systemFontOfSize:titleSize weight:NSFontWeightMedium];
        _tabs.frame=NSMakeRect(inset,(header-tabHeight)/2,gutter-2*inset,tabHeight);
        _tabs.accessibilityLabel=modeTitle;
        _tabs.selectedSegment=states;
        [self addSubview:_tabs];
        _compare=[NSButton checkboxWithTitle:referenceLabel target:self action:@selector(compare:)];
        _compare.frame=NSMakeRect(gutter,(header-tabHeight)/2,compareWidth,tabHeight);
        _compare.font=[NSFont systemFontOfSize:textSize];
        _compare.toolTip=referenceHint;
        _compare.hidden=YES;
        _compare.state=NSControlStateValueOn;
        [self addSubview:_compare];
        self.hidden=YES;
    }
    return self;
}
- (void)load:(NSArray<NSDictionary *> *)samples controls:(NSArray<NSDictionary *> *)controls {
    _samples=samples;
    _reference=nil;
    _compare.hidden=YES;
    _last=nil;
    _events=[NSMutableIndexSet indexSet];
    _states.clear();
    _inputs.clear();
    NSDictionary *first=samples.firstObject;
    for (const Track& track:metrics) {
        if (first[field::volumeData] && [track.key isEqual:field::mm] && !first[field::velocity] && !first[field::load]) continue;
        if (first[track.key]) _states.push_back(track);
    }
    for (NSDictionary *spec in controls) {
        if (![spec[field::live] boolValue]) continue;
        NSString *key=spec[field::key], *unit=spec[field::unit];
        NSString *suffix=controlUnits[key];
        if (!suffix) suffix=(!unit.length || [unit isEqual:count] || [unit isEqual:choice])
            ? blank : [space stringByAppendingString:unit];
        _inputs.push_back({key,controlNames[key] ?: key,suffix,1,spec});
    }
    if (first[grip]) _inputs.push_back({grip,hand,torqueUnit});
    [_tabs setEnabled:!_inputs.empty() forSegment:inputs];
    if (_inputs.empty()) _tabs.selectedSegment=states;
    [self changeTab:nil];
}
- (void)compare:(id)sender { self.needsDisplay=YES; }
- (void)keepReferenceFrom:(NSUInteger)index {
    // Retain one scalar comparison only. Mesh buffers, audio and the old
    // future's solver snapshots are released when the branch is accepted.
    NSMutableArray *trace=[NSMutableArray array];
    for (NSUInteger i=index;i<_samples.count;++i) {
        auto sample=_samples[i];
        NSMutableDictionary *row=[NSMutableDictionary dictionary];
        row[field::ms]=sample[field::ms];
        row[field::inputs]=inputValues(sample);
        row[grip]=sample[grip];
        for (const Track& track:_states) row[track.key]=sample[track.key];
        [trace addObject:row];
    }
    _reference=trace;
    _compare.hidden=trace.count<2;
}
- (NSIndexSet *)changes {
    if (_last==_samples.lastObject) return _events;
    _last=_samples.lastObject;
    [_events removeAllIndexes];
    // Count solved instants, not mouse events. A continuous drag may have
    // been coalesced by the worker into one accepted patch for this tick.
    for (NSUInteger i=1;i<_samples.count;++i) {
        NSDictionary *a=_samples[i-1], *b=_samples[i];
        NSDictionary *prior=inputValues(a), *next=inputValues(b);
        if ((prior && next && ![prior isEqual:next]) || [a[grabbed] boolValue]!=[b[grabbed] boolValue])
            [_events addIndex:i];
    }
    return _events;
}
- (void)changeTab:(id)sender {
    const BOOL showInputs=_tabs.selectedSegment==inputs;
    const auto rows=showInputs ? _inputs.size() : _states.size();
    self.toolTip=showInputs ? inputHint : stateHint;
    [self setFrameSize:NSMakeSize(NSWidth(self.frame),header+rows*rowHeight)];
    if (_resized) _resized();
    self.needsDisplay=YES;
}
- (void)showIndex:(NSInteger)index time:(double)ms end:(double)endMs {
    _index=index;
    _ms=ms;
    _end=endMs;
    if (_reference && [_reference.lastObject[field::ms] doubleValue]<[_samples.firstObject[field::ms] doubleValue]) {
        _reference=nil;
        _compare.hidden=YES;
    }
    if (!self.hidden) self.needsDisplay=YES;
}
- (void)drawRect:(NSRect)dirty {
    if (_index<0 || _index>=(NSInteger)_samples.count) return;
    const auto& tracks=_tabs.selectedSegment==inputs ? _inputs : _states;
    NSDictionary *current=_samples[_index];
    CGFloat right=NSWidth(self.bounds)-inset;
    const auto start=[_samples.firstObject[field::ms] doubleValue], span=_end-start;
    auto x=[=](double ms){return span>0 ? gutter+(right-gutter)*(ms-start)/span : gutter;};
    NSString *summary=[NSString stringWithFormat:frameTitle,(long)_index+1,(unsigned long)_samples.count];
    NSString *state=current[field::stroke] ?: current[field::analysis];
    if (state.length) summary=[@[state,summary] componentsJoinedByString:timeSeparator];
    const auto titleX=gutter+(_compare.hidden ? 0 : compareWidth);
    text(summary,NSMakeRect(titleX,(header-textHeight)/2,right-titleX,textHeight),color(muted),YES);
    NSArray *reference=_compare.state==NSControlStateValueOn ? _reference : nil;
    auto path=[NSBezierPath bezierPath];
    path.lineWidth=lineWidth;
    path.lineJoinStyle=NSLineJoinStyleRound;
    for (size_t row=0;row<tracks.size();++row) {
        const auto& track=tracks[row];
        const CGFloat top=header+row*rowHeight, labelY=top+(rowHeight-textHeight)/2;
        [color(separator) setFill];
        NSRectFill(NSMakeRect(inset,top,right-inset,division));
        NSColor *ink=color(palette[row%std::size(palette)]);
        text(track.label,NSMakeRect(inset,labelY,nameWidth,textHeight),color(white));
        text(valueText(track,current),NSMakeRect(inset+nameWidth,labelY,gutter-nameWidth-inset-rightPad,textHeight),ink,YES);
        double lo=read(track,current).doubleValue,hi=lo;
        for (NSDictionary *sample in _samples) {
            double v=read(track,sample).doubleValue;
            lo=std::min(v,lo); hi=std::max(v,hi);
        }
        for (NSDictionary *sample in reference) {
            const auto ms=[sample[field::ms] doubleValue];
            if (ms<start || ms>_end) continue;
            double v=read(track,sample).doubleValue;
            lo=std::min(v,lo); hi=std::max(v,hi);
        }
        auto y=[=](double v){return top+plotInset+(rowHeight-2*plotInset)*(hi>lo ? (hi-v)/(hi-lo) : 0.5);};
        auto dot=[&](CGFloat px,CGFloat py) {
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(px-pointRadius,py-pointRadius,pointRadius*2,pointRadius*2)] fill];
        };
        if (reference.count && span>0) {
            auto prior=[NSBezierPath bezierPath];
            [prior setLineDash:dashPattern count:std::size(dashPattern) phase:0];
            double last=0;
            for (NSDictionary *sample in reference) {
                const auto ms=[sample[field::ms] doubleValue];
                if (ms<start) continue;
                if (ms>_end) break;
                const auto v=read(track,sample).doubleValue;
                auto point=NSMakePoint(x(ms),y(v));
                if (prior.isEmpty) [prior moveToPoint:point];
                else {
                    if (track.control) [prior lineToPoint:NSMakePoint(point.x,y(last))];
                    [prior lineToPoint:point];
                }
                last=v;
            }
            [[color(white) colorWithAlphaComponent:referenceOpacity] setStroke];
            [prior stroke];
        }
        [ink setStroke];
        [ink setFill];
        [path removeAllPoints];
        double previous=read(track,_samples.firstObject).doubleValue;
        [path moveToPoint:NSMakePoint(gutter,y(previous))];
        for (NSDictionary *sample in _samples) {
            const double v=read(track,sample).doubleValue;
            if (track.control && previous==v) continue;
            const CGFloat px=x([sample[field::ms] doubleValue]);
            if (track.control) {
                [path lineToPoint:NSMakePoint(px,y(previous))];
                dot(px,y(v));
            }
            [path lineToPoint:NSMakePoint(px,y(v))];
            previous=v;
        }
        if (span>0) [path lineToPoint:NSMakePoint(right,y(previous))];
        [path stroke];
        dot(x([current[field::ms] doubleValue]),y(read(track,current).doubleValue));
    }
    [color(cursor) setFill];
    NSRectFill(NSMakeRect(x(_ms),header,division,NSHeight(self.bounds)-header));
}
- (NSRect)plot {
    return NSMakeRect(gutter,header,NSWidth(self.bounds)-gutter-inset,NSHeight(self.bounds)-header);
}
- (void)resetCursorRects { [self addCursorRect:self.plot cursor:NSCursor.pointingHandCursor]; }
- (void)mouseDown:(NSEvent *)event {
    NSPoint p=[self convertPoint:event.locationInWindow fromView:nil];
    _dragging=NSPointInRect(p,NSInsetRect(self.plot,-pointRadius,0));
    if (_dragging) [self mouseDragged:event];
}
- (void)mouseDragged:(NSEvent *)event {
    if (!_dragging || !_seek || !_samples.count) return;
    const NSPoint p=[self convertPoint:event.locationInWindow fromView:nil];
    const double first=[_samples.firstObject[field::ms] doubleValue];
    const double span=_end-first;
    if (span<=0) return;
    const auto offset=std::clamp(p.x-gutter,0.,NSWidth(self.plot));
    double ms=first+span*offset/NSWidth(self.plot);
    const auto row=size_t(std::max(0.,p.y-header)/rowHeight);
    if (_tabs.selectedSegment==inputs && row<_inputs.size() && _inputs[row].control) {
        // Snap to the actual change even when a pixel spans several frames.
        const auto& t=_inputs[row];
        double previous=read(t,_samples.firstObject).doubleValue;
        double nearest=pointRadius*2;
        for (NSDictionary *sample in _samples) {
            const double v=read(t,sample).doubleValue;
            if (v==previous) continue;
            previous=v;
            const double time=[sample[field::ms] doubleValue];
            const auto delta=std::abs((time-first)*NSWidth(self.plot)/span-offset);
            if (delta<nearest) { nearest=delta; ms=time; }
        }
    }
    _seek(ms);
}
- (void)mouseUp:(NSEvent *)event { _dragging=NO; }
@end
