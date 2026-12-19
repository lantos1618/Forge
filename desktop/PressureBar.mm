#import "PressureBar.h"
#import "GasMonitor.h"
#import "PlaybackOptions.h"
#import "Viewport.h"
#import <QuartzCore/QuartzCore.h>
#include "PressureScale.hpp"
#include "AirDisplay.hpp"
#include <array>
#include <stdexcept>

namespace {
using namespace viewer::pressure;
using cad::mechanism::Config;
using cad::mechanism::State;
constexpr CGFloat panelHeight=73, topRow=43, valueY=9, labelHeight=18, pad=12;
constexpr CGFloat fieldWidth=158, modesLeft=178, modesWidth=140, selectorHeight=26, selectorFont=12;
constexpr CGFloat scaleLeft=346, scaleWidth=114, scaleY=49, scaleHeight=7, markerWidth=3;
constexpr CGFloat offsetLeft=350, sliderWidth=120, buttonWidth=78;
constexpr float maxOffset=0.99f;
constexpr CGFloat valveRow=36, valveLeft=203, valveWidth=181, selectorInset=4;
constexpr double gramsPerKg=1.e3, micronsPerMetre=1.e6;
constexpr double mgPerKg=1.e6;
constexpr CGFloat airRow=29, airLabelWidth=242, airLegendWidth=50, airRampWidth=120;
constexpr CGFloat airY=panelHeight+valveRow, airRampLeft=2*pad+airLabelWidth+2*airLegendWidth;
constexpr CGFloat scaleGap=8, zeroWidth=12, zeroGap=2, highWidth=82, markerInset=4;
constexpr CGFloat widgetGap=4, widgetInset=8, widgetLegendGap=5, widgetHighWidth=80;
constexpr CGFloat widgetAirTitle=42, widgetMinWidth=42, widgetMaxWidth=60;
constexpr CGFloat widgetCaptionFont=11, widgetMetricFont=12, widgetCaptionHeight=16;
constexpr CGFloat widgetMetricHeight=labelHeight+widgetCaptionHeight, widgetCentreHeight=24;
constexpr NSUInteger maxMetrics=5;
constexpr double halfFlowUnit=0.005;
double gramsPerSecond(double flow) {
    const auto grams=flow*gramsPerKg;
    return std::abs(grams)<halfFlowUnit ? 0 : grams;
}
constexpr double legendIncrementBar=0.1, halfReadoutBar=0.005;
enum class PilotMode : NSInteger { Supply, Vent };
enum class GasField : NSInteger { Pressure, Temperature };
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
NSString *const valveTemperatures=@"Pilot %.1f K  Cylinder %.1f K  Lip %.0f µm";
NSString *const uniformTemperature=@"%.1f K  %.2f bar abs  %.2f cm³  %.2f N";
NSString *const kelvinFormat=@"%.0f K", *const airKelvin=@"Air ΔT", *const warm=@"+%g K";
NSString *const extrema=@"Air %.1f – %.1f K", *const noAir=@"No air cells";
NSString *const airThermalHelp=@"Temperature change from %.2f K outside the valve. Each fluid cell uses its own pressure and density. Blue is cooler, red is warmer. Arrows show velocity.";
NSString *const chamberThermalHelp=@"Uniform gas temperature in kelvin. The marker follows the first chamber. No solid temperatures are inferred.";
NSString *const pilotThermalHelp=@"Each chamber has one gas temperature. The marker follows the pilot. The annulus and side port share the cylinder temperature.";
NSString *const outletFormat=@"Outlet %.2f  Peak %.2f bar abs";
NSString *const airTitle=@"Air Δp", *const below=@"−%g", *const above=@"+%g bar";
NSString *const airHelp=@"Blue is below ambient pressure, red is above. The symmetric asinh scale expands small pressure changes near ambient. Arrows show velocity projected into the view or the slice. Solid cells are blank.";
NSString *const airDetails=@"Outlet pressure and peak since reset\nGrid %u × %u × %u   %.2f mm/cell    Maximum speed %.2f m/s\nNet since reset    %.3f mg through outlet    %.3f mg through outer boundary\nAir in grid    %.3f mg    Initial    %.3f mg";
NSString *const feedFormat=@"Inlet %.2f    Lip %.2f    Exhaust %.2f g/s";
NSString *const ventFormat=@"Pilot %.2f    Main %.2f g/s    Peaks %.2f / %.2f";
NSString *const ventHelp=@"Current pilot and main exhaust rates, then peak outward rates in the same order, in grams per second. Negative flow means incoming air.";
NSString *const inletHelp=@"Supply to pilot, past the lip into the ram and out the main exhaust, in grams per second.";
NSArray<NSString *> *const feedTitles=@[@"Inlet g/s",@"Lip g/s",@"Exhaust g/s"];
NSArray<NSString *> *const ventTitles=@[@"Pilot g/s",@"Peak pilot",@"Main g/s",@"Peak main"];
NSArray<NSString *> *const pressureTitles=@[@"Pilot",@"Cylinder",@"Lip gap"];
NSArray<NSString *> *const uniformTitles=@[@"Bar abs",@"K",@"cm³",@"N"], *const heatTitles=[uniformTitles arrayByAddingObject:@"J"];
NSString *const decimalValue=@"%.2f", *const barValue=@"%.2f bar", *const kelvinValue=@"%.1f K", *const gapValue=@"%.0f µm";
NSString *const emptyValue=@"";
NSString *metricString(double value) { return [NSString stringWithFormat:decimalValue,value]; }
constexpr auto badGeometry="Invalid chamber visualisation coordinates";
NSString *const chamber=@"chamber", *const baseKey=@"base", *const normalKey=@"sliceNormal", *const nameKey=@"name";
NSString *const title=@"Pressure", *const zero=@"0", *const maxFormat=@"%g bar abs";
NSString *const fieldTitle=@"Gas field", *const viewTitle=@"Gas display";
NSArray<NSString *> *const quantities=@[title,@"Thermal"];
NSString *const values=@"%.2f bar abs  %.2f cm³  %.1f K  %.2f N";
NSString *const heat=@"  +%.2f J", *const named=@"%@    %@", *const lineBreak=@"\n";
NSString *const help=@"Uniform pressure in a sealed chamber. The colour follows the solver's absolute pressure. The legend marker and readout follow the first chamber.";
NSString *const offsetTip=@"Move the lengthwise slice across the bore. Positive offsets follow the slice normal.";
NSString *const centreTip=@"Centre the slice", *const offsetFormat=@"%.1f mm";
NSArray<NSString *> *const labels=@[@"Off",@"3D",@"Slice"];

// Compact rows keep the headers steady while the solved values change.
struct WidgetMetrics {
    NSView *row;
    std::array<NSTextField *,maxMetrics> titles,values;
    NSArray<NSString *> *keys;
    void place(NSView *panel,NSRect frame) {
        if (!row) {
            row=[[NSView alloc] initWithFrame:frame];
            [panel addSubview:row];
            for (NSUInteger i=0;i<maxMetrics;++i) {
                auto caption=titles[i]=[NSTextField labelWithString:emptyValue];
                auto value=values[i]=[NSTextField labelWithString:emptyValue];
                caption.alignment=value.alignment=NSTextAlignmentCenter;
                caption.font=[NSFont systemFontOfSize:widgetCaptionFont];
                caption.textColor=NSColor.secondaryLabelColor;
                value.font=[NSFont monospacedDigitSystemFontOfSize:widgetMetricFont weight:NSFontWeightMedium];
                [row addSubview:caption];
                [row addSubview:value];
            }
        }
        row.hidden=NO;
        row.frame=frame;
        keys=nil;
    }
    void update(NSArray<NSString *> *labels,NSArray<NSString *> *numbers,NSString *help) {
        if (keys!=labels) {
            keys=labels;
            const CGFloat width=NSWidth(row.bounds)/keys.count;
            for (NSUInteger i=0;i<maxMetrics;++i) {
                auto caption=titles[i], value=values[i];
                caption.hidden=value.hidden=i>=keys.count;
                if (caption.hidden) continue;
                caption.stringValue=value.accessibilityLabel=keys[i];
                caption.frame=NSMakeRect(i*width,labelHeight,width,widgetCaptionHeight);
                value.frame=NSMakeRect(i*width,0,width,labelHeight);
            }
        }
        for (NSUInteger i=0;i<keys.count;++i) {
            auto value=values[i];
            if (![value.stringValue isEqual:numbers[i]]) value.stringValue=numbers[i];
            if (![value.toolTip isEqual:help]) value.toolTip=titles[i].toolTip=help;
        }
    }
};
simd_float3 point(NSArray *a) {
    if (a.count!=3) throw std::invalid_argument(badGeometry);
    simd_float3 v{[a[0] floatValue],[a[1] floatValue],[a[2] floatValue]};
    if (!std::isfinite(simd_length_squared(v))) throw std::invalid_argument(badGeometry);
    return v;
}
}

