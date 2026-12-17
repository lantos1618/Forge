#import "PressureBar.h"
#import "Viewport.h"
#import <QuartzCore/QuartzCore.h>
#include "PressureScale.hpp"
#include "AirDisplay.hpp"
#include <stdexcept>

namespace {
using namespace viewer::pressure;
using cad::mechanism::Config;
using cad::mechanism::State;
constexpr CGFloat panelHeight=73, topRow=43, valueY=9, labelHeight=18, pad=12;
constexpr CGFloat scaleLeft=284, scaleWidth=180, scaleY=49, scaleHeight=7, markerWidth=3;
constexpr CGFloat offsetLeft=350, sliderWidth=120, buttonWidth=78;
constexpr float maxOffset=0.99f;
constexpr CGFloat valveRow=36, valveLeft=203, valveWidth=181;
constexpr double gramsPerKg=1.e3, micronsPerMetre=1.e6;
constexpr double mgPerKg=1.e6;
constexpr CGFloat airRow=29, airLabelWidth=242, airRampLeft=344, airRampWidth=120;
constexpr CGFloat airY=panelHeight+valveRow, airLegendWidth=50;
constexpr double halfFlowUnit=0.005;
double gramsPerSecond(double flow) {
    const auto grams=flow*gramsPerKg;
    return std::abs(grams)<halfFlowUnit ? 0 : grams;
}
constexpr double legendIncrementBar=0.1, halfReadoutBar=0.005;
enum class PilotMode : NSInteger { Supply, Vent };
struct Passage {
    simd_float3 base,axis;
    float length,radius,inner;
    bool follow,square;
};
NSString *const axisKey=@"axis", *const lengthKey=@"length", *const radiusKey=@"radius";
NSString *const innerKey=@"innerRadius", *const followKey=@"followPilot", *const squareKey=@"square";
NSArray<NSString *> *const connections=@[@"Supply  S",@"Vent  V"];
NSString *const pilotTitle=@"Pilot connection";
NSString *const switchHelp=@"Switch the pilot between supply and atmosphere. The shuttle responds to pressure.";
NSString *const pilotHelp=@"The marker follows the pilot. The annulus, side port and cylinder share one pressure. Hover over the values for details.";
NSString *const valveValues=@"Pilot %.2f  Cylinder %.2f bar abs  Lip %.0f µm";
NSString *const outletFormat=@"Outlet %.2f  Peak %.2f bar abs";
NSString *const airTitle=@"Air Δp", *const below=@"−%g", *const above=@"+%g bar";
NSString *const airHelp=@"Blue is below ambient pressure, red is above. The symmetric asinh scale expands small pressure changes near ambient. Arrows show velocity projected into the view or the slice. Solid cells are blank.";
NSString *const airDetails=@"Outlet pressure and peak since reset\nGrid %u × %u × %u   %.2f mm/cell    Maximum speed %.2f m/s\nNet since reset    %.3f mg through outlet    %.3f mg through outer boundary\nAir in grid    %.3f mg    Initial    %.3f mg";
NSString *const feedFormat=@"Inlet %.2f    Lip %.2f    Exhaust %.2f g/s";
NSString *const ventFormat=@"Pilot %.2f    Main %.2f g/s    Peaks %.2f / %.2f";
NSString *const ventHelp=@"Current pilot and main exhaust rates, then peak outward rates in the same order, in grams per second. Negative flow means incoming air.";
NSString *const inletHelp=@"Supply to pilot, past the lip into the ram and out the main exhaust, in grams per second.";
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
    NSSegmentedControl *_modes,*_connection;
    NSSlider *_slice;
    NSButton *_centre;
    NSTextField *_values, *_high, *_flows, *_title;
    CALayer *_marker;
    NSArray *_joints;
    std::vector<Cylinder> _chambers;
    std::vector<PressureField> _fields;
    std::vector<Passage> _passages;
    NSTextField *_outlet,*_airTitle,*_below,*_above;
    CAGradientLayer *_airRamp;
    double _airRange;
    std::optional<cad::qev::Spec> _valve;
    double _cylinderLength;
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
    _title=label(title,pad,topRow,70);
    _connection=[NSSegmentedControl segmentedControlWithLabels:connections trackingMode:NSSegmentSwitchTrackingSelectOne
        target:self action:@selector(changePilot:)];
    _connection.frame=NSMakeRect(pad,panelHeight, valveWidth,26);
    _connection.segmentDistribution=NSSegmentDistributionFillEqually;
    _connection.accessibilityLabel=pilotTitle;
    _connection.toolTip=switchHelp;
    [panel addSubview:_connection];
    _flows=label(title,valveLeft,panelHeight+4,panel.frame.size.width-valveLeft-pad);
    _flows.alignment=NSTextAlignmentCenter;
    _outlet=label(title,pad,airY,airLabelWidth);
    _airTitle=label(airTitle,pad+airLabelWidth,airY,airLegendWidth);
    _below=label(zero,airRampLeft-airLegendWidth-pad/2,airY,airLegendWidth);
    _below.alignment=NSTextAlignmentRight;
    _above=label(zero,airRampLeft+airRampWidth+pad/2,airY,airLegendWidth+pad);
    _airTitle.toolTip=_below.toolTip=_above.toolTip=airHelp;
    _airRamp=[CAGradientLayer layer];
    _airRamp.frame=NSMakeRect(airRampLeft,airY+(labelHeight-scaleHeight)/2,airRampWidth,scaleHeight);
    _airRamp.cornerRadius=scaleHeight/2;
    _airRamp.startPoint=CGPointMake(0,0.5);
    _airRamp.endPoint=CGPointMake(1,0.5);
    auto airColors=[NSMutableArray array];
    for (auto c:viewer::air::palette)
        [airColors addObject:(id)[NSColor colorWithSRGBRed:c.x green:c.y blue:c.z alpha:1].CGColor];
    _airRamp.colors=airColors;
    [panel.layer addSublayer:_airRamp];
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
    _passages.clear();
    _airRange=viewer::air::rangePa;
    [_view applyAir:nullptr range:0];
    _valve.reset();
    _joints=nil;
    [_view applyPressure:_fields];
}
- (void)changePilot:(NSSegmentedControl *)sender {
    if (self.selectSupply) self.selectSupply(sender.selectedSegment==NSInteger(PilotMode::Supply));
}
- (void)load:(const Config&)config joints:(NSArray *)joints passages:(NSArray *)passages {
    [self clear];
    _joints=joints;
    _maxBar=defaultMaxBar;
    _valve=config.quickExhaust;
    _connection.hidden=_flows.hidden=!_valve;
    _title.toolTip=_modes.toolTip=_valve ? pilotHelp : help;
    const auto height=panelHeight+(_valve ? valveRow : 0)+(config.outlet ? airRow : 0);
    [_panel setFrameSize:NSMakeSize(_panel.frame.size.width,height)];
    _outlet.hidden=_airTitle.hidden=_below.hidden=_above.hidden=_airRamp.hidden=!config.outlet;
    if (_valve) {
        const auto& link=config.joints.at(_valve->cylinder);
        if (!link.chamber) throw std::invalid_argument(badGeometry);
        _cylinderLength=link.chamber->initialLength;
        _airRange=std::max(_airRange,_valve->supply-link.chamber->backPressure);
        _maxBar=std::max(_maxBar,std::ceil(_valve->supply/paPerBar));
        for (NSDictionary *entry in passages) {
            _passages.push_back({point(entry[baseKey]),point(entry[axisKey]),
                [entry[lengthKey] floatValue],[entry[radiusKey] floatValue],[entry[innerKey] floatValue],
                bool([entry[followKey] boolValue]),bool([entry[squareKey] boolValue])});
        }
    }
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
    for (const auto& c:_chambers) {
        const auto p=state.joints[c.joint].pressure/paPerBar;
        if (p>_maxBar+halfReadoutBar) _maxBar=std::ceil(p/legendIncrementBar)*legendIncrementBar;
    }
    _fields.clear();
    auto lines=[NSMutableArray array];
    const float sliceRadius=_valve ? float(_chambers.front().radius) : 0;
    for (const auto& c:_chambers) {
        const auto& j=state.joints[c.joint];
        const auto pose=poses[c.body];
        const double p=j.pressure/paPerBar;
        const auto hue=color(p/_maxBar), normal=c.direction(pose,c.normal);
        double length=c.length(j.volume);
        if (_valve && c.joint==_valve->cylinder) {
            // The working volume also includes the passages. Only the ram
            // stroke changes the height of the gas in the cylinder itself.
            length=(_cylinderLength+j.position)*mmPerMetre;
            const auto lift=std::max(0.,-state.joints[_valve->pilot].position)*mmPerMetre;
            for (const auto& duct:_passages) {
                const auto axial=duct.follow ? float(lift) : 0.f;
                const auto base=simd_mul(pose,simd_make_float4(duct.base-duct.axis*axial,1)).xyz;
                _fields.push_back({base,c.direction(pose,duct.axis),normal,hue,duct.radius,
                    duct.length+axial,duct.inner,sliceRadius,unsigned(duct.square)});
            }
        }
        _fields.push_back({c.origin(pose),c.direction(pose,c.axis),normal,hue,float(c.radius),float(length),0,sliceRadius});
        NSString *line=[NSString stringWithFormat:values,p,j.volume*cubicCmPerCubicM,j.temperature,j.gasForce];
        if (j.heatAdded>0) line=[line stringByAppendingFormat:heat,j.heatAdded];
        if (!_valve && lines.count==0) _values.stringValue=line;
        [lines addObject:[NSString stringWithFormat:named,_joints[c.joint][nameKey],line]];
    }
    if (const auto& q=state.quickExhaust) {
        _connection.selectedSegment=NSInteger(q->supplying?PilotMode::Supply:PilotMode::Vent);
        _values.stringValue=[NSString stringWithFormat:valveValues,
            state.joints[_valve->pilot].pressure/paPerBar,state.joints[_valve->cylinder].pressure/paPerBar,
            q->lipGap*micronsPerMetre];
        if (const auto& air=state.air) {
            const double magnitude=std::max(air->ambient,air->peakPressure-air->ambient);
            if (magnitude>_airRange) _airRange=std::ceil(magnitude/paPerBar)*paPerBar;
            _below.stringValue=[NSString stringWithFormat:below,_airRange/paPerBar];
            _above.stringValue=[NSString stringWithFormat:above,_airRange/paPerBar];
            _outlet.stringValue=[NSString stringWithFormat:outletFormat,
                air->outletPressure/paPerBar,air->peakPressure/paPerBar];
            _outlet.toolTip=[NSString stringWithFormat:airDetails,
                air->grid.width,air->grid.width,air->grid.depth,air->grid.spacing*mmPerMetre,
                air->peakSpeed,air->portMass*mgPerKg,air->boundaryMass*mgPerKg,
                air->mass*mgPerKg,air->initialMass*mgPerKg];
            [_view applyAir:&*air range:float(_airRange)];
        }
        _flows.toolTip=q->supplying ? inletHelp : ventHelp;
        _flows.stringValue=q->supplying ?
            [NSString stringWithFormat:feedFormat,gramsPerSecond(q->inletFlow),gramsPerSecond(q->transferFlow),gramsPerSecond(q->exhaustFlow)] :
            [NSString stringWithFormat:ventFormat,gramsPerSecond(q->ventFlow),gramsPerSecond(q->exhaustFlow),
                gramsPerSecond(q->peakVentFlow),gramsPerSecond(q->peakExhaustFlow)];
    }
    _values.toolTip=[lines componentsJoinedByString:lineBreak];
    _high.stringValue=[NSString stringWithFormat:maxFormat,_maxBar];
    const auto source=_valve ? _valve->pilot : _chambers.front().joint;
    const auto ratio=state.joints[source].pressure/(paPerBar*_maxBar);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _marker.frame=NSMakeRect(scaleLeft+ratio*scaleWidth-markerWidth/2,scaleY-4,markerWidth,scaleHeight+8);
    [CATransaction commit];
    [_view applyPressure:_fields];
}
@end
