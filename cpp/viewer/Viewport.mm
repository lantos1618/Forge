#import "Viewport.h"
#import "Schema.h"
#include <cmath>
#include <limits>
#include <vector>

namespace {
using V3 = simd_float3;
using V4 = simd_float4;
constexpr float infinity = std::numeric_limits<float>::infinity();
constexpr float mmPerMetre = 1000;
constexpr float gridPoints = 40, dragThreshold = 3, zoomRate = 0.14;
constexpr float edgeWidth = 1.05f, highlightWidth = 1.6f;
constexpr int samples = 4, verticesPerLine = 6, triangleSize = 3;
constexpr float packScale = 255;
constexpr float selectionTint = 0.75;
constexpr V4 linePaint = {0.19,0.245,0.318,edgeWidth}, activePaint = {0.025,0.32,0.8,highlightWidth};
NSString *const shaderName = @"Viewport", *const shaderType = @"metal", *const errorDomain = @"Forge";
NSString *const missingDevice = @"This computer has no Metal device available.";
NSString *const background = @"background", *const paper = @"paper", *const colorize = @"colorize";
NSString *const surface = @"surface", *const outlineFn = @"outline", *const shadowFn = @"shadow";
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
    bool hidden = false, moving = false;
    V3 offset(V3 slide) const { return moving ? slide : V3{}; }
};
struct Uniforms { simd_float4x4 clip, world; V4 viewport; };

