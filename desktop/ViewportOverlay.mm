#import "ViewportOverlay.h"
#include "PressureScale.hpp"
#include "StudyVectors.hpp"

namespace {
constexpr CGFloat keyWidth=188, keyRow=24, keyPad=8, keyBottom=68;
constexpr CGFloat keyCorner=7, keyFontSize=11, keyOpacity=0.89, keyBarHeight=8;
constexpr CGFloat micOffset=23, micRadius=13, micDot=3.5, micStroke=1.5, micIconSize=13, micInk=0.1;
NSString *const speedLabel=@"Speed · log   0", *const speedLimit=@"%.3g m/s";
NSString *const pressureLabel=@"Pressure       0", *const pressureLimit=@"%.3g bar abs";
NSString *const gasTemperature=@"Gas temp       0", *const gasXRay=@"Gas X-ray    0", *const temperatureLimit=@"%.0f K";
NSString *const yieldLabel=@"σᵥₘ / yield     0", *const yieldLimit=@"1+";
NSString *const depthMarks=@"⊙  Toward you      ⊗  Away";
NSString *const scaleFormat = @"%g mm";
NSString *const micSymbol = @"mic.fill", *const micLabel = @"Measurement microphone";
NSArray<NSString *> *const axisLabels = @[@"X", @"Y", @"Z"];
}

