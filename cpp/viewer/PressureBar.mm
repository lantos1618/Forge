#import "PressureBar.h"
#import "Viewport.h"
#import <QuartzCore/QuartzCore.h>
#include "PressureScale.hpp"
#include <stdexcept>

namespace {
using namespace viewer::pressure;
using cad::mechanism::Config;
using cad::mechanism::State;
constexpr CGFloat panelHeight=73, topRow=43, valueY=9, labelHeight=18, pad=12;
constexpr CGFloat scaleLeft=284, scaleWidth=180, scaleY=49, scaleHeight=7, markerWidth=3;
constexpr CGFloat offsetLeft=350, sliderWidth=120, buttonWidth=78;
constexpr float maxOffset=0.99f;
constexpr auto badGeometry="Invalid chamber visualisation coordinates";
NSString *const chamber=@"chamber", *const baseKey=@"base", *const normalKey=@"sliceNormal", *const nameKey=@"name";
NSString *const title=@"Pressure", *const zero=@"0", *const maxFormat=@"%g bar abs";
NSString *const values=@"Uniform   %.2f bar abs    %.2f cm³    %.0f K    %.2f N";
NSString *const heat=@"   +%.2f J", *const named=@"%@    %@", *const lineBreak=@"\n";
NSString *const help=@"Uniform pressure in a sealed chamber. The colour follows the solver's absolute pressure. The legend marker and readout follow the first chamber.";
NSString *const offsetTip=@"Move the lengthwise slice across the bore. Positive offsets follow the slice normal.";
NSString *const centreTip=@"Centre the slice", *const offsetFormat=@"%.1f mm";
NSArray<NSString *> *const labels=@[@"Off",@"3D",@"Slice"];
simd_float3 point(NSArray *a) {
    if (a.count!=3) throw std::invalid_argument(badGeometry);
    simd_float3 v{[a[0] floatValue],[a[1] floatValue],[a[2] floatValue]};
    if (!std::isfinite(simd_length_squared(v))) throw std::invalid_argument(badGeometry);
    return v;
}
}

@implementation PressureBar {
    __weak Viewport *_view;
    NSSegmentedControl *_modes;
    NSSlider *_slice;
    NSButton *_centre;
    NSTextField *_values, *_high;
    CALayer *_marker;
    NSArray *_joints;
    std::vector<Cylinder> _chambers;
    std::vector<PressureField> _fields;
    double _maxBar;
}

