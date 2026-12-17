#import "Viewport.h"
#import "Schema.h"
#include <cmath>
#include <limits>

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
constexpr unsigned coilTurns = 10, ringsPerTurn = 36, tubeSides = 16;
constexpr unsigned coilRings = coilTurns * ringsPerTurn;
constexpr unsigned tubeVertices = (coilRings + 1) * tubeSides * 6; // strip quads + two cap fans
constexpr float wireFraction = 0.15f, pitchClearance = 2.1f;
constexpr float minSpan = 1e-6f, verticalThreshold = 0.9f;
constexpr NSUInteger pointComponents = 3, recordedSlide = 0;
enum class Pass { Shadow, Surface, Outline };
constexpr V4 linePaint = {0.19,0.245,0.318,edgeWidth}, activePaint = {0.025,0.32,0.8,highlightWidth};
NSString *const shaderName = @"Viewport", *const shaderType = @"metal", *const errorDomain = @"Forge";
NSString *const missingDevice = @"This computer has no Metal device available.";
NSString *const background = @"background", *const paper = @"paper", *const colorize = @"colorize";
NSString *const surface = @"surface", *const outlineFn = @"outline", *const shadowFn = @"shadow";
NSString *const coilFn = @"coil", *const mechanismKey = @"mechanism";
NSString *const bodiesKey = @"bodies", *const fixedKey = @"fixed", *const coilsKey = @"coils";
NSString *const firstBodyKey = @"a", *const secondBodyKey = @"b";
NSString *const startKey = @"start", *const endKey = @"end", *const radiusKey = @"radius";
NSString *const scaleFormat = @"%g mm";
NSArray<NSString *> *const axisLabels = @[@"X", @"Y", @"Z"];

struct Bounds {
    V3 low{infinity, infinity, infinity}, high{-infinity, -infinity, -infinity};
    bool valid() const { return low.x <= high.x; }
    void include(V3 v) { low = simd_min(low,v); high = simd_max(high,v); }
};
struct Part {
    id<MTLBuffer> faces, edges;
    Bounds bounds;
    V4 paint;
    bool hidden = false;
    NSUInteger body = NSNotFound;
    bool draggable = false;
};
struct Uniforms { Matrix clip, world; V4 viewport; Matrix model; };
struct Coil { V4 startRadius, endWire, axisSpan, radial; simd_uint4 detail; };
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
    float ground(const Part &p) const {
        // The lower support of the transformed box is sufficient for shadows.
        const auto matrix=model(p.body);
        const auto row=simd_transpose(matrix).columns[2];
        return row.w+simd_reduce_add(simd_min(p.bounds.low*row.xyz,p.bounds.high*row.xyz));
    }
};
V3 point(NSArray *coordinates) {
    return {[coordinates[0] floatValue],[coordinates[1] floatValue],[coordinates[2] floatValue]};
}

struct Spring {
    NSUInteger a,b;
    V3 start,end;
    float radius;

    void append(std::vector<Coil>& coils, const Poses& poses) const {
        const auto first=poses.model(a);
        const auto from=transform(first,start), to=transform(poses.model(b),end);
        const auto span=simd_distance(from,to);
        if (!(span>minSpan)) return;
        const V3 axis=(to-from)/span;
        // Attach the starting turn to the first body. Swing that frame onto
        // the line joining both anchors even when they rotate independently.
        const auto rest=simd_distance(start,end);
        const V3 design=rest>minSpan ? (end-start)/rest : V3{1,0,0};
        const V3 pole=std::abs(design.z)<verticalThreshold ? V3{0,0,1} : V3{0,1,0};
        const V3 radial=simd_normalize(simd_cross(pole,design));
        auto rotate=[&](V3 v){ return simd_normalize(simd_mul(first,simd_make_float4(v,0)).xyz); };
        const auto phase=simd_act(simd_quaternion(rotate(design),axis),rotate(radial));
        const float wire=std::min(radius*wireFraction,span/(pitchClearance*(coilTurns+1)));
        coils.push_back({simd_make_float4(from,radius-wire),simd_make_float4(to,wire),
                         simd_make_float4(axis,span),simd_make_float4(phase,0),
                         {coilRings,tubeSides,coilTurns,0}});
    }
};