@implementation PressureBar {
    __weak Viewport *_view;
    NSSegmentedControl *_modes,*_connection,*_quantity;
    NSSlider *_slice;
    NSButton *_centre;
    NSTextField *_values, *_low, *_high, *_flows, *_fieldLabel;
    NSArray<NSString *> *_playbackControls;
    CGFloat _widgetWidth,_stripWidth;
    WidgetMetrics _widgetFlow,_widgetState;
    BOOL _hasOutlet;
    CALayer *_marker;
    CGFloat _markerRatio;
    NSArray *_joints;
    std::vector<Cylinder> _chambers;
    std::vector<PressureField> _fields;
    std::vector<Passage> _passages;
    NSTextField *_outlet,*_airTitle,*_below,*_above;
    CAGradientLayer *_airRamp,*_ramp;
    double _airRange,_airDeltaK,_ambientK,_maxK;
    std::optional<cad::qev::Spec> _valve;
    double _cylinderLength;
    double _maxBar;
}

- (instancetype)initWithPanel:(NSView *)panel viewport:(Viewport *)view {
    if (!(self=[super init])) return nil;
    _panel=panel;
    _stripWidth=NSWidth(panel.bounds);
    _view=view;
    [panel setFrameSize:NSMakeSize(panel.frame.size.width,panelHeight)];
    auto label=[&](NSString *text) {
        auto field=[NSTextField labelWithString:text];
        field.font=[NSFont monospacedDigitSystemFontOfSize:selectorFont weight:NSFontWeightMedium];
        field.textColor=NSColor.labelColor;
        field.lineBreakMode=NSLineBreakByTruncatingTail;
        [panel addSubview:field];
        return field;
    };
    _quantity=[NSSegmentedControl segmentedControlWithLabels:quantities trackingMode:NSSegmentSwitchTrackingSelectOne
        target:self action:@selector(fieldChanged:)];
    _quantity.font=[NSFont systemFontOfSize:selectorFont];
    _quantity.segmentDistribution=NSSegmentDistributionFillEqually;
    _quantity.accessibilityLabel=fieldTitle;
    _quantity.selectedSegment=NSInteger(GasField::Pressure);
    [panel addSubview:_quantity];
    _fieldLabel=label(title);
    _fieldLabel.font=_quantity.font;
    _connection=[NSSegmentedControl segmentedControlWithLabels:connections trackingMode:NSSegmentSwitchTrackingSelectOne
        target:self action:@selector(changePilot:)];
    _connection.segmentDistribution=NSSegmentDistributionFillEqually;
    _connection.accessibilityLabel=pilotTitle;
    _connection.toolTip=switchHelp;
    [panel addSubview:_connection];
    _flows=label(title);
    _flows.alignment=NSTextAlignmentCenter;
    _outlet=label(title);
    _airTitle=label(airTitle);
    _below=label(zero);
    _below.alignment=NSTextAlignmentRight;
    _above=label(zero);
    _airTitle.toolTip=_below.toolTip=_above.toolTip=airHelp;
    _airRamp=[CAGradientLayer layer];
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
    _modes.font=_quantity.font;
    _modes.segmentDistribution=NSSegmentDistributionFillEqually;
    _modes.accessibilityLabel=viewTitle;
    _modes.selectedSegment=NSInteger(PressureMode::Volume);
    _modes.toolTip=help;
    [panel addSubview:_modes];
    _low=label(zero);
    _high=label(maxFormat);
    _ramp=[CAGradientLayer layer];
    _ramp.cornerRadius=scaleHeight/2;
    _ramp.startPoint=CGPointMake(0,0.5);
    _ramp.endPoint=CGPointMake(1,0.5);
    [panel.layer addSublayer:_ramp];
    _marker=[CALayer layer];
    _marker.backgroundColor=NSColor.whiteColor.CGColor;
    _marker.cornerRadius=markerWidth/2;
    [panel.layer addSublayer:_marker];
    _values=label(title);
    _slice=[NSSlider sliderWithValue:0 minValue:-maxOffset maxValue:maxOffset target:self action:@selector(moveSlice:)];
    _slice.controlSize=NSControlSizeSmall;
    _slice.continuous=YES;
    _slice.toolTip=_slice.accessibilityLabel=offsetTip;
    [panel addSubview:_slice];
    _centre=[NSButton buttonWithTitle:zero target:self action:@selector(moveSlice:)];
    _centre.font=[NSFont monospacedDigitSystemFontOfSize:selectorFont weight:NSFontWeightMedium];
    _centre.contentTintColor=NSColor.systemTealColor;
    _centre.bordered=NO;
    _centre.toolTip=centreTip;
    [panel addSubview:_centre];
    _monitor=[[GasMonitor alloc] initWithPanel:panel viewport:view];
    [self clear];
    return self;
}
- (void)clear {
    [_monitor clear];
    _panel.hidden=YES;
    _chambers.clear();
    _fields.clear();
    _passages.clear();
    _airRange=viewer::air::rangePa;
    _airDeltaK=viewer::air::rangeK;
    _maxK=chamberRangeK;
    _ambientK=0;
    [_view applyAir:nullptr range:0 ambientK:0];
    _valve.reset();
    _joints=nil;
    [_view applyPressure:_fields];
}
- (void)changePilot:(NSSegmentedControl *)sender {
    if (self.selectSupply) self.selectSupply(sender.selectedSegment==NSInteger(PilotMode::Supply));
}
- (BOOL)gasAvailable { return !_chambers.empty(); }
- (void)setWidgetWidth:(CGFloat)width {
    if (_widgetWidth==width) return;
    _widgetWidth=width;
    [_panel setFrameSize:NSMakeSize(width>0 ? width : _stripWidth,NSHeight(_panel.bounds))];
    if (!self.gasAvailable) return;
    [self layoutControls];
    if (self.redisplay) self.redisplay();
}
- (void)setPlaybackControls:(NSArray<NSString *> *)controls {
    if (controls==_playbackControls || [_playbackControls isEqualToArray:controls]) return;
    _playbackControls=[controls copy];
    if (!self.gasAvailable) return;
    [self layoutControls];
    if (self.redisplay) self.redisplay();
}
- (void)layoutControls {
    namespace options=viewer::playback;
    const BOOL pressure=options::allows(_playbackControls,options::pressure);
    const BOOL temperature=options::allows(_playbackControls,options::thermal);
    const BOOL fields=pressure || temperature;
    _quantity.hidden=!(pressure && temperature);
    _fieldLabel.hidden=pressure==temperature;
    _fieldLabel.stringValue=quantities[NSInteger(temperature ? GasField::Temperature : GasField::Pressure)];
    _modes.hidden=_low.hidden=_high.hidden=_marker.hidden=_ramp.hidden=!fields;
    _outlet.hidden=_airTitle.hidden=_below.hidden=_above.hidden=_airRamp.hidden=!fields || !_hasOutlet;
    if (fields) [self fieldChanged:nil];
    else {
        _slice.hidden=_centre.hidden=YES;
        _view.pressureMode=PressureMode::Off;
        _fields.clear();
        [_view applyPressure:_fields];
        [_view applyAir:nullptr range:0 ambientK:0];
    }
    // The pilot commands drive the mechanism even without field visualization.
    _connection.hidden=!_valve;
    [self layoutRows];
}
- (CGFloat)layoutStrip {
    const CGFloat width=NSWidth(_panel.bounds);
    const BOOL fields=!_modes.hidden;
    const CGFloat pilotY=fields ? panelHeight : (valveRow-selectorHeight)/2;
    _connection.frame=NSMakeRect(pad,pilotY,valveWidth,selectorHeight);
    _flows.frame=NSMakeRect(valveLeft,pilotY+selectorInset,width-valveLeft-pad,labelHeight);
    _outlet.alignment=_high.alignment=_above.alignment=NSTextAlignmentLeft;
    _outlet.frame=NSMakeRect(pad,airY,airLabelWidth,labelHeight);
    _airTitle.frame=NSMakeRect(pad+airLabelWidth,airY,airLegendWidth,labelHeight);
    _below.frame=NSMakeRect(airRampLeft-airLegendWidth-pad/2,airY,airLegendWidth,labelHeight);
    _above.frame=NSMakeRect(airRampLeft+airRampWidth+pad/2,airY,airLegendWidth+pad,labelHeight);
    _airRamp.frame=NSMakeRect(airRampLeft,airY+(labelHeight-scaleHeight)/2,airRampWidth,scaleHeight);
    _quantity.frame=NSMakeRect(pad,topRow-selectorInset,fieldWidth,selectorHeight);
    _fieldLabel.frame=NSMakeRect(pad,topRow,fieldWidth,labelHeight);
    _modes.frame=NSMakeRect(modesLeft,topRow-selectorInset,modesWidth,selectorHeight);
    _low.frame=NSMakeRect(scaleLeft-zeroWidth-zeroGap,topRow,zeroWidth,labelHeight);
    _high.frame=NSMakeRect(scaleLeft+scaleWidth+scaleGap,topRow,highWidth,labelHeight);
    _ramp.frame=NSMakeRect(scaleLeft,scaleY,scaleWidth,scaleHeight);
    _values.frame=NSMakeRect(pad,valueY,_slice.hidden ? width-2*pad : offsetLeft-pad,labelHeight);
    _values.alignment=_slice.hidden ? NSTextAlignmentCenter : NSTextAlignmentLeft;
    _slice.frame=NSMakeRect(offsetLeft,valueY,sliderWidth,labelHeight);
    _centre.frame=NSMakeRect(offsetLeft+sliderWidth,valueY-(widgetCentreHeight-labelHeight)/2,buttonWidth,widgetCentreHeight);
    return (fields ? panelHeight : 0)+(_valve ? valveRow : 0)+(fields && _hasOutlet ? airRow : 0);
}
- (CGFloat)layoutWidget {
    const CGFloat inner=_widgetWidth-2*pad;
    CGFloat y=widgetInset;
    auto row=[&](CGFloat height,CGFloat gap=widgetGap) {
        const CGFloat bottom=y;
        y+=height+gap;
        return NSMakeRect(pad,bottom,inner,height);
    };
    if (!_modes.hidden) {
        if (!_slice.hidden) {
            _slice.frame=NSMakeRect(pad,y,inner-buttonWidth,labelHeight);
            _centre.frame=NSMakeRect(pad+inner-buttonWidth,y-(widgetCentreHeight-labelHeight)/2,buttonWidth,widgetCentreHeight);
            y+=widgetCentreHeight;
        }
        _modes.frame=row(selectorHeight);
        if (!_airTitle.hidden) {
            _airTitle.frame=NSMakeRect(pad,y,widgetAirTitle,labelHeight);
            _below.frame=NSMakeRect(NSMaxX(_airTitle.frame),y,widgetMinWidth,labelHeight);
            _above.frame=NSMakeRect(pad+inner-widgetMaxWidth,y,widgetMaxWidth,labelHeight);
            _above.alignment=NSTextAlignmentRight;
            const CGFloat x=NSMaxX(_below.frame)+widgetLegendGap;
            _airRamp.frame=NSMakeRect(x,y+(labelHeight-scaleHeight)/2,NSMinX(_above.frame)-x-widgetLegendGap,scaleHeight);
            y+=labelHeight;
            _outlet.frame=row(labelHeight);
            _outlet.alignment=NSTextAlignmentCenter;
        }
        _low.frame=NSMakeRect(pad,y,zeroWidth,labelHeight);
        _high.frame=NSMakeRect(pad+inner-widgetHighWidth,y,widgetHighWidth,labelHeight);
        _high.alignment=NSTextAlignmentRight;
        const CGFloat x=NSMaxX(_low.frame)+widgetLegendGap;
        _ramp.frame=NSMakeRect(x,y+(labelHeight-scaleHeight)/2,NSMinX(_high.frame)-x-widgetLegendGap,scaleHeight);
        y+=labelHeight;
        _widgetState.place(_panel,row(widgetMetricHeight));
        if (_quantity.hidden) _fieldLabel.frame=row(labelHeight,widgetInset);
        else _quantity.frame=row(selectorHeight,widgetInset);
    }
    if (_valve) {
        _widgetFlow.place(_panel,row(widgetMetricHeight));
        _connection.frame=row(selectorHeight);
    }
    return y==widgetInset ? 0 : y;
}
- (void)positionMarker {
    const auto ramp=_ramp.frame;
    _marker.frame=NSMakeRect(NSMinX(ramp)+_markerRatio*NSWidth(ramp)-markerWidth/2,NSMinY(ramp)-markerInset,
                             markerWidth,NSHeight(ramp)+2*markerInset);
}
- (void)layoutRows {
    namespace options=viewer::playback;
    _flows.hidden=_widgetWidth>0 || !_valve;
    _values.hidden=_widgetWidth>0 || _modes.hidden;
    _widgetFlow.row.hidden=_widgetState.row.hidden=YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    const CGFloat top=_widgetWidth ? [self layoutWidget] : [self layoutStrip];
    [self positionMarker];
    // AppKit caches segment widths when moving a live row between containers.
    for (NSSegmentedControl *control in @[_connection,_quantity,_modes]) {
        if (control.hidden) continue;
        const CGFloat segment=NSWidth(control.bounds)/control.segmentCount;
        for (NSInteger i=0;i<control.segmentCount;++i) [control setWidth:segment forSegment:i];
    }
    [CATransaction commit];
    [_monitor layoutAtY:top audio:options::allows(_playbackControls,options::audio)
                       spectrum:options::allows(_playbackControls,options::spectrum)];
    _panel.hidden=NSHeight(_panel.bounds)==0;
}
- (void)load:(const Config&)config joints:(NSArray *)joints passages:(NSArray *)passages {
    [self clear];
    _joints=joints;
    _maxBar=defaultMaxBar;
    _valve=config.quickExhaust;
    _hasOutlet=bool(config.outlet);
    if (_valve) {
        const auto& link=config.joints.at(_valve->cylinder);
        if (!link.chamber) throw std::invalid_argument(badGeometry);
        _cylinderLength=link.chamber->initialLength;
        _ambientK=link.chamber->temperature;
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
    if (!self.gasAvailable) return;
    [_monitor configure:config cylinders:_chambers joints:_joints];
    [self layoutControls];
}
- (BOOL)thermal {
    if (_quantity.hidden) return viewer::playback::allows(_playbackControls,viewer::playback::thermal);
    return _quantity.selectedSegment==NSInteger(GasField::Temperature);
}
- (void)fieldChanged:(id)sender {
    const auto thermal=self.thermal;
    _quantity.toolTip=_modes.toolTip=thermal ? (_valve ? pilotThermalHelp : chamberThermalHelp) : (_valve ? pilotHelp : help);
    _airTitle.stringValue=thermal ? airKelvin : airTitle;
    _airTitle.toolTip=_below.toolTip=_above.toolTip=thermal ?
        [NSString stringWithFormat:airThermalHelp,_ambientK] : airHelp;
    auto colors=[NSMutableArray array];
    for (auto c:thermal ? thermalPalette : palette) {
        c/=channelMax;
        [colors addObject:(id)[NSColor colorWithSRGBRed:c.x green:c.y blue:c.z alpha:1].CGColor];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _ramp.colors=colors;
    [CATransaction commit];
    if (sender && _modes.selectedSegment==NSInteger(PressureMode::Off))
        _modes.selectedSegment=NSInteger(PressureMode::Volume);
    [self modeChanged:nil];
    if (sender && self.redisplay) self.redisplay();
}
- (void)modeChanged:(id)sender {
    _view.pressureMode=PressureMode(_modes.selectedSegment);
    const bool sliced=_view.pressureMode==PressureMode::Slice;
    const bool resize=sender && sliced==_slice.hidden;
    _slice.hidden=_centre.hidden=!sliced;
    if (resize) {
        [self layoutRows];
        if (_widgetWidth && _widgetSizeChanged) _widgetSizeChanged();
    }
    [self moveSlice:nil];
}
- (void)moveSlice:(id)sender {
    if (sender==_centre) _slice.doubleValue=0;
    _view.sliceFraction=_slice.floatValue;
    if (!_chambers.empty()) _centre.title=[NSString stringWithFormat:offsetFormat,_chambers.front().radius*_slice.doubleValue];
}
- (void)update:(const State&)state poses:(const std::vector<simd_float4x4>&)poses {
    if (_chambers.empty()) return;
    if (const auto& q=state.quickExhaust) {
        _connection.selectedSegment=NSInteger(q->supplying?PilotMode::Supply:PilotMode::Vent);
        _flows.toolTip=q->supplying ? inletHelp : ventHelp;
        if (_widgetWidth) {
            auto flow=[](double value) { return metricString(gramsPerSecond(value)); };
            if (q->supplying) _widgetFlow.update(feedTitles,@[flow(q->inletFlow),flow(q->transferFlow),flow(q->exhaustFlow)],inletHelp);
            else _widgetFlow.update(ventTitles,@[flow(q->ventFlow),flow(q->peakVentFlow),
                                                  flow(q->exhaustFlow),flow(q->peakExhaustFlow)],ventHelp);
        } else _flows.stringValue=q->supplying ?
            [NSString stringWithFormat:feedFormat,gramsPerSecond(q->inletFlow),gramsPerSecond(q->transferFlow),gramsPerSecond(q->exhaustFlow)] :
            [NSString stringWithFormat:ventFormat,gramsPerSecond(q->ventFlow),gramsPerSecond(q->exhaustFlow),
                gramsPerSecond(q->peakVentFlow),gramsPerSecond(q->peakExhaustFlow)];
    }
    if (_modes.hidden) return;
    const BOOL thermal=self.thermal;
    // Keep separate high-water marks so switching fields is reversible.
    for (const auto& c:_chambers) {
        const auto p=state.joints[c.joint].pressure/paPerBar;
        if (p>_maxBar+halfReadoutBar) _maxBar=std::ceil(p/legendIncrementBar)*legendIncrementBar;
        _maxK=expandKelvin(_maxK,state.joints[c.joint].temperature);
    }
    _fields.clear();
    auto lines=[NSMutableArray array];
    const float sliceRadius=_valve ? float(_chambers.front().radius) : 0;
    for (const auto& c:_chambers) {
        const auto& j=state.joints[c.joint];
        const auto pose=poses[c.body];
        const double p=j.pressure/paPerBar;
        const auto hue=thermal ? color(j.temperature/_maxK,thermalPalette) : color(p/_maxBar);
        const auto normal=c.direction(pose,c.normal);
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
        NSString *line=thermal ?
            [NSString stringWithFormat:uniformTemperature,j.temperature,p,j.volume*cubicCmPerCubicM,j.gasForce] :
            [NSString stringWithFormat:values,p,j.volume*cubicCmPerCubicM,j.temperature,j.gasForce];
        if (j.heatAdded>0) line=[line stringByAppendingFormat:heat,j.heatAdded];
        if (!_valve && lines.count==0) {
            if (_widgetWidth) {
                auto cells=@[metricString(p),metricString(j.temperature),metricString(j.volume*cubicCmPerCubicM),metricString(j.gasForce)];
                if (j.heatAdded>0) cells=[cells arrayByAddingObject:metricString(j.heatAdded)];
                _widgetState.update(j.heatAdded>0 ? heatTitles : uniformTitles,cells,line);
            } else _values.stringValue=line;
        }
        [lines addObject:[NSString stringWithFormat:named,_joints[c.joint][nameKey],line]];
    }
    if (const auto& q=state.quickExhaust) {
        const auto& pilot=state.joints[_valve->pilot];
        const auto& cylinder=state.joints[_valve->cylinder];
        if (_widgetWidth) {
            auto reading=[&](const auto& j) {
                return thermal ? [NSString stringWithFormat:kelvinValue,j.temperature]
                               : [NSString stringWithFormat:barValue,j.pressure/paPerBar];
            };
            auto gap=[NSString stringWithFormat:gapValue,q->lipGap*micronsPerMetre];
            _widgetState.update(pressureTitles,@[reading(pilot),reading(cylinder),gap],_quantity.toolTip);
        } else _values.stringValue=thermal ?
            [NSString stringWithFormat:valveTemperatures,pilot.temperature,cylinder.temperature,q->lipGap*micronsPerMetre] :
            [NSString stringWithFormat:valveValues,pilot.pressure/paPerBar,cylinder.pressure/paPerBar,q->lipGap*micronsPerMetre];
        if (const auto& air=state.air) {
            const double magnitude=std::max(air->ambient,air->peakPressure-air->ambient);
            if (magnitude>_airRange) _airRange=std::ceil(magnitude/paPerBar)*paPerBar;
            if (thermal) {
                const auto temps=viewer::air::temperatures(*air);
                if (temps) {
                    const auto change=std::max(_ambientK-temps->low,temps->high-_ambientK);
                    _airDeltaK=std::max(_airDeltaK,std::ceil(change/viewer::air::rangeK)*viewer::air::rangeK);
                }
                _outlet.stringValue=temps ? [NSString stringWithFormat:extrema,temps->low,temps->high] : noAir;
                _outlet.toolTip=_airTitle.toolTip;
            } else {
                _outlet.stringValue=[NSString stringWithFormat:outletFormat,
                    air->outletPressure/paPerBar,air->peakPressure/paPerBar];
                _outlet.toolTip=[NSString stringWithFormat:airDetails,
                    air->grid.width,air->grid.width,air->grid.depth,air->grid.spacing*mmPerMetre,
                    air->peakSpeed,air->portMass*mgPerKg,air->boundaryMass*mgPerKg,
                    air->mass*mgPerKg,air->initialMass*mgPerKg];
            }
            const auto limit=thermal ? _airDeltaK : _airRange/paPerBar;
            _below.stringValue=[NSString stringWithFormat:below,limit];
            _above.stringValue=[NSString stringWithFormat:thermal ? warm : above,limit];
            [_view applyAir:&*air range:float(thermal ? _airDeltaK : _airRange) ambientK:float(thermal ? _ambientK : 0)];
        }
    }
    _values.toolTip=[lines componentsJoinedByString:lineBreak];
    _high.stringValue=[NSString stringWithFormat:thermal ? kelvinFormat : maxFormat,thermal ? _maxK : _maxBar];
    const auto source=_valve ? _valve->pilot : _chambers.front().joint;
    _markerRatio=thermal ? state.joints[source].temperature/_maxK : state.joints[source].pressure/(paPerBar*_maxBar);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self positionMarker];
    [CATransaction commit];
    [_view applyPressure:_fields];
}
@end