- (instancetype)initWithPanel:(NSView *)panel viewport:(Viewport *)view {
    if (!(self=[super init])) return nil;
    _panel=panel;
    _view=view;
    [panel setFrameSize:NSMakeSize(panel.frame.size.width,panelHeight)];
    auto label=[&](NSString *text,CGFloat x,CGFloat y,CGFloat width) {
        auto field=[NSTextField labelWithString:text];
        field.frame=NSMakeRect(x,y,width,labelHeight);
        field.font=[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
        field.textColor=NSColor.labelColor;
        field.lineBreakMode=NSLineBreakByTruncatingTail;
        [panel addSubview:field];
        return field;
    };
    label(title,pad,topRow,70).toolTip=help;
    _modes=[NSSegmentedControl segmentedControlWithLabels:labels trackingMode:NSSegmentSwitchTrackingSelectOne
        target:self action:@selector(modeChanged:)];
    _modes.frame=NSMakeRect(80,topRow-4,168,26);
    _modes.segmentDistribution=NSSegmentDistributionFillEqually;
    _modes.accessibilityLabel=title;
    _modes.selectedSegment=NSInteger(PressureMode::Volume);
    _modes.toolTip=help;
    [panel addSubview:_modes];
    label(zero,scaleLeft-14,topRow,12);
    _high=label(maxFormat,scaleLeft+scaleWidth+8,topRow,82);
    auto ramp=[CAGradientLayer layer];
    ramp.frame=NSMakeRect(scaleLeft,scaleY,scaleWidth,scaleHeight);
    ramp.cornerRadius=scaleHeight/2;
    ramp.startPoint=CGPointMake(0,0.5);
    ramp.endPoint=CGPointMake(1,0.5);
    auto colors=[NSMutableArray array];
    for (auto c:palette) {
        c/=channelMax;
        [colors addObject:(id)[NSColor colorWithSRGBRed:c.x green:c.y blue:c.z alpha:1].CGColor];
    }
    ramp.colors=colors;
    [panel.layer addSublayer:ramp];
    _marker=[CALayer layer];
    _marker.backgroundColor=NSColor.whiteColor.CGColor;
    _marker.cornerRadius=markerWidth/2;
    [panel.layer addSublayer:_marker];
    _values=label(title,pad,valueY,offsetLeft-pad);
    _slice=[NSSlider sliderWithValue:0 minValue:-maxOffset maxValue:maxOffset target:self action:@selector(moveSlice:)];
    _slice.frame=NSMakeRect(offsetLeft,valueY,sliderWidth,labelHeight);
    _slice.controlSize=NSControlSizeSmall;
    _slice.continuous=YES;
    _slice.toolTip=_slice.accessibilityLabel=offsetTip;
    [panel addSubview:_slice];
    _centre=[NSButton buttonWithTitle:zero target:self action:@selector(moveSlice:)];
    _centre.frame=NSMakeRect(offsetLeft+sliderWidth,valueY-3,buttonWidth,24);
    _centre.font=[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
    _centre.contentTintColor=NSColor.systemTealColor;
    _centre.bordered=NO;
    _centre.toolTip=centreTip;
    [panel addSubview:_centre];
    [self clear];
    return self;
}
- (void)clear {
    _panel.hidden=YES;
    _chambers.clear();
    _fields.clear();
    _joints=nil;
    [_view applyPressure:_fields];
}
- (void)load:(const Config&)config joints:(NSArray *)joints {
    [self clear];
    _joints=joints;
    _maxBar=defaultMaxBar;
    for (std::size_t i=0;i<config.joints.size();++i) {
        const auto& link=config.joints[i];
        if (!link.chamber) continue;
        const auto& spec=*link.chamber;
        NSDictionary *props=joints[i][chamber];
        simd_float3 axis=simd_normalize(simd_float3{float(link.axis.x),float(link.axis.y),float(link.axis.z)});
        const auto normal=point(props[normalKey]);
        if (!std::isfinite(simd_length(axis)) || !(simd_length(simd_cross(axis,normal))>0))
            throw std::invalid_argument(badGeometry);
        const auto perpendicular=simd_normalize(normal-axis*simd_dot(axis,normal));
        _chambers.push_back({i,link.a,point(props[baseKey]),axis,perpendicular,spec.bore*mmPerMetre/2});
        _maxBar=std::max(_maxBar,std::ceil(spec.pressure/paPerBar));
    }
    _panel.hidden=_chambers.empty();
    if (!_panel.hidden) [self modeChanged:nil];
}
- (void)modeChanged:(id)sender {
    _view.pressureMode=PressureMode(_modes.selectedSegment);
    const bool sliced=_view.pressureMode==PressureMode::Slice;
    _slice.hidden=_centre.hidden=!sliced;
    const auto width=sliced?offsetLeft-pad:_panel.bounds.size.width-2*pad;
    [_values setFrameSize:NSMakeSize(width,labelHeight)];
    _values.alignment=sliced?NSTextAlignmentLeft:NSTextAlignmentCenter;
    [self moveSlice:nil];
}
- (void)moveSlice:(id)sender {
    if (sender==_centre) _slice.doubleValue=0;
    _view.sliceFraction=_slice.floatValue;
    if (!_chambers.empty()) _centre.title=[NSString stringWithFormat:offsetFormat,_chambers.front().radius*_slice.doubleValue];
}
- (void)update:(const State&)state poses:(const std::vector<simd_float4x4>&)poses {
    if (_chambers.empty()) return;
    // Keep one common scale. Expand only for new pressure highs.
    for (const auto& c:_chambers) _maxBar=std::max(_maxBar,std::ceil(state.joints[c.joint].pressure/paPerBar));
    _fields.clear();
    auto lines=[NSMutableArray array];
    for (const auto& c:_chambers) {
        const auto& j=state.joints[c.joint];
        const auto pose=poses[c.body];
        const double p=j.pressure/paPerBar;
        _fields.push_back({c.origin(pose),c.direction(pose,c.axis),c.direction(pose,c.normal),
            color(p/_maxBar),float(c.radius),float(c.length(j.volume))});
        NSString *line=[NSString stringWithFormat:values,p,j.volume*cubicCmPerCubicM,j.temperature,j.gasForce];
        if (j.heatAdded>0) line=[line stringByAppendingFormat:heat,j.heatAdded];
        if (lines.count==0) _values.stringValue=line;
        [lines addObject:[NSString stringWithFormat:named,_joints[c.joint][nameKey],line]];
    }
    _values.toolTip=[lines componentsJoinedByString:lineBreak];
    _high.stringValue=[NSString stringWithFormat:maxFormat,_maxBar];
    const auto ratio=state.joints[_chambers.front().joint].pressure/(paPerBar*_maxBar);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _marker.frame=NSMakeRect(scaleLeft+ratio*scaleWidth-markerWidth/2,scaleY-4,markerWidth,scaleHeight+8);
    [CATransaction commit];
    [_view applyPressure:_fields];
}
@end
