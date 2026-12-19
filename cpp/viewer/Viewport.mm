#import "Viewport.h"
#import "Schema.h"
#import "StudyChambers.h"
#include "AirDisplay.hpp"
#include "PressureScale.hpp"
#include "StudyVectors.hpp"
#include <array>
#include <cmath>
#include <limits>
#include <numbers>

namespace {
using V3 = simd_float3;
using V4 = simd_float4;
using Matrix = simd_float4x4;
constexpr float infinity = std::numeric_limits<float>::infinity();
constexpr float mmPerMetre = 1000;
constexpr float gridPoints = 40, dragThreshold = 3, zoomRate = 0.14;
constexpr float edgeWidth = 1.05f, highlightWidth = 1.6f;
constexpr int samples = 4, verticesPerLine = 6, triangleSize = 3;
constexpr float packScale = 255;
constexpr float selectionTint = 0.75;
constexpr float noStress = -1;
constexpr NSUInteger stressBufferIndex = 3;
// Keep the sweep and triangulation in step with the manufacturing mesh.
constexpr unsigned ringsPerTurn = 48, tubeSides = 16, verticesPerQuad = 6;
constexpr unsigned boreSectors = 128, portSides = 4;
constexpr unsigned outerWallAndCaps = 3;
constexpr float turnRadians = 2*std::numbers::pi_v<float>;
constexpr double degreesPerRadian = 180/std::numbers::pi;
constexpr float minimumCrankFacing = 0.04f;
constexpr float minSpan = 1e-6f, verticalThreshold = 0.9f;
constexpr V3 poleZ{0,0,1}, poleY{0,1,0};
constexpr NSUInteger pointComponents = 3, recordedSlide = 0;
constexpr NSUInteger vectorComponents=2*pointComponents, gasComponents=4;
constexpr CGFloat keyWidth=188, keyRow=24, keyPad=8, keyBottom=68;
constexpr CGFloat keyCorner=7, keyFontSize=11, keyOpacity=0.89, keyBarHeight=8;
constexpr CGFloat micOffset=23, micRadius=13, micDot=3.5, micStroke=1.5, micIconSize=13, micInk=0.1;
enum class Pass { Shadow, Surface, Outline };
constexpr V4 linePaint = {0.19,0.245,0.318,edgeWidth}, activePaint = {0.025,0.32,0.8,highlightWidth};
NSString *const shaderName = @"Viewport", *const shaderType = @"metal", *const errorDomain = @"Forge";
NSString *const missingDevice = @"This computer has no Metal device available.";
NSString *const background = @"background", *const paper = @"paper", *const colorize = @"colorize";
NSString *const surface = @"surface", *const surfaceColor = @"surfaceColor";
NSString *const outlineFn = @"outline", *const shadowFn = @"shadow";
NSString *const coilFn = @"coil", *const mechanismKey = @"mechanism";
NSString *const chamberFn = @"chamber", *const pressureFn = @"pressure";
NSString *const airFn = @"airLayer", *const airFragmentFn = @"airCell";
NSString *const sectionFn=@"scalarSection", *const sectionFragmentFn=@"scalarCell";
NSString *const vectorsFn=@"studyVector", *const vectorFragmentFn=@"studyArrow";
NSString *const ratiosKey=@"stressRatios";
NSString *const speedScaleKey=@"speedScale", *const pressureScaleKey=@"pressureScale";
NSString *const speedLabel=@"Speed · log   0", *const speedLimit=@"%.3g m/s";
NSString *const pressureLabel=@"Pressure       0", *const pressureLimit=@"%.3g bar abs";
NSString *const gasTemperature=@"Gas temp       0", *const gasXRay=@"Gas X-ray    0", *const temperatureLimit=@"%.0f K";
NSString *const yieldLabel=@"σᵥₘ / yield     0", *const yieldLimit=@"1+";
NSString *const depthMarks=@"⊙  Toward you      ⊗  Away";
NSString *const bodiesKey = @"bodies", *const fixedKey = @"fixed", *const coilsKey = @"coils";
NSString *const travelKey = @"travel";
NSString *const centerKey = @"center";
NSString *const firstBodyKey = @"a", *const secondBodyKey = @"b";
NSString *const startKey = @"start", *const endKey = @"end", *const nameKey = @"name";
NSString *const wireKey = @"wireDiameter", *const meanKey = @"meanDiameter", *const turnsKey = @"turns";
NSString *const freeKey = @"freeLength", *const solidKey = @"solidHeight", *const yieldKey = @"yieldStrength";
NSString *const innerKey = @"inner", *const outerKey = @"outer";
NSString *const scaleFormat = @"%g mm";
NSString *const micSymbol = @"mic.fill", *const micLabel = @"Measurement microphone";
NSArray<NSString *> *const axisLabels = @[@"X", @"Y", @"Z"];

struct Bounds {
    V3 low{infinity, infinity, infinity}, high{-infinity, -infinity, -infinity};
    bool valid() const { return low.x <= high.x; }
    void include(V3 v) { low = simd_min(low,v); high = simd_max(high,v); }
};
struct Part {
    id<MTLBuffer> faces, edges, stress;
    Bounds bounds;
    Bounds travel;
    V4 paint;
    bool hidden = false;
    NSUInteger body = NSNotFound;
    NSUInteger spring = NSNotFound;
    bool draggable = false;
};
struct Uniforms { Matrix clip, world; V4 viewport; Matrix model; };
struct SurfacePaint { V4 tint; unsigned indexed; };
struct PressureDisplay { unsigned sectors; float fraction; };
constexpr float joinToleranceMM=1.e-3f;

// A square passage meets the tangent of a round wall at its centreline.
// Away from the centre the cut intersects that wall farther out. Match
// each trimmed end to the corresponding chord in the neighbouring bore.
float portExtension(const std::vector<PressureField>& fields,V3 end,V3 direction,float offset) {
    for (const auto& bore:fields) {
        if (bore.square || std::abs(offset)>bore.radius) continue;
        const auto centre=end+direction*bore.radius;
        const auto height=simd_dot(centre-bore.base,bore.axis);
        if (height<0 || height>bore.length) continue;
        if (simd_distance(centre,bore.base+bore.axis*height)<joinToleranceMM)
            return bore.radius-std::sqrt(std::max(0.f,bore.radius*bore.radius-offset*offset));
    }
    return 0;
}
struct Coil {
    V4 startRadius, endWire, axisSpan, radial, paint;
    simd_uint4 detail;
    simd_uint2 display;
};
struct Hit { NSInteger index = NSNotFound; float depth = infinity; };

// All render and picking paths share the same rigid transforms. The model
// buffers remain unchanged while the solver advances.
V3 transform(Matrix t, V3 point) {
    return simd_mul(t,simd_make_float4(point,1)).xyz;
}
struct Poses {
    std::vector<Matrix> bodies;
    Matrix model(NSUInteger body) const {
        return body<bodies.size() ? bodies[body] : matrix_identity_float4x4;
    }
    Bounds bounds(const Part &p) const {
        if (p.body==NSNotFound) return p.bounds;
        const auto matrix=model(p.body);
        // Project the vertices rather than a rotated enclosing box. This
        // keeps dimensions and selection framing tight on curved profiles.
        Bounds b;
        auto v=static_cast<const V3 *>(p.faces.contents);
        for (NSUInteger i=0;i<p.faces.length/sizeof(V3);++i) b.include(transform(matrix,v[i]));
        return b;
    }
};
V3 point(NSArray *coordinates) {
    return {[coordinates[0] floatValue],[coordinates[1] floatValue],[coordinates[2] floatValue]};
}

V3 reference(V3 axis) {
    const auto pole=std::abs(axis.z)<verticalThreshold ? poleZ : poleY;
    return simd_normalize(simd_cross(axis,pole));
}

struct Spring {
    NSUInteger part,a,b;
    V3 start,end;
    float freeLength,solidHeight;
    id<MTLBuffer> fibres;
    Coil wire{};