// Keep every mesh in its design pose. Apply T before projection and T^-1
// after unprojection. The shadow shader expects ground Z in mesh coordinates.
Uniforms translated(Uniforms u, V3 slide) {
    u.clip.columns[3] = simd_mul(u.clip,simd_make_float4(slide,1));
    u.world.columns[3] -= simd_make_float4(slide,0);
    u.viewport.w -= slide.z;
    return u;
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
    V3 _slideOffset;
    id<MTLCommandQueue> _queue;
    id<MTLRenderPipelineState> _ground, _solid, _line, _shadow;
    id<MTLDepthStencilState> _depth;
    Axes *_axes;
    NSPoint _dragStart, _previous;
    BOOL _dragged;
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
    if (!(_ground=pipeline(background,paper)) || !(_solid=pipeline(surface,colorize)) ||
        !(_line=pipeline(outlineFn,colorize)) || !(_shadow=pipeline(shadowFn,colorize))) return nil;
    auto descriptor=[MTLDepthStencilDescriptor new];
    descriptor.depthCompareFunction=MTLCompareFunctionLessEqual;
    descriptor.depthWriteEnabled=YES;
    _depth=[device newDepthStencilStateWithDescriptor:descriptor];
    _selection=NSNotFound;
    _showGrid=_showEdges=YES;
    _axes=[[Axes alloc] initWithFrame:self.bounds];
    _axes.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    [self addSubview:_axes];
    self.delegate=self;
    return self;
}
- (void)load:(NSDictionary *)scene fit:(BOOL)fit {
    NSDictionary *motion=scene[field::motion];
    NSArray *delta=motion[field::offset];
    _slideOffset=delta.count==3 ? V3{[delta[0] floatValue],[delta[1] floatValue],[delta[2] floatValue]} : V3{};
    NSArray *solids=scene[field::parts];
    if (fit) _parts.clear();
    _parts.resize(solids.count);
    for (NSUInteger i=0;i<solids.count;++i) {
        NSDictionary *item=solids[i];
        Part& part=_parts[i];
        part.bounds={};
        part.moving=[motion[field::names] containsObject:[item[field::path] firstObject]];
        part.faces=upload(self.device,item[field::triangles],&part.bounds);
        part.edges=upload(self.device,item[field::edges],nullptr);
        part.paint=paintFromHex(item[field::color]);
    }
    if (fit || _selection>=(NSInteger)_parts.size()) _selection=NSNotFound;
    if (fit) [self fitSelection:NO];
    self.needsDisplay=YES;
}
- (void)applySlideOffset:(V3)offset {
    if (!std::isfinite(offset.x) || !std::isfinite(offset.y) || !std::isfinite(offset.z)) return;
    _slideOffset=offset;
    self.needsDisplay=YES;
}
- (void)fitSelection:(BOOL)selected {
    _camera.resize(self.bounds.size.width,self.bounds.size.height);
    Bounds bounds;
    for (NSInteger i=0;i<(NSInteger)_parts.size();++i) {
        if (_parts[i].hidden || (selected && _selection!=NSNotFound && _selection!=i)) continue;
        const auto offset=_parts[i].offset(_slideOffset);
        bounds.include(_parts[i].bounds.low+offset);
        bounds.include(_parts[i].bounds.high+offset);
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
    _parts[i].hidden=!_parts[i].hidden;
    if (_parts[i].hidden && _selection==i) _selection=NSNotFound;
    self.needsDisplay=YES;
}
- (BOOL)hiddenPart:(NSInteger)i { return i>=0 && i<(NSInteger)_parts.size() && _parts[i].hidden; }
- (void)showAll { for (auto &p : _parts) p.hidden=false; self.needsDisplay=YES; }
- (V3)dimensions:(NSInteger)i {
    const auto &b=_parts.at(i).bounds;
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
    for (const auto &p:_parts) if (!p.hidden)
        ground=std::min(ground,p.bounds.low.z+p.offset(_slideOffset).z);
    const auto clip=_camera.matrix();
    float spacing=_showGrid ? niceLength(_camera.unitsPerPoint()*gridPoints) : 0;
    Uniforms u{clip,simd_inverse(clip),{float(size.width),float(size.height),spacing,std::isfinite(ground)?ground:0}};
    [encoder setRenderPipelineState:_ground];
    [encoder setFragmentBytes:&u length:sizeof u atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:triangleSize];
    const auto moving=translated(u,_slideOffset);
    const Uniforms *bound=nullptr;
    auto draw=[&](id<MTLRenderPipelineState> pipeline, bool edge) {
        [encoder setRenderPipelineState:pipeline];
        for (NSUInteger i=0;i<_parts.size();++i) {
            const auto &p=_parts[i];
            if (p.hidden) continue;
            const BOOL selected=_selection==(NSInteger)i;
            V4 color=edge ? (selected ? activePaint : linePaint) : p.paint;
            if (selected && !edge) color.w=selectionTint;
            auto buffer=edge ? p.edges : p.faces;
            if (!buffer) continue;
            auto count=buffer.length/sizeof(V3);
            const auto *pose=p.moving ? &moving : &u;
            if (bound!=pose) {
                [encoder setVertexBytes:pose length:sizeof *pose atIndex:1];
                bound=pose;
            }
            [encoder setVertexBytes:&color length:sizeof color atIndex:2];
            [encoder setVertexBuffer:buffer offset:0 atIndex:0];
            [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:edge?count/2*verticesPerLine:count];
        }
    };
    if (clip.columns[2].z<0) draw(_shadow,false);
    [encoder setDepthStencilState:_depth];
    draw(_solid,false);
    if (_showEdges) draw(_line,true);
    [encoder endEncoding];
    [cmd presentDrawable:self.currentDrawable];
    [cmd commit];
}
- (BOOL)acceptsFirstResponder { return YES; }
- (void)mouseDown:(NSEvent *)e {
    [self.window makeFirstResponder:self];
    _previous=_dragStart=cursor(self,e);
    _dragged=NO;
}
- (void)mouseDragged:(NSEvent *)e {
    const auto p=cursor(self,e);
    if (!_dragged && std::hypot(p.x-_dragStart.x,p.y-_dragStart.y)<dragThreshold) return;
    const auto dx=p.x-_previous.x, dy=p.y-_previous.y;
    if (e.buttonNumber || (e.modifierFlags & NSEventModifierFlagShift)) _camera.pan(dx,dy);
    else { _camera.orbit(dx,dy); if (self.orbited) self.orbited(); }
    _previous=p;
    _dragged=YES;
    self.needsDisplay=YES;
}
- (void)mouseUp:(NSEvent *)e {
    if (_dragged || e.buttonNumber) return;
    auto p=cursor(self,e);
    float nearest=infinity;
    NSInteger hit=NSNotFound;
    for (NSUInteger i=0;i<_parts.size();++i) {
        const auto &part=_parts[i];
        if (part.hidden) continue;
        const auto offset=part.offset(_slideOffset);
        const auto vertices=static_cast<const V3 *>(part.faces.contents);
        auto count=part.faces.length/sizeof(V3);
        for (NSUInteger t=0;t<count;t+=triangleSize) {
            float z=depthAt(V3{float(p.x),float(p.y),0},_camera.project(vertices[t]+offset),
                             _camera.project(vertices[t+1]+offset),_camera.project(vertices[t+2]+offset));
            if (z<nearest) { nearest=z; hit=i; }
        }
    }
    self.selection=hit;
    if (self.picked) self.picked(hit);
    if (e.clickCount==2) [self fitSelection:YES];
}
- (void)otherMouseDown:(NSEvent *)e { [self mouseDown:e]; }
- (void)otherMouseDragged:(NSEvent *)e { [self mouseDragged:e]; }
- (void)rightMouseDown:(NSEvent *)e { [self mouseDown:e]; }
- (void)rightMouseDragged:(NSEvent *)e { [self mouseDragged:e]; }
- (void)scrollWheel:(NSEvent *)e {
    auto p=cursor(self,e);
    if (e.hasPreciseScrollingDeltas && !(e.modifierFlags & NSEventModifierFlagControl))
        _camera.pan(e.scrollingDeltaX,e.scrollingDeltaY);
    else _camera.zoom(std::exp(e.scrollingDeltaY*zoomRate),p.x,p.y);
    self.needsDisplay=YES;
}
- (void)magnifyWithEvent:(NSEvent *)e {
    auto p=cursor(self,e);
    _camera.zoom(1+e.magnification,p.x,p.y);
    self.needsDisplay=YES;
}
@end
