#import "SlicePanel.h"
#import "Schema.h"
#import "Viewport.h"
#include <cassert>
#include <cstdio>

namespace {
constexpr unsigned nx=5, ny=3, nz=2, channels=2, edge=1, shiftedEdge=3;
constexpr float maxPressure=2, panelWidth=256;
constexpr NSInteger pressureChannel=0;
NSString *const fieldKey=@"field", *const planeKey=@"plane", *const depthKey=@"depth", *const followKey=@"follow";
NSString *const invalid=@"invalid!", *const wrongBytes=@"AAAA";
constexpr auto summary="Wave section: field switching, alignment, tracking, pinned probes, solids and invalid frames passed";
NSString *const solid=@"Solid", *const pressureText=@"Pressure", *const freshText=@"Fresh";
constexpr unsigned wall=1;

NSData *obstructed() {
    // The first drop to the wall is larger than the real wave in gas.
    // The next row is all wall. The last row has no pressure gradient.
    float values[nz][ny][nx][channels]{};
    for (unsigned x=0;x<nx;++x) if (x!=wall) {
        values[0][0][x][0]=x<=shiftedEdge ? maxPressure : 1;
        values[0][ny-1][x][0]=1;
    }
    return [NSData dataWithBytes:values length:sizeof values];
}

NSString *frame(unsigned front) {
    float values[nz][ny][nx][channels]{};
    for (auto &plane:values) for (auto &row:plane) for (unsigned x=0;x<nx;++x) {
        row[x][0]=x<=front ? maxPressure : 1;
        row[x][1]=x<=front;
    }
    return [[NSData dataWithBytes:values length:sizeof values] base64EncodedStringWithOptions:0];
}
void change(NSControl *c) { [c sendAction:c.action to:c.target]; }
}

@interface SliceTarget : NSObject
@property(nonatomic,copy) void (^probeSlice)(simd_uint3);
@property(nonatomic,strong) NSData *data;
@property(nonatomic) simd_uint3 probe;
@property(nonatomic) SlicePlane plane;
@property(nonatomic) BOOL mixture;
@property(nonatomic) float limit;
@property(nonatomic) unsigned layer;
@end
@implementation SliceTarget
- (void)applyScalarSlice:(NSData *)values shape:(simd_uint3)shape lowerMM:(simd_float3)lower
                 upperMM:(simd_float3)upper plane:(SlicePlane)plane layer:(unsigned)layer
                 mixture:(BOOL)mixture pressureMax:(float)limit probe:(simd_uint3)probe {
    if (values) {
        assert(simd_equal(shape,simd_make_uint3(nx,ny,nz)));
        assert(simd_all(probe<shape) && simd_all(lower<upper) && limit>=maxPressure);
    }
    _data=values;
    _probe=probe;
    _plane=plane;
    _layer=layer;
    _mixture=mixture;
    _limit=limit;
}
@end

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        auto target=[SliceTarget new];
        auto panel=[[SlicePanel alloc] initWithViewport:(Viewport *)target width:panelWidth];
        auto metadata=@{field::shape:@[@(nx),@(ny),@(nz)],field::pressureMax:@(maxPressure),
                        field::lowerMM:@[@0,@0,@0],field::upperMM:@[@(nx),@(ny),@(nz)]};
        [panel configure:metadata];
        assert(panel.hidden && !target.data);
        [panel displayData:frame(edge)];
        auto initial=target.data;
        assert(!panel.hidden && initial && target.mixture && target.plane==SlicePlane::XZ);
        [panel displayData:initial peak:3.4f];
        assert(target.limit==4);
        // Live binary packets and JSON scene frames share the same renderer.
        [panel displayData:initial];
        assert(!panel.hidden && target.data==initial && target.limit==maxPressure);
        assert(target.probe.x==edge && target.layer==ny/2);
        NSSegmentedControl *field=[panel valueForKey:fieldKey], *plane=[panel valueForKey:planeKey];
        NSSlider *depth=[panel valueForKey:depthKey];
        NSButton *follow=[panel valueForKey:followKey];
        field.selectedSegment=pressureChannel;
        change(field);
        assert(!target.mixture && target.data==initial);
        depth.integerValue=ny;
        change(depth);
        assert(target.layer==ny-1 && target.probe.y==ny-1 && follow.state);
        plane.selectedSegment=NSInteger(SlicePlane::XY);
        change(plane);
        assert(target.plane==SlicePlane::XY && target.layer==nz/2 && depth.maxValue==nz);
        plane.selectedSegment=NSInteger(SlicePlane::YZ);
        change(plane);
        assert(target.plane==SlicePlane::YZ && target.layer==edge && target.data==initial);
        __block auto orientation=viewer::View::Iso;
        panel.alignCamera=^(viewer::View direction){ orientation=direction; };
        for (NSView *v in panel.subviews)
            if ([v isKindOfClass:NSButton.class] && v!=follow) change((NSControl *)v);
        assert(orientation==viewer::View::Right);
        [panel matchCamera:NSInteger(viewer::View::Top)];
        assert(target.plane==SlicePlane::XY);
        plane.selectedSegment=NSInteger(SlicePlane::XZ);
        change(plane);
        assert(orientation==viewer::View::Front);
        [panel matchCamera:NSNotFound];
        plane.selectedSegment=NSInteger(SlicePlane::YZ);
        change(plane);
        assert(orientation==viewer::View::Front && target.plane==SlicePlane::YZ);
        [panel displayData:frame(shiftedEdge)];
        assert(target.layer==shiftedEdge && target.data!=initial);
        depth.integerValue=nx;
        change(depth);
        assert(!follow.state && target.layer==nx-1);
        target.probeSlice({edge,0,0});
        [panel displayData:frame(shiftedEdge)];
        assert(simd_equal(target.probe,simd_make_uint3(edge,0,0)) && target.layer==edge);
        target.probeSlice({nx,ny,nz});
        assert(target.layer==edge);
        follow.state=NSControlStateValueOn;
        change(follow);
        assert(target.layer==shiftedEdge);
        [panel displayData:obstructed()];
        assert(target.layer==shiftedEdge && [follow.accessibilityHelp containsString:pressureText]);
        target.probeSlice({wall,0,0});
        assert(!follow.state && target.layer==wall && [follow.accessibilityHelp containsString:solid]);
        assert(![follow.accessibilityHelp containsString:pressureText] && ![follow.accessibilityHelp containsString:freshText]);
        [panel displayData:frame(edge)];
        assert(!follow.state && target.layer==wall && [follow.accessibilityHelp containsString:pressureText]);
        [panel displayData:obstructed()];
        assert(!follow.state && target.layer==wall && [follow.accessibilityHelp containsString:solid]);
        target.probeSlice({wall,ny-1,0});
        follow.state=NSControlStateValueOn;
        change(follow);
        assert(target.layer!=wall && [follow.accessibilityHelp containsString:freshText]);
        target.probeSlice({wall,1,0});
        follow.state=NSControlStateValueOn;
        change(follow);
        assert(target.layer==wall && [follow.accessibilityHelp containsString:solid]);
        [panel displayData:frame(edge)];
        assert(target.layer==edge && [follow.accessibilityHelp containsString:pressureText]);
        for (NSString *bad in @[invalid,wrongBytes]) {
            [panel displayData:bad];
            assert(panel.hidden && !target.data);
            [panel displayData:frame(edge)];
            assert(!panel.hidden && target.data);
        }
        [panel configure:nil];
        [panel displayData:frame(edge)];
        assert(panel.hidden && !target.data);
        std::puts(summary);
    }
}