    bool load(id<MTLDevice> device,NSDictionary *spec,NSUInteger index,NSUInteger bodyCount) {
        NSArray *first=spec[startKey], *second=spec[endKey];
        if (first.count!=pointComponents || second.count!=pointComponents) return false;
        part=index;
        a=[spec[firstBodyKey] unsignedIntegerValue];
        b=[spec[secondBodyKey] unsignedIntegerValue];
        start=point(first);
        end=point(second);
        if (a>=bodyCount || b>=bodyCount || !(simd_distance(start,end)>minSpan)) return false;
        const unsigned turns=[spec[turnsKey] unsignedIntValue];
        const float radius=[spec[meanKey] floatValue]/2, gauge=[spec[wireKey] floatValue]/2;
        freeLength=[spec[freeKey] floatValue];
        solidHeight=[spec[solidKey] floatValue];
        const float yield=[spec[yieldKey] floatValue];
        NSArray *inner=spec[innerKey], *outer=spec[outerKey];
        if (!turns || !(radius>gauge && gauge>0 && solidHeight>0 && freeLength>=solidHeight) ||
            !(yield>0) || !inner.count || inner.count!=outer.count) return false;
        wire.detail={turns*ringsPerTurn,tubeSides,turns,unsigned(inner.count-1)};
        wire.startRadius.w=radius;
        wire.endWire.w=gauge;
        // The solver supplies Pa per metre. Upload the ratios per mm once,
        // independent of the changing seat separation and display mode.
        fibres=[device newBufferWithLength:inner.count*sizeof(simd_float2) options:MTLResourceStorageModeShared];
        if (!fibres) return false;
        auto samples=static_cast<simd_float2 *>(fibres.contents);
        for (NSUInteger i=0;i<inner.count;++i)
            samples[i]=simd_float2{[inner[i] floatValue],[outer[i] floatValue]}/yield/mmPerMetre;
        return true;
    }

    Bounds update(const Poses& poses) {
        const auto second=poses.model(b);
        const auto from=transform(poses.model(a),start), to=transform(second,end);
        const auto gap=simd_distance(from,to);
        const auto design=simd_normalize(end-start);
        auto rotate=[&](V3 v){ return simd_mul(second,simd_make_float4(v,0)).xyz; };
        const V3 axis=gap>minSpan ? (to-from)/gap : rotate(design);
        // The coil remains seated on B at lift-off. Only pitch changes.
        const auto span=std::clamp(gap,solidHeight,freeLength);
        const auto seat=to-axis*span;
        auto radial=rotate(reference(design));
        radial-=axis*simd_dot(axis,radial);
        radial=simd_length(radial)>minSpan ? simd_normalize(radial) : reference(axis);
        wire.startRadius.xyz=seat;
        wire.endWire.xyz=to;
        wire.axisSpan=simd_make_float4(axis,span);
        wire.radial=simd_make_float4(radial,freeLength-span);
        // A cheap conservative envelope for shadow placement each frame.
        const auto gauge=wire.endWire.w;
        const auto low=seat+axis*gauge, high=to-axis*gauge;
        const V3 projection{simd_length(axis.yz),simd_length(axis.xz),simd_length(axis.xy)};
        const auto extent=wire.startRadius.w*projection+gauge;
        return {simd_min(low,high)-extent,simd_max(low,high)+extent};
    }

    // Only reconstruct the current sweep on the CPU for picking or measuring.
    // Using the original design mesh here would hit wires at their old pitch.
    template<class Visit> void triangles(Visit visit) const {
        const auto axis=wire.axisSpan.xyz, radial=wire.radial.xyz;
        const auto transverse=simd_cross(axis,radial);
        const auto gauge=wire.endWire.w, radius=wire.startRadius.w;
        const auto pitch=(wire.axisSpan.w-2*gauge)/wire.detail.z;
        const auto rings=wire.detail.x;
        std::array<V3,tubeSides> previous{},current;
        for (unsigned i=0;i<=rings;++i) {
            const float turn=float(i)/ringsPerTurn, angle=turnRadians*turn;
            const auto outward=radial*std::cos(angle)+transverse*std::sin(angle);
            const auto tangent=simd_normalize(axis*pitch+simd_cross(axis,outward)*turnRadians*radius);
            const auto binormal=simd_cross(tangent,outward);
            const auto center=wire.startRadius.xyz+axis*(gauge+turn*pitch)+outward*radius;
            for (unsigned j=0;j<tubeSides;++j) {
                const auto phi=turnRadians*j/tubeSides;
                current[j]=center+gauge*(outward*std::cos(phi)+binormal*std::sin(phi));
            }
            for (unsigned j=0;j<tubeSides;++j) {
                const auto next=(j+1)%tubeSides;
                if (i) {
                    visit(previous[j],previous[next],current[next]);
                    visit(previous[j],current[next],current[j]);
                }
                if (!i) visit(center,current[next],current[j]);
                if (i==rings) visit(center,current[j],current[next]);
            }
            previous=current;
        }
    }
};

// The depth of a surface pick fixes a camera-facing drag plane for every
// orientation, including a front or side view. Screen Y increases downward.
V3 unproject(const viewer::Camera &camera, NSSize size, NSPoint screen, float depth) {
    const auto inverse=simd_inverse(camera.matrix());
    const V3 clip{float(2*screen.x/size.width-1),float(1-2*screen.y/size.height),depth};
    return transform(inverse,clip);
}

// The rotation plane passes through the surface that was picked. The front
// and back of a thick flywheel can project to very different screen centres.
struct CrankPlane {
    V3 center{}, axis{}, origin{}, ray{}, previous{};
    double degrees{};
    bool held{};