@implementation ViewportOverlay
- (NSView *)hitTest:(NSPoint)p { return nil; }
- (void)drawMicrophone {
    const auto screen=_camera.project(_micPosition);
    const NSPoint dot=NSMakePoint(screen.x,NSHeight(self.bounds)-screen.y);
    if (!NSPointInRect(dot,self.bounds)) return;
    // The dot locates the sample precisely. Keep the symbol clear of it,
    // flipping the leader when the probe approaches the viewport edge.
    const CGFloat margin=micOffset+micRadius+micStroke;
    const NSPoint badge=NSMakePoint(dot.x+(dot.x+margin>NSWidth(self.bounds) ? -micOffset : micOffset),
                                    dot.y+(dot.y+margin>NSHeight(self.bounds) ? -micOffset : micOffset));
    auto circle=[](NSPoint p,CGFloat r) {
        return [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(p.x-r,p.y-r,2*r,2*r)];
    };
    auto ink=[NSColor colorWithWhite:micInk alpha:1];
    auto accent=NSColor.systemCyanColor;
    auto leader=[NSBezierPath bezierPath];
    [leader moveToPoint:dot];
    [leader lineToPoint:badge];
    [ink setStroke];
    leader.lineWidth=2*micStroke;
    [leader stroke];
    [accent setStroke];
    leader.lineWidth=micStroke;
    [leader stroke];
    [ink setFill];
    [circle(dot,micDot+micStroke) fill];
    [circle(badge,micRadius+micStroke) fill];
    [accent setFill];
    [circle(dot,micDot) fill];
    [circle(badge,micRadius) fill];
    [ink setFill];
    [circle(badge,micRadius-micStroke) fill];
    static NSImage *const icon=[] {
        auto image=[NSImage imageWithSystemSymbolName:micSymbol accessibilityDescription:micLabel];
        auto size=[NSImageSymbolConfiguration configurationWithPointSize:micIconSize weight:NSFontWeightMedium];
        auto white=[NSImageSymbolConfiguration configurationWithPaletteColors:@[NSColor.whiteColor]];
        return [image imageWithSymbolConfiguration:[size configurationByApplyingConfiguration:white]];
    }();
    [icon drawInRect:NSMakeRect(badge.x-icon.size.width/2,badge.y-icon.size.height/2,icon.size.width,icon.size.height)];
}
- (void)drawRect:(NSRect)rect {
    if (_hasMic) [self drawMicrophone];
    const CGFloat pad=26, radius=32, axisPadding=18;
    NSPoint center=NSMakePoint(pad+radius,pad+radius);
    const auto origin=_camera.project({});
    NSColor *inks[] = {NSColor.systemRedColor, [NSColor colorWithRed:0.03 green:0.53 blue:0.35 alpha:1], NSColor.systemBlueColor};
    NSFont *font=[NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightSemibold];
    for (int i=0; i<3; i++) {
        simd_float3 basis{}; basis[i]=radius*_camera.unitsPerPoint();
        const auto d=_camera.project(basis)-origin;
        auto length=std::hypot(d.x,d.y);
        if (length<1) continue;
        auto tip=NSMakePoint(center.x+d.x,center.y-d.y);
        [inks[i] set];
        NSBezierPath *path = [NSBezierPath bezierPath];
        path.lineWidth=2;
        [path moveToPoint:center]; [path lineToPoint:tip]; [path stroke];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(tip.x-3,tip.y-3,6,6)] fill];
        auto label=NSMakePoint(tip.x+d.x*axisPadding/length-4, tip.y-d.y*axisPadding/length-7);
        [axisLabels[i] drawAtPoint:label withAttributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:inks[i]}];
    }
    NSColor *ink=[NSColor colorWithWhite:0.23 alpha:1];
    [ink set]; [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(center.x-3,center.y-3,6,6)] fill];
    auto length=viewer::niceLength(110*_camera.unitsPerPoint()), width=length/_camera.unitsPerPoint();
    CGFloat right=self.bounds.size.width-pad;
    NSRectFill(NSMakeRect(right-width,pad,width,1.5));
    for (CGFloat x : {right-width,right}) NSRectFill(NSMakeRect(x,pad-2,1.5,6));
    auto attrs=@{NSFontAttributeName:font,NSForegroundColorAttributeName:ink};
    NSString *text=[NSString stringWithFormat:scaleFormat,length];
    [text drawAtPoint:NSMakePoint(right-(width+[text sizeWithAttributes:attrs].width)/2,pad+6) withAttributes:attrs];
    if (!_sheetStress && !_vectorLimit && !_gasLimit) return;
    const CGFloat left=right-keyWidth;
    const CGFloat height=keyRow*(_sheetStress+2*(_vectorLimit>0)+(_gasLimit>0))+keyPad;
    const CGFloat bottom=std::max(keyBottom,_transportTop+keyPad);
    auto frame=NSMakeRect(left-keyPad,bottom,keyWidth+2*keyPad,height);
    [[NSColor colorWithWhite:0.06 alpha:keyOpacity] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:frame xRadius:keyCorner yRadius:keyCorner] fill];
    auto keyAttrs=@{NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:keyFontSize weight:NSFontWeightMedium],
                    NSForegroundColorAttributeName:NSColor.whiteColor};
    CGFloat y=NSMaxY(frame)-keyRow;
    auto drawKey=[&](NSString *lo,NSString *hi,const auto &ramp) {
        [lo drawAtPoint:NSMakePoint(left,y) withAttributes:keyAttrs];
        const CGFloat start=left+[lo sizeWithAttributes:keyAttrs].width+keyPad/2;
        const CGFloat finish=right-[hi sizeWithAttributes:keyAttrs].width;
        auto colours=[NSMutableArray array];
        for (auto rgb:ramp) {
            rgb/=viewer::study::channelMax;
            [colours addObject:[NSColor colorWithSRGBRed:rgb.x green:rgb.y blue:rgb.z alpha:1]];
        }
        auto gradient=[[NSGradient alloc] initWithColors:colours];
        [gradient drawInRect:NSMakeRect(start,y+keyPad/2,finish-start-keyPad/2,keyBarHeight) angle:0];
        [hi drawAtPoint:NSMakePoint(finish,y) withAttributes:keyAttrs];
        y-=keyRow;
    };
    if (_sheetStress) drawKey(yieldLabel,yieldLimit,viewer::study::stressRamp);
    if (_gasLimit>0) {
        if (_thermal) drawKey(_thermalXRay ? gasXRay : gasTemperature,
            [NSString stringWithFormat:temperatureLimit,_gasLimit],viewer::pressure::thermalPalette);
        else drawKey(pressureLabel,[NSString stringWithFormat:pressureLimit,_gasLimit],viewer::pressure::palette);
    }
    if (_vectorLimit>0) {
        drawKey(speedLabel,[NSString stringWithFormat:speedLimit,_vectorLimit],viewer::study::speedRamp);
        [depthMarks drawAtPoint:NSMakePoint(left,y) withAttributes:keyAttrs];
    }
}
@end