// The depth of a surface pick fixes a camera-facing drag plane for every
// orientation, including a front or side view. Screen Y increases downward.
V3 unproject(const viewer::Camera &camera, NSSize size, NSPoint screen, float depth) {
    const auto inverse=simd_inverse(camera.matrix());
    const V3 clip{float(2*screen.x/size.width-1),float(1-2*screen.y/size.height),depth};
    return transform(inverse,clip);
}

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
@property(nonatomic) viewer::Camera camera;
@end
@implementation Axes
- (NSView *)hitTest:(NSPoint)p { return nil; }
- (void)drawRect:(NSRect)rect {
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
}
@end

@interface Viewport () <MTKViewDelegate>
@end
@implementation Viewport {
    viewer::Camera _camera;
    std::vector<Part> _parts;
    Poses _poses;
    std::vector<Spring> _springs;
    std::vector<Coil> _coils;
    std::vector<bool> _visible;
    id<MTLCommandQueue> _queue;
    id<MTLRenderPipelineState> _ground, _solid, _line, _shadow, _coil;
    id<MTLDepthStencilState> _depth;
    Axes *_axes;
    NSPoint _dragStart, _previous;
    BOOL _dragged, _recording;
    NSInteger _grabIndex;
    float _grabDepth;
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
    auto pipeline=[&](NSString *vertex,NSString *fragment) {
        auto d=[MTLRenderPipelineDescriptor new];
        d.vertexFunction=[lib newFunctionWithName:vertex];
        d.fragmentFunction=[lib newFunctionWithName:fragment];
        d.colorAttachments[0].pixelFormat=self.colorPixelFormat;
        d.depthAttachmentPixelFormat=self.depthStencilPixelFormat;
        d.rasterSampleCount=self.sampleCount;
        return [device newRenderPipelineStateWithDescriptor:d error:error];
    };
    if (!(_ground=pipeline(background,paper)) || !(_solid=pipeline(surface,colorize)) || !(_coil=pipeline(coilFn,colorize)) ||
        !(_line=pipeline(outlineFn,colorize)) || !(_shadow=pipeline(shadowFn,colorize))) return nil;
    auto descriptor=[MTLDepthStencilDescriptor new];
    descriptor.depthCompareFunction=MTLCompareFunctionLessEqual;
    descriptor.depthWriteEnabled=YES;
    _depth=[device newDepthStencilStateWithDescriptor:descriptor];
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
    NSArray *bodies=mechanism[bodiesKey], *fixed=mechanism[fixedKey];
    _recording=!mechanism && motion;
    _poses.bodies.assign(_recording?1:bodies.count,matrix_identity_float4x4);
    _springs.clear();
    for (NSDictionary *spec in mechanism[coilsKey]) {
        NSArray *start=spec[startKey], *end=spec[endKey];
        if (start.count!=pointComponents || end.count!=pointComponents) continue;
        const auto a=[spec[firstBodyKey] unsignedIntegerValue], b=[spec[secondBodyKey] unsignedIntegerValue];
        const float radius=[spec[radiusKey] floatValue];
        if (a<bodies.count && b<bodies.count && radius>0)
            _springs.push_back({a,b,point(start),point(end),radius});
    }
    NSArray *delta=motion[field::offset];
    if (delta.count==pointComponents)
        [self applySlideOffset:V3{[delta[0] floatValue],[delta[1] floatValue],[delta[2] floatValue]}];
    NSArray *solids=scene[field::parts];
    if (fit) _parts.clear();
    _parts.resize(solids.count);
    for (NSUInteger i=0;i<solids.count;++i) {
        NSDictionary *item=solids[i];
        Part& part=_parts[i];
        part.bounds={};
        NSString *root=[item[field::path] firstObject];
        part.body=bodies ? [bodies indexOfObject:root] : NSNotFound;
        part.draggable=part.body<fixed.count && ![fixed[part.body] boolValue];
        if (_recording && [motion[field::names] containsObject:root]) part.body=recordedSlide;
        part.faces=upload(self.device,item[field::triangles],&part.bounds);
        part.edges=upload(self.device,item[field::edges],nullptr);
        part.paint=paintFromHex(item[field::color]);
    }
    [self refreshCoils];
    if (fit || _selection>=(NSInteger)_parts.size()) _selection=NSNotFound;
    if (fit) [self fitSelection:NO];
    self.needsDisplay=YES;
}
- (void)applySlideOffset:(V3)offset {
    if (!_recording || !std::isfinite(offset.x) || !std::isfinite(offset.y) || !std::isfinite(offset.z)) return;
    _poses.bodies[recordedSlide].columns[3]=simd_make_float4(offset,1);
    self.needsDisplay=YES;
}
- (void)applyTransforms:(const std::vector<Matrix>&)transforms {
    if (_recording || transforms.size()!=_poses.bodies.size()) return;
    _poses.bodies=transforms;
    [self updateCoils];
    self.needsDisplay=YES;
}
- (void)refreshCoils {
    _visible.assign(_poses.bodies.size(),false);
    for (const auto &p:_parts) if (!p.hidden && p.body<_visible.size()) _visible[p.body]=true;
    [self updateCoils];
}
- (void)updateCoils {
    _coils.clear();
    for (const auto &s:_springs) if (_visible[s.a] && _visible[s.b]) s.append(_coils,_poses);
}
- (void)fitSelection:(BOOL)selected {
    [self cancelGrab];
    _camera.resize(self.bounds.size.width,self.bounds.size.height);
    Bounds bounds;
    for (NSInteger i=0;i<(NSInteger)_parts.size();++i) {
        if (_parts[i].hidden || (selected && _selection!=NSNotFound && _selection!=i)) continue;
        const auto partBounds=_poses.bounds(_parts[i]);
        if (partBounds.valid()) {
            bounds.include(partBounds.low);
            bounds.include(partBounds.high);
        }
    }
    if (!selected || _selection==NSNotFound) for (const auto &coil:_coils) {
        const auto a=coil.startRadius.xyz, b=coil.endWire.xyz;
        const auto outer=coil.startRadius.w+coil.endWire.w;
        bounds.include(simd_min(a,b)-outer);
        bounds.include(simd_max(a,b)+outer);
    }
    if (bounds.valid()) _camera.fit(bounds.low,bounds.high);
    self.needsDisplay=YES;
}
- (void)orient:(viewer::View)view { _camera.orient(view); [self fitSelection:NO]; }
- (void)setSelection:(NSInteger)i { _selection=i; self.needsDisplay=YES; }
- (void)setShowEdges:(BOOL)on { _showEdges=on; self.needsDisplay=YES; }
- (void)setShowGrid:(BOOL)on { _showGrid=on; self.needsDisplay=YES; }
- (void)toggleHidden:(NSInteger)i {
    if (i<0 || i>=(NSInteger)_parts.size()) return;
    if (i==_grabIndex) [self cancelGrab];
    _parts[i].hidden=!_parts[i].hidden;
    [self refreshCoils];
    if (_parts[i].hidden && _selection==i) _selection=NSNotFound;
    self.needsDisplay=YES;
}
- (BOOL)hiddenPart:(NSInteger)i { return i>=0 && i<(NSInteger)_parts.size() && _parts[i].hidden; }
- (void)showAll { for (auto &p : _parts) p.hidden=false; [self refreshCoils]; self.needsDisplay=YES; }
- (V3)dimensions:(NSInteger)i {
    const auto b=_poses.bounds(_parts.at(i));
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
    _axes.camera=_camera; _axes.needsDisplay=YES;
    float ground=infinity;
    for (const auto &p:_parts) if (!p.hidden && p.bounds.valid()) ground=std::min(ground,_poses.ground(p));
    for (const auto &coil:_coils) {
        const auto low=std::min(coil.startRadius.z,coil.endWire.z);
        ground=std::min(ground,low-coil.startRadius.w-coil.endWire.w);
    }
    const auto clip=_camera.matrix();
    float spacing=_showGrid ? niceLength(_camera.unitsPerPoint()*gridPoints) : 0;
    Uniforms u{clip,simd_inverse(clip),{float(size.width),float(size.height),spacing,std::isfinite(ground)?ground:0},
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
            [encoder setVertexBytes:&color length:sizeof color atIndex:2];
            [encoder setVertexBuffer:buffer offset:0 atIndex:0];
            [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:edge?count/2*verticesPerLine:count];
        }
        if (edge || _coils.empty()) return;
        [encoder setRenderPipelineState:_coil];
        [encoder setVertexBytes:&u length:sizeof u atIndex:1];
        for (auto coil:_coils) {
            coil.detail.w=pass==Pass::Shadow;
            [encoder setVertexBytes:&coil length:sizeof coil atIndex:0];
            [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:tubeVertices];
        }
    };
    if (clip.columns[2].z<0) draw(_shadow,Pass::Shadow);
    [encoder setDepthStencilState:_depth];
    draw(_solid,Pass::Surface);
    if (_showEdges) draw(_line,Pass::Outline);
    [encoder endEncoding];
    [cmd presentDrawable:self.currentDrawable];
    [cmd commit];
}
- (BOOL)acceptsFirstResponder { return YES; }
- (Hit)partAt:(NSPoint)p {
    Hit hit;
    for (NSUInteger i=0;i<_parts.size();++i) {
        const auto &part=_parts[i];
        if (part.hidden) continue;
        const auto matrix=_poses.model(part.body);
        auto project=[&](V3 v){ return _camera.project(transform(matrix,v)); };
        const auto vertices=static_cast<const V3 *>(part.faces.contents);
        auto count=part.faces.length/sizeof(V3);
        for (NSUInteger t=0;t<count;t+=triangleSize) {
            const float z=depthAt(V3{float(p.x),float(p.y),0},project(vertices[t]),
                                  project(vertices[t+1]),project(vertices[t+2]));
            if (z<hit.depth) hit={NSInteger(i),z};
        }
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
    _grabIndex=NSNotFound;
    _dragged=YES;
    [NSCursor.arrowCursor set];
    if (_grabEnded) _grabEnded();
}
- (void)mouseDown:(NSEvent *)e {
    [self cancelGrab];
    [self.window makeFirstResponder:self];
    _previous=_dragStart=cursor(self,e);
    _dragged=NO;
    if (_recording || _poses.bodies.empty() || !_grabBegan || e.buttonNumber || (e.modifierFlags & NSEventModifierFlagShift)) return;
    const auto hit=[self partAt:_dragStart];
    if (hit.index==NSNotFound || !_parts[hit.index].draggable) return;
    _grabDepth=hit.depth;
    _grabIndex=hit.index;
    [NSCursor.closedHandCursor set];
    _grabBegan(_parts[hit.index].body,unproject(_camera,self.bounds.size,_dragStart,_grabDepth));
}
- (void)mouseDragged:(NSEvent *)e {
    const auto p=cursor(self,e);
    if (_grabIndex!=NSNotFound) {
        if (!(e.modifierFlags & NSEventModifierFlagShift)) {
            if (_grabMoved) _grabMoved(unproject(_camera,self.bounds.size,p,_grabDepth));
            _dragged|=std::hypot(p.x-_dragStart.x,p.y-_dragStart.y)>=dragThreshold;
            _previous=p;
            return;
        }
        [self cancelGrab];
    }
    if (!_dragged && std::hypot(p.x-_dragStart.x,p.y-_dragStart.y)<dragThreshold) return;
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
    const auto hit=[self partAt:cursor(self,e)].index;
    self.selection=hit;
    if (self.picked) self.picked(hit);
    if (e.clickCount==2) [self fitSelection:YES];
}
- (void)otherMouseDown:(NSEvent *)e { [self mouseDown:e]; }
- (void)otherMouseDragged:(NSEvent *)e { [self mouseDragged:e]; }
- (void)rightMouseDown:(NSEvent *)e { [self mouseDown:e]; }
- (void)rightMouseDragged:(NSEvent *)e { [self mouseDragged:e]; }
- (void)scrollWheel:(NSEvent *)e {
    if (_grabIndex!=NSNotFound) return;
    auto p=cursor(self,e);
    if (e.hasPreciseScrollingDeltas && !(e.modifierFlags & NSEventModifierFlagControl))
        _camera.pan(e.scrollingDeltaX,e.scrollingDeltaY);
    else _camera.zoom(std::exp(e.scrollingDeltaY*zoomRate),p.x,p.y);
    self.needsDisplay=YES;
}
- (void)magnifyWithEvent:(NSEvent *)e {
    if (_grabIndex!=NSNotFound) return;
    auto p=cursor(self,e);
    _camera.zoom(1+e.magnification,p.x,p.y);
    self.needsDisplay=YES;
}
@end