    bool begin(const viewer::Camera& camera,V3 picked) {
        const V3 view=simd_normalize(simd_transpose(camera.matrix()).columns[2].xyz);
        const float facing=simd_dot(view,axis);
        if (std::abs(facing)<minimumCrankFacing) return false;
        ray=view/facing;
        origin=center+axis*simd_dot(picked-center,axis);
        previous=picked-origin;
        degrees=0;
        held=simd_length(previous)>dragThreshold*camera.unitsPerPoint();
        return held;
    }
    bool move(const viewer::Camera& camera,V3 pointOnRay) {
        const V3 offset=pointOnRay-origin;
        const V3 radius=offset-ray*simd_dot(offset,axis);
        // Crossing the spindle has no defined angle. Take a new bearing on
        // the other side rather than injecting a half-turn into the engine.
        if (simd_length(radius)<=dragThreshold*camera.unitsPerPoint()) { previous={}; return false; }
        if (simd_length_squared(previous)==0) { previous=radius; return false; }
        const double sine=simd_dot(axis,simd_cross(previous,radius));
        const double cosine=simd_dot(previous,radius);
        degrees+=std::atan2(sine,cosine)*degreesPerRadian;
        previous=radius;
        return true;
    }
};

V4 paintFromHex(NSString *color) {
    const auto code = strtoul(color.UTF8String+1, nullptr, 16);
    return V4{float(code >> 16),float((code >> 8) & 255),float(code & 255),0}/packScale;
}
id<MTLBuffer> upload(id<MTLDevice> device, NSString *text, Bounds *bounds) {
    NSData *bytes = [[NSData alloc] initWithBase64EncodedString:text options:0];
    const auto count = bytes.length / (sizeof(float)*3);
    if (!count) return nil;
    auto buffer = [device newBufferWithLength:count*sizeof(V3) options:MTLResourceStorageModeShared];
    const auto src = static_cast<const float *>(bytes.bytes);
    auto dst = static_cast<V3 *>(buffer.contents);
    for (size_t i = 0; i < count; ++i) {
        const auto p = src + 3*i;
        dst[i] = V3{p[0],p[1],p[2]}*mmPerMetre;
        if (bounds) bounds->include(dst[i]);
    }
    return buffer;
}

float niceLength(float scale) {
    float base = std::pow(10.f, std::floor(std::log10(scale)));
    return base * (scale >= base*5 ? 5 : scale >= base*2 ? 2 : 1);
}
float cross(V3 a, V3 b) { return a.x*b.y - a.y*b.x; }
float depthAt(V3 sample, V3 a, V3 b, V3 c) {
    auto ab=b-a, ac=c-a, p=sample-a;
    float area = cross(ab, ac);
    if (area == 0) return infinity;
    float u = cross(p, ac)/area, v = cross(ab, p)/area;
    return (u<0 || v<0 || u+v>1) ? infinity : a.z+ab.z*u+ac.z*v;
}
NSPoint cursor(NSView *view, NSEvent *event) {
    auto point = [view convertPoint:event.locationInWindow fromView:nil];
    if (!view.isFlipped) point.y = view.bounds.size.height - point.y;
    return point;
}
}

// A transparent, non-interactive overlay keeps text sharp at the display scale.
@interface Axes : NSView
@property(nonatomic) CGFloat transportTop;
@property(nonatomic) viewer::Camera camera;
@property(nonatomic) float vectorLimit, gasLimit;
@property(nonatomic) BOOL thermal, thermalXRay;
@property(nonatomic) BOOL sheetStress;
@property(nonatomic) BOOL hasMic;
@property(nonatomic) V3 micPosition;
@end
@implementation Axes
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
        V3 basis{}; basis[i]=radius*_camera.unitsPerPoint();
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
    auto length=niceLength(110*_camera.unitsPerPoint()), width=length/_camera.unitsPerPoint();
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

@interface Viewport () <MTKViewDelegate>
@end
@implementation Viewport {
    viewer::Camera _camera;
    V3 _lastListener;
    std::vector<Part> _parts;
    Poses _poses;
    float _groundZ;
    std::vector<float> _bodyStress;
    std::vector<Spring> _springs;
    std::vector<PressureField> _fields;
    std::vector<viewer::study::Sample> _vectors;
    float _vectorLimit, _gasLimitPa;
    double _thermalLimitK;
    BOOL _studyGas, _thermal;
    NSUInteger _deformedPart;
    Bounds _fragmentTravel;
    BOOL _fractureStudy, _manualCamera;
    id<MTLBuffer> _airCells;
    id<MTLBuffer> _sectionColours;
    viewer::slice::Section _section;
    viewer::slice::Display _sectionDisplay;
    cad::air::Grid _airGrid;
    float _ambient, _ambientK, _airRange;
    id<MTLCommandQueue> _queue;
    id<MTLRenderPipelineState> _ground, _solid, _line, _shadow, _coil, _pressure, _air, _vectorPipeline;
    id<MTLRenderPipelineState> _sectionPipeline;
    id<MTLDepthStencilState> _depth, _readOnlyDepth;
    Axes *_axes;
    NSPoint _dragStart, _previous;
    NSTimeInterval _dragStarted;
    BOOL _dragged, _recording, _slide;
    NSInteger _grabIndex;
    float _grabDepth;
    NSIndexSet *_crankBodies;
    CrankPlane _crank;
}

- (instancetype)initWithFrame:(NSRect)frame error:(NSError **)error {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    if (!device) {
        *error = [NSError errorWithDomain:errorDomain code:1 userInfo:@{NSLocalizedDescriptionKey:missingDevice}];
        return nil;
    }
    self=[super initWithFrame:frame device:device];
    if (!self) return nil;
    self.depthStencilPixelFormat=MTLPixelFormatDepth32Float;
    self.sampleCount=[device supportsTextureSampleCount:samples] ? samples : 1;
    self.paused=YES;
    self.enableSetNeedsDisplay=YES;
    self.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    _queue=[device newCommandQueue];
    auto url=[NSBundle.mainBundle URLForResource:shaderName withExtension:shaderType];
    NSString *source=[NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:error];
    if (!source) return nil;
    auto lib=[device newLibraryWithSource:source options:nil error:error];
    if (!lib) return nil;
    auto pipeline=[&](NSString *vertex,NSString *fragment,bool translucent=false) {
        auto d=[MTLRenderPipelineDescriptor new];
        d.vertexFunction=[lib newFunctionWithName:vertex];
        d.fragmentFunction=[lib newFunctionWithName:fragment];
        d.colorAttachments[0].pixelFormat=self.colorPixelFormat;
        if (translucent) {
            auto color=d.colorAttachments[0];
            color.blendingEnabled=YES;
            color.sourceRGBBlendFactor=MTLBlendFactorSourceAlpha;
            color.destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
            color.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
        }
        d.depthAttachmentPixelFormat=self.depthStencilPixelFormat;
        d.rasterSampleCount=self.sampleCount;
        return [device newRenderPipelineStateWithDescriptor:d error:error];
    };
    if (!(_ground=pipeline(background,paper)) || !(_solid=pipeline(surface,surfaceColor)) || !(_coil=pipeline(coilFn,colorize)) ||
        !(_line=pipeline(outlineFn,colorize)) || !(_shadow=pipeline(shadowFn,colorize)) ||
        !(_vectorPipeline=pipeline(vectorsFn,vectorFragmentFn,true)) ||
        !(_sectionPipeline=pipeline(sectionFn,sectionFragmentFn)) ||
        !(_pressure=pipeline(chamberFn,pressureFn,true)) || !(_air=pipeline(airFn,airFragmentFn,true))) return nil;
    auto descriptor=[MTLDepthStencilDescriptor new];
    descriptor.depthCompareFunction=MTLCompareFunctionLessEqual;
    descriptor.depthWriteEnabled=YES;
    _depth=[device newDepthStencilStateWithDescriptor:descriptor];
    descriptor.depthWriteEnabled=NO;
    _readOnlyDepth=[device newDepthStencilStateWithDescriptor:descriptor];
    _selection=NSNotFound;
    _grabIndex=NSNotFound;
    _showGrid=_showEdges=YES;
    _axes=[[Axes alloc] initWithFrame:self.bounds];
    _axes.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    [self addSubview:_axes];
    self.delegate=self;
    return self;
}
- (void)load:(NSDictionary *)scene fit:(BOOL)fit {
    [self cancelGrab];
    NSDictionary *motion=scene[field::motion];
    NSDictionary *mechanism=scene[mechanismKey];
    NSArray *bodies=mechanism[bodiesKey] ?: motion[field::bodies], *fixed=mechanism[fixedKey];
    _recording=!mechanism && motion;
    _slide=_recording && motion[field::axis];
    _crankBodies=nil;
    NSDictionary *handle=scene[field::crankHandle];
    if (_recording && !_slide && [handle isKindOfClass:NSDictionary.class]) {
        NSArray *axis=handle[field::axis], *center=handle[centerKey];
        auto valid=[](NSArray *components) {
            if (![components isKindOfClass:NSArray.class] || components.count!=pointComponents) return false;
            for (NSNumber *v in components)
                if (![v isKindOfClass:NSNumber.class] || !std::isfinite(v.floatValue)) return false;
            return true;
        };
        if (valid(axis) && valid(center) && simd_length(point(axis))>minSpan &&
            [handle[field::bodies] isKindOfClass:NSArray.class]) {
            _crank.center=point(center)*mmPerMetre;
            _crank.axis=simd_normalize(point(axis));
            auto indices=[NSMutableIndexSet indexSet];
            for (NSString *name in handle[field::bodies]) {
                const auto index=[bodies indexOfObject:name];
                if (index!=NSNotFound) [indices addIndex:index];
            }
            _crankBodies=indices;
        }
    }
    _poses.bodies.assign(_slide?1:bodies.count,matrix_identity_float4x4);
    _bodyStress.clear();
    _fields.clear();
    self.studyVectors=nil;
    _studyGas=_thermal=NO;
    _deformedPart=NSNotFound;
    // Live studies may start with a single sample and an estimated range.
    // Recorded studies use the same full scale throughout playback.
    _vectorLimit=[motion[speedScaleKey] floatValue];
    _gasLimitPa=[motion[pressureScaleKey] floatValue];
    _thermalLimitK=viewer::pressure::ignitionRangeK;
    for (NSDictionary *sample in motion[field::samples]) {
        _vectorLimit=std::max(_vectorLimit,[sample[field::maxSpeed] floatValue]);
        [self expandStudyLimits:sample[field::gas] temperatureK:sample[field::temperature] chambers:sample[field::chambers]];
    }
    _airCells=nil;
    _sectionColours=nil;
    _springs.clear();
    NSMutableDictionary *coils=[NSMutableDictionary dictionary];
    for (NSDictionary *spec in mechanism[coilsKey]) if (spec[nameKey]) coils[spec[nameKey]]=spec;
    NSArray *delta=motion[field::offset];
    if (delta.count==pointComponents)
        [self applySlideOffset:V3{[delta[0] floatValue],[delta[1] floatValue],[delta[2] floatValue]}];
    NSArray *solids=scene[field::parts];
    NSDictionary *initial=[motion[field::samples] firstObject];
    NSArray *replacedPath=initial[field::replacement][field::path];
    _fractureStudy=replacedPath && (initial[field::torn] || initial[field::sheared]);
    _fragmentTravel={};
    if (fit) _parts.clear();
    _parts.resize(solids.count);
    for (NSUInteger i=0;i<solids.count;++i) {
        NSDictionary *item=solids[i];
        if ([replacedPath isEqual:item[field::path]]) _deformedPart=i;
        Part& part=_parts[i];
        part.bounds={};
        part.stress=nil;
        part.spring=NSNotFound;
        NSString *root=[item[field::path] firstObject];
        part.body=bodies ? [bodies indexOfObject:root] : NSNotFound;
        part.travel={};
        NSArray *travel=mechanism[travelKey];
        if (part.body<travel.count) {
            for (NSArray *offset in travel[part.body])
                if (offset.count==pointComponents) part.travel.include(point(offset));
        }
        part.draggable=part.body<fixed.count && ![fixed[part.body] boolValue];
        if (_slide && [motion[field::names] containsObject:root]) part.body=recordedSlide;
        // The part still owns selection and visibility. Its changing helix
        // replaces the export snapshot instead of drawing a second spring.
        if (NSDictionary *spec=coils[root]) {
            Spring spring;
            if (spring.load(self.device,spec,i,bodies.count)) {
                part.paint=paintFromHex(item[field::color]);
                part.body=NSNotFound;
                part.draggable=false;
                part.faces=part.edges=nil;
                part.spring=_springs.size();
                _springs.push_back(spring);
                continue;
            }
        }
        [self replacePart:item atIndex:i];
    }
    [self updateCoils];
    // Anchor the grid and shadow receiver to the design pose. Rotating a
    // wheel's bounding box would otherwise lower the floor four times per turn.
    float floorZ=infinity;
    for (NSUInteger i=0;i<_parts.size();++i) {
        const auto& part=_parts[i];
        const auto bounds=part.spring==NSNotFound && !_slide ? part.bounds : [self boundsForPart:i];
        if (bounds.valid()) floorZ=std::min(floorZ,bounds.low.z);
    }
    _groundZ=std::isfinite(floorZ) ? floorZ : 0;
    if (fit || _selection>=(NSInteger)_parts.size()) _selection=NSNotFound;
    if (fit) [self fitSelection:NO];
    self.needsDisplay=YES;
}
- (void)replacePart:(NSDictionary *)item atIndex:(NSUInteger)index {
    if (index>=_parts.size()) return;
    Part& part=_parts[index];
    part.paint=paintFromHex(item[field::color]);
    part.bounds={};
    part.faces=upload(self.device,item[field::triangles],&part.bounds);
    part.edges=upload(self.device,item[field::edges],nullptr);
    part.stress=nil;
    if (NSString *ratios=item[ratiosKey]) {
        NSData *data=[[NSData alloc] initWithBase64EncodedString:ratios options:0];
        if (data.length && data.length==part.faces.length/sizeof(V3)*sizeof(float))
            part.stress=[self.device newBufferWithBytes:data.bytes length:data.length options:MTLResourceStorageModeShared];
    }
    self.needsDisplay=YES;
}
- (void)expandStudyLimits:(NSArray<NSNumber *> *)gas temperatureK:(NSNumber *)temperature
                 chambers:(NSArray<NSDictionary *> *)chambers {
    if (gas.count==gasComponents) _gasLimitPa=std::max(_gasLimitPa,[gas.lastObject floatValue]);
    _thermalLimitK=viewer::pressure::expandKelvin(_thermalLimitK,temperature.doubleValue);
    for (NSDictionary *row in chambers) {
        _gasLimitPa=std::max(_gasLimitPa,[row[field::pressurePa] floatValue]);
        _thermalLimitK=viewer::pressure::expandKelvin(_thermalLimitK,[row[field::temperature] doubleValue]);
    }
}
- (void)applyStudyGas:(NSArray<NSNumber *> *)gas temperatureK:(NSNumber *)temperature
              chambers:(NSArray<NSDictionary *> *)chambers {
    if (!_studyGas && !gas) return;
    _fields.clear();
    [self expandStudyLimits:gas temperatureK:temperature chambers:chambers];
    const auto kelvin=temperature.doubleValue;
    _thermal=temperature!=nil;
    _studyGas=gas.count==gasComponents && (_thermal ? kelvin>0 && std::isfinite(kelvin) : _gasLimitPa>0);
    if (_studyGas && chambers.count) {
        for (NSDictionary *row in chambers) {
            const auto c=viewer::study::chamber(row);
            const auto tint=_thermal ? viewer::pressure::color(c.temperature/_thermalLimitK,viewer::pressure::thermalPalette)
                                     : viewer::pressure::color(c.pressure/_gasLimitPa);
            _fields.push_back({c.base*mmPerMetre,c.axis,reference(c.axis),tint,c.radius*mmPerMetre,c.length*mmPerMetre});
        }
    } else if (_studyGas) {
        const float base=[gas[0] floatValue]*mmPerMetre;
        const float length=[gas[1] floatValue]*mmPerMetre;
        const float radius=[gas[2] floatValue]*mmPerMetre;
        const auto tint=_thermal ? viewer::pressure::color(kelvin/_thermalLimitK,viewer::pressure::thermalPalette)
                                 : viewer::pressure::color([gas.lastObject doubleValue]/_gasLimitPa);
        _fields.push_back({poleZ*base,poleZ,-poleY,tint,radius,length});
    }
    self.needsDisplay=YES;
}
- (void)setStudyVectors:(NSArray<NSNumber *> *)values {
    _studyVectors=[values copy];
    _vectors.clear();
    for (NSUInteger i=0;i+vectorComponents<=values.count;i+=vectorComponents) {
        auto triple=[&](NSUInteger j)->V3 {
            return {[values[j] floatValue],[values[j+1] floatValue],[values[j+2] floatValue]};
        };
        const auto velocity=triple(i+pointComponents);
        _vectorLimit=std::max(_vectorLimit,simd_length(velocity));
        _vectors.push_back({triple(i)*mmPerMetre,velocity});
    }
    self.needsDisplay=YES;
}
- (void)setShowStudyVectors:(BOOL)on { _showStudyVectors=on; self.needsDisplay=YES; }
- (void)applySlideOffset:(V3)offset {
    if (!_slide || !std::isfinite(offset.x) || !std::isfinite(offset.y) || !std::isfinite(offset.z)) return;
    _poses.bodies[recordedSlide].columns[3]=simd_make_float4(offset,1);
    self.needsDisplay=YES;
}
- (void)applyTransforms:(const std::vector<Matrix>&)transforms {
    if (_slide || transforms.size()!=_poses.bodies.size()) return;
    _poses.bodies=transforms;
    [self updateCoils];
    self.needsDisplay=YES;
}
- (void)applyBodyStress:(const std::vector<float>&)ratios {
    if (!_recording && ratios.size()==_poses.bodies.size()) _bodyStress=ratios;
    else _bodyStress.clear();
    if (_showStress) self.needsDisplay=YES;
}
- (void)applyPressure:(const std::vector<PressureField>&)fields {
    _fields=fields;
    if (_pressureMode!=PressureMode::Off) self.needsDisplay=YES;
}
- (void)applyScalarSlice:(NSData *)values shape:(simd_uint3)shape lowerMM:(V3)lower
                 upperMM:(V3)upper plane:(SlicePlane)plane layer:(unsigned)layer
                 mixture:(BOOL)mixture pressureMax:(float)limit probe:(simd_uint3)probe {
    if (!values && !_sectionColours) return;
    self.needsDisplay=YES;
    _sectionColours=nil;
    _section={shape,viewer::slice::axes(plane),layer,lower,upper};
    if (!values || !_section.valid(values.length) || _section.size()>self.device.maxBufferLength/sizeof(V3)) return;
    auto colours=[self.device newBufferWithLength:_section.size()*sizeof(V3) options:MTLResourceStorageModeShared];
    if (!colours || !_section.paint({static_cast<const std::byte *>(values.bytes),values.length},mixture,limit,
                                    {static_cast<V3 *>(colours.contents),_section.size()})) return;
    _sectionDisplay=_section.display(probe);
    _sectionColours=colours;
}
- (void)applyAir:(const cad::air::State *)state range:(float)range ambientK:(float)ambientK {
    _ambientK=ambientK;
    if (state) {
        _airGrid=state->grid;
        _ambient=float(state->ambient);
        _airRange=range;
    }
    const auto count=std::size_t(_airGrid.width)*_airGrid.width*_airGrid.depth;
    // Preserve an immutable snapshot while a previous frame is on the GPU.
    const bool valid=state && count && state->field.size()==count*viewer::air::fieldsPerCell;
    _airCells=valid ? [self.device newBufferWithBytes:state->field.data()
        length:state->field.size()*sizeof(float) options:MTLResourceStorageModeShared] : nil;
    if (_pressureMode!=PressureMode::Off) self.needsDisplay=YES;
}
- (void)updateCoils {
    for (auto &s:_springs) _parts[s.part].bounds=s.update(_poses);
}
- (Bounds)boundsForPart:(NSUInteger)i {
    const auto& part=_parts.at(i);
    if (part.spring==NSNotFound) return _poses.bounds(part);
    Bounds bounds;
    _springs[part.spring].triangles([&](V3 a,V3 b,V3 c) {
        bounds.include(a);
        bounds.include(b);
        bounds.include(c);
    });
    return bounds;
}
- (void)fitSelection:(BOOL)selected {
    [self cancelGrab];
    _manualCamera=selected && _selection!=NSNotFound;
    _fragmentTravel={};
    _camera.resize(self.bounds.size.width,self.bounds.size.height);
    Bounds bounds;
    for (NSInteger i=0;i<(NSInteger)_parts.size();++i) {
        if (_parts[i].hidden || (selected && _selection!=NSNotFound && _selection!=i)) continue;
        const auto partBounds=[self boundsForPart:i];
        if (partBounds.valid()) {
            bounds.include(partBounds.low);
            bounds.include(partBounds.high);
            const auto& p=_parts[i];
            if ((!selected || _selection==NSNotFound) && p.travel.valid() && p.bounds.valid()) {
                bounds.include(p.bounds.low+p.travel.low);
                bounds.include(p.bounds.high+p.travel.high);
            }
        }
    }
    if (bounds.valid()) _camera.fit(bounds.low,bounds.high,_fitInsets.top,_fitInsets.bottom,
                                    _fitInsets.left,_fitInsets.right);
    self.needsDisplay=YES;
}
- (void)orient:(viewer::View)view { _camera.orient(view); [self fitSelection:NO]; }
- (V3)listenerPositionMM { return _camera.listenerPositionMM(); }
- (void)showMicrophoneAtMM:(V3)position {
    if (!std::isfinite(position.x) || !std::isfinite(position.y) || !std::isfinite(position.z)) {
        [self hideMicrophone];
        return;
    }
    if (_axes.hasMic && simd_equal(_axes.micPosition,position)) return;
    _axes.micPosition=position;
    _axes.hasMic=YES;
    _axes.needsDisplay=YES;
}
- (void)hideMicrophone {
    if (!_axes.hasMic) return;
    _axes.hasMic=NO;
    _axes.needsDisplay=YES;
}
- (void)setSelection:(NSInteger)i { _selection=i; self.needsDisplay=YES; }
- (void)setShowEdges:(BOOL)on { _showEdges=on; self.needsDisplay=YES; }
- (void)setShowGrid:(BOOL)on { _showGrid=on; self.needsDisplay=YES; }
- (void)setShowStress:(BOOL)on { _showStress=on; self.needsDisplay=YES; }
- (void)setPressureMode:(PressureMode)mode { _pressureMode=mode; self.needsDisplay=YES; }
- (void)setSliceFraction:(float)fraction {
    _sliceFraction=std::isfinite(fraction) ? std::clamp(fraction,-1.f,1.f) : 0;
    if (_pressureMode==PressureMode::Slice) self.needsDisplay=YES;
}
- (void)toggleHidden:(NSInteger)i {
    if (i<0 || i>=(NSInteger)_parts.size()) return;
    if (i==_grabIndex) [self cancelGrab];
    _parts[i].hidden=!_parts[i].hidden;
    if (_parts[i].hidden && _selection==i) _selection=NSNotFound;
    self.needsDisplay=YES;
}
- (BOOL)hiddenPart:(NSInteger)i { return i>=0 && i<(NSInteger)_parts.size() && _parts[i].hidden; }
- (void)showAll { for (auto &p : _parts) p.hidden=false; self.needsDisplay=YES; }
- (V3)dimensions:(NSInteger)i {
    const auto b=[self boundsForPart:i];
    return b.high-b.low;
}
- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {
    _camera.resize(self.bounds.size.width,self.bounds.size.height);
    self.needsDisplay=YES;
}
- (void)drawInMTKView:(MTKView *)view {
    auto pass=self.currentRenderPassDescriptor;
    if (!pass) return;
    auto cmd=[_queue commandBuffer];
    auto encoder=[cmd renderCommandEncoderWithDescriptor:pass];
    auto size=self.bounds.size;
    _camera.resize(size.width,size.height);
    const bool sheet=_deformedPart<_parts.size() && !_parts[_deformedPart].hidden;
    // Keep departing fragments in view without zooming back in as they
    // rotate. Leave the camera alone as soon as the user frames a detail.
    if (sheet && _fractureStudy && !_manualCamera) {
        if (!_fragmentTravel.valid()) {
            for (const auto &p:_parts) if (!p.hidden && p.bounds.valid()) {
                _fragmentTravel.include(p.bounds.low);
                _fragmentTravel.include(p.bounds.high);
            }
        }
        const auto &bounds=_parts[_deformedPart].bounds;
        if (bounds.valid()) {
            _fragmentTravel.include(bounds.low);
            _fragmentTravel.include(bounds.high);
            _camera.fit(_fragmentTravel.low,_fragmentTravel.high,_fitInsets.top,_fitInsets.bottom,
                        _fitInsets.left,_fitInsets.right);
        }
    }
    const bool vectors=_showStudyVectors && (_deformedPart==NSNotFound || sheet) && !_vectors.empty();
    _axes.transportTop=_fitInsets.bottom;
    _axes.vectorLimit=vectors ? _vectorLimit : 0;
    _axes.sheetStress=sheet && _parts[_deformedPart].stress;
    _axes.thermal=_studyGas && _thermal;
    _axes.thermalXRay=_axes.thermal && _fractureStudy;
    _axes.gasLimit=!_studyGas ? 0 : _thermal ? _thermalLimitK : _gasLimitPa/viewer::pressure::paPerBar;
    _axes.camera=_camera; _axes.needsDisplay=YES;
    const auto clip=_camera.matrix();
    float spacing=_showGrid ? niceLength(_camera.unitsPerPoint()*gridPoints) : 0;
    Uniforms u{clip,simd_inverse(clip),{float(size.width),float(size.height),spacing,_groundZ},
               matrix_identity_float4x4};
    [encoder setRenderPipelineState:_ground];
    [encoder setFragmentBytes:&u length:sizeof u atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:triangleSize];
    auto draw=[&](id<MTLRenderPipelineState> pipeline, Pass pass) {
        const bool edge=pass==Pass::Outline;
        [encoder setRenderPipelineState:pipeline];
        NSUInteger last=NSNotFound;
        bool first=true;
        for (NSUInteger i=0;i<_parts.size();++i) {
            const auto &p=_parts[i];
            if (p.hidden) continue;
            const BOOL selected=_selection==(NSInteger)i;
            V4 color=edge ? (selected ? activePaint : linePaint) : p.paint;
            if (selected && !edge) color.w=selectionTint;
            auto buffer=edge ? p.edges : p.faces;
            if (!buffer) continue;
            auto count=buffer.length/sizeof(V3);
            if (first || p.body!=last) {
                u.model=_poses.model(p.body);
                [encoder setVertexBytes:&u length:sizeof u atIndex:1];
                first=false;
                last=p.body;
            }
            if (pass==Pass::Surface) {
                if (p.stress) [encoder setVertexBuffer:p.stress offset:0 atIndex:stressBufferIndex];
                else {
                    const float ratio=_showStress && p.body<_bodyStress.size() && std::isfinite(_bodyStress[p.body])
                        ? _bodyStress[p.body] : noStress;
                    [encoder setVertexBytes:&ratio length:sizeof ratio atIndex:stressBufferIndex];
                }
                const SurfacePaint paint{color,unsigned(p.stress!=nil)};
                [encoder setVertexBytes:&paint length:sizeof paint atIndex:2];
            } else [encoder setVertexBytes:&color length:sizeof color atIndex:2];
            [encoder setVertexBuffer:buffer offset:0 atIndex:0];
            [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:edge?count/2*verticesPerLine:count];
        }
        if (edge || _springs.empty()) return;
        [encoder setRenderPipelineState:_coil];
        [encoder setVertexBytes:&u length:sizeof u atIndex:1];
        for (const auto &spring:_springs) {
            const auto &part=_parts[spring.part];
            if (part.hidden) continue;
            auto coil=spring.wire;
            coil.display={unsigned(pass==Pass::Shadow),unsigned(_showStress)};
            coil.paint=part.paint;
            if (_selection==NSInteger(spring.part)) coil.paint.w=selectionTint;
            const auto count=(coil.detail.x+1)*tubeSides*verticesPerQuad;
            [encoder setVertexBytes:&coil length:sizeof coil atIndex:0];
            [encoder setVertexBuffer:spring.fibres offset:0 atIndex:2];
            [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:count];
        }
    };
    if (clip.columns[2].z<0) draw(_shadow,Pass::Shadow);
    [encoder setDepthStencilState:_depth];
    draw(_solid,Pass::Surface);
    if (_showEdges) draw(_line,Pass::Outline);
    if (_sectionColours) {
        [encoder setRenderPipelineState:_sectionPipeline];
        [encoder setVertexBytes:&_sectionDisplay length:sizeof _sectionDisplay atIndex:0];
        [encoder setVertexBytes:&u length:sizeof u atIndex:1];
        [encoder setFragmentBuffer:_sectionColours offset:0 atIndex:0];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:verticesPerQuad];
    }
    if (vectors) {
        const auto glyphs=viewer::study::project(_camera,size.width,size.height,_vectors,_vectorLimit);
        if (!glyphs.empty()) {
            auto buffer=[self.device newBufferWithBytes:glyphs.data() length:glyphs.size()*sizeof(glyphs.front())
                                                  options:MTLResourceStorageModeShared];
            [encoder setRenderPipelineState:_vectorPipeline];
            [encoder setVertexBuffer:buffer offset:0 atIndex:0];
            [encoder setVertexBytes:&u length:sizeof u atIndex:1];
            [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:verticesPerQuad
                     instanceCount:glyphs.size()];
        }
    }
    // The sealed disk has no cutaway. Its thermal overlay shows gas through
    // the shell without assigning any thermal state to the solid itself.
    // The chamber data never enters the CAD mesh, fit or picking paths.
    if ((_studyGas || _pressureMode!=PressureMode::Off) && !_fields.empty()) {
        if (_axes.thermalXRay) [encoder setDepthStencilState:nil];
        const bool volume=_studyGas || _pressureMode==PressureMode::Volume;
        if (volume) {
            auto depth=[&](const PressureField &f) {
                return _camera.project(f.base+f.axis*(f.length*0.5f)).z;
            };
            std::sort(_fields.begin(),_fields.end(),[&](const auto &a,const auto &b){ return depth(a)>depth(b); });
            // Shade each gas entry once. A ray through an annulus can
            // encounter two entries, so draw the inner wall first.
            [encoder setFrontFacingWinding:MTLWindingCounterClockwise];
            [encoder setCullMode:MTLCullModeBack];
        }
        [encoder setRenderPipelineState:_pressure];
        [encoder setVertexBytes:&u length:sizeof u atIndex:1];
        for (auto field:_fields) {
            if (!(field.radius>field.innerRadius && field.innerRadius>=0 && field.length>0)) continue;
            const float scale=field.sliceRadius>0 ? field.sliceRadius : field.radius;
            const float offset=_sliceFraction*scale;
            if (!volume && std::abs(offset)>field.radius) continue;
            if (!volume && field.square) {
                const auto start=portExtension(_fields,field.base,-field.axis,offset);
                const auto end=portExtension(_fields,field.base+field.axis*field.length,field.axis,offset);
                field.base-=start*field.axis;
                field.length+=start+end;
            }
            const unsigned sides=field.square ? portSides : boreSectors;
            const unsigned bands=outerWallAndCaps+unsigned(field.innerRadius>0);
            const PressureDisplay display{volume ? sides : 0, offset/field.radius};
            [encoder setVertexBytes:&display length:sizeof display atIndex:2];
            [encoder setVertexBytes:&field length:sizeof field atIndex:0];
            [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0
                        vertexCount:verticesPerQuad*(volume ? sides*bands : 1)];
        }
    }
    if (_pressureMode!=PressureMode::Off && _airCells) {
        V4 plane{};
        if (_pressureMode==PressureMode::Slice && !_fields.empty()) {
            const auto &field=_fields.front();
            const float scale=field.sliceRadius>0 ? field.sliceRadius : field.radius;
            plane=simd_make_float4(field.normal,-simd_dot(field.normal,field.base)-_sliceFraction*scale);
        }
        const auto display=viewer::air::display(_airGrid,_ambient,_airRange,u.world,plane,_ambientK);
        [encoder setRenderPipelineState:_air];
        [encoder setDepthStencilState:_readOnlyDepth];
        [encoder setCullMode:MTLCullModeNone];
        [encoder setVertexBytes:&display length:sizeof display atIndex:0];
        [encoder setVertexBytes:&u length:sizeof u atIndex:1];
        [encoder setFragmentBytes:&display length:sizeof display atIndex:0];
        [encoder setFragmentBuffer:_airCells offset:0 atIndex:1];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:verticesPerQuad
                 instanceCount:display.shape.w];
    }
    [encoder endEncoding];
    auto drawable=self.currentDrawable;
    if (auto presented=_framePresented) {
        [drawable addPresentedHandler:^(id<MTLDrawable> frame) {
            const double seconds=frame.presentedTime;
            if (seconds>0) dispatch_async(dispatch_get_main_queue(),^{ presented(seconds); });
        }];
    }
    [cmd presentDrawable:drawable];
    [cmd commit];
    const auto current=_camera.listenerPositionMM();
    if (!simd_equal(_lastListener,current)) {
        _lastListener=current;
        [NSNotificationCenter.defaultCenter postNotificationName:ForgeListenerMoved object:self];
    }
}
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)resignFirstResponder {
    if (![super resignFirstResponder]) return NO;
    if (_crank.held) [self cancelGrab];
    return YES;
}
- (Hit)partAt:(NSPoint)p {
    Hit hit;
    for (NSUInteger i=0;i<_parts.size();++i) {
        const auto &part=_parts[i];
        if (part.hidden) continue;
        const auto matrix=_poses.model(part.body);
        auto project=[&](V3 v){ return _camera.project(transform(matrix,v)); };
        auto check=[&](V3 a,V3 b,V3 c){
            const float z=depthAt(V3{float(p.x),float(p.y),0},project(a),project(b),project(c));
            if (z<hit.depth) hit={NSInteger(i),z};
        };
        if (part.spring!=NSNotFound) {
            _springs[part.spring].triangles(check);
            continue;
        }
        const auto vertices=static_cast<const V3 *>(part.faces.contents);
        auto count=part.faces.length/sizeof(V3);
        for (NSUInteger t=0;t<count;t+=triangleSize)
            check(vertices[t],vertices[t+1],vertices[t+2]);
    }
    return hit;
}
- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    [self cancelGrab];
    auto center=NSNotificationCenter.defaultCenter;
    if (self.window) {
        [center removeObserver:self name:NSWindowDidResignKeyNotification object:self.window];
        [center removeObserver:self name:NSWindowWillCloseNotification object:self.window];
    }
    if (newWindow) {
        [center addObserver:self selector:@selector(endOnFocusLoss:) name:NSWindowDidResignKeyNotification object:newWindow];
        [center addObserver:self selector:@selector(endOnFocusLoss:) name:NSWindowWillCloseNotification object:newWindow];
    }
    [super viewWillMoveToWindow:newWindow];
}
- (void)endOnFocusLoss:(NSNotification *)note { [self cancelGrab]; }
- (void)cancelGrab {
    if (_grabIndex==NSNotFound) return;
    const bool crank=_crank.held, turned=_dragged;
    _crank.held=false;
    _grabIndex=NSNotFound;
    _dragged=YES;
    [NSCursor.arrowCursor set];
    if (crank) {
        if (turned && _crankDrag) _crankDrag(nil,0);
    } else if (_grabEnded) _grabEnded();
}
- (void)mouseDown:(NSEvent *)e {
    [self cancelGrab];
    [self.window makeFirstResponder:self];
    _previous=_dragStart=cursor(self,e);
    _dragStarted=e.timestamp;
    _dragged=NO;
    if (_poses.bodies.empty() || e.buttonNumber || (e.modifierFlags & NSEventModifierFlagShift)) return;
    if (_recording ? (!_crankBodies.count || !_crankDrag) : !_grabBegan) return;
    const auto hit=[self partAt:_dragStart];
    if (hit.index==NSNotFound) return;
    const auto& part=_parts[hit.index];
    const auto picked=unproject(_camera,self.bounds.size,_dragStart,hit.depth);
    if (_recording) {
        if (part.body==NSNotFound || ![_crankBodies containsIndex:part.body] || !_crank.begin(_camera,picked)) return;
    } else if (!part.draggable) return;
    _grabDepth=hit.depth;
    _grabIndex=hit.index;
    [NSCursor.closedHandCursor set];
    if (!_crank.held) _grabBegan(part.body,picked);
}
- (void)mouseDragged:(NSEvent *)e {
    const auto p=cursor(self,e);
    if (_grabIndex!=NSNotFound) {
        if (!(e.modifierFlags & NSEventModifierFlagShift)) {
            const auto target=unproject(_camera,self.bounds.size,p,_grabDepth);
            const bool moved=std::hypot(p.x-_dragStart.x,p.y-_dragStart.y)>=dragThreshold;
            if (_crank.held) {
                if (!_dragged && !moved) return;
                if (!_dragged && _crankDrag) {
                    _dragged=YES;
                    _crankDrag(@0,_dragStarted);
                }
                if (_crank.held && _crankDrag && _crank.move(_camera,target)) _crankDrag(@(_crank.degrees),e.timestamp);
            } else {
                if (_grabMoved) _grabMoved(target);
                _dragged|=moved;
            }
            _previous=p;
            return;
        }
        [self cancelGrab];
    }
    if (!_dragged && std::hypot(p.x-_dragStart.x,p.y-_dragStart.y)<dragThreshold) return;
    _manualCamera=YES;
    const auto dx=p.x-_previous.x, dy=p.y-_previous.y;
    if (e.buttonNumber || (e.modifierFlags & NSEventModifierFlagShift)) _camera.pan(dx,dy);
    else { _camera.orbit(dx,dy); if (self.orbited) self.orbited(); }
    _previous=p;
    _dragged=YES;
    self.needsDisplay=YES;
}
- (void)mouseUp:(NSEvent *)e {
    const BOOL clicked=!_dragged && !e.buttonNumber;
    [self cancelGrab];
    if (!clicked) return;
    const auto p=cursor(self,e);
    const auto hit=[self partAt:p];
    if (_sectionColours && self.probeSlice) {
        if (const auto cell=_section.pick(_camera,{float(p.x),float(p.y)},hit.depth)) {
            self.probeSlice(*cell);
            return;
        }
    }
    self.selection=hit.index;
    if (self.picked) self.picked(hit.index);
    if (e.clickCount==2) [self fitSelection:YES];
}
- (void)otherMouseDown:(NSEvent *)e { [self mouseDown:e]; }
- (void)otherMouseDragged:(NSEvent *)e { [self mouseDragged:e]; }
- (void)rightMouseDown:(NSEvent *)e { [self mouseDown:e]; }
- (void)rightMouseDragged:(NSEvent *)e { [self mouseDragged:e]; }
- (void)scrollWheel:(NSEvent *)e {
    if (_grabIndex!=NSNotFound) return;
    _manualCamera=YES;
    auto p=cursor(self,e);
    if (e.hasPreciseScrollingDeltas && !(e.modifierFlags & NSEventModifierFlagControl))
        _camera.pan(e.scrollingDeltaX,e.scrollingDeltaY);
    else _camera.zoom(std::exp(e.scrollingDeltaY*zoomRate),p.x,p.y);
    self.needsDisplay=YES;
}
- (void)magnifyWithEvent:(NSEvent *)e {
    if (_grabIndex!=NSNotFound) return;
    _manualCamera=YES;
    auto p=cursor(self,e);
    _camera.zoom(1+e.magnification,p.x,p.y);
    self.needsDisplay=YES;
}
@end
