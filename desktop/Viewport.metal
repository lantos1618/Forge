#include <metal_stdlib>
using namespace metal;

struct Camera {
    float4x4 clip;
    float4x4 world;
    float4 viewport; // logical width, height, grid spacing, ground Z
    float4x4 model;
};
struct Coil {
    float4 startRadius, endWire, axisSpan, radial, paint;
    uint4 detail; // lengthwise rings, wire sides, turns, stress intervals
    uint2 display; // shadow pass, stress enabled
};
struct PressureField {
    float3 base, axis, normal, color;
    float radius, length, innerRadius, sliceRadius;
    uint square;
};
struct PressureDisplay { uint sectors; float fraction; };
struct PressureVertex {
    float4 position [[position]];
    float3 color;
    float2 radial, radialRay;
    float toCap, inner;
    uint square [[flat]];
};
// Shared layout with AirDisplay.hpp and the solver's five-float cell output.
struct AirSample { float pressure; packed_float3 velocity; float density; };
struct AirDisplay {
    float4x4 world;
    float3 corner,du,dv,layer;
    uint4 shape;
    float4 scale; // ambient Pa or K, pitch mm, asinh knee in same units, asinh limit
    float3 right,up,normal;
    float3 colours[3];
    float gasConstant; // positive only for the temperature view
};
struct AirVertex {
    float4 position [[position]];
    float3 cell;
    uint layer [[flat]];
};
// Shared with ScalarSlice.hpp. Coordinates are in world millimetres,
// independent of the model transform of any surrounding solids.
struct ScalarDisplay {
    float3 origin,du,dv,probe;
    uint2 cells;
};
struct ScalarVertex {
    float4 position [[position]];
    float2 uv,offset;
    uint2 cells [[flat]];
};
struct SurfacePaint { float4 tint; uint indexed; };
struct SurfaceVertex { float4 position [[position]]; float3 color; float ratio; };
struct StudyGlyph { float4 clip, delta; float3 tint; };
struct StudyVertex {
    float4 position [[position]];
    float2 local;
    float span, depth;
    float3 tint;
};
struct Vertex { float4 position [[position]]; float3 color; };
struct Plane { float4 position [[position]]; float2 ndc; };
constant float3 sky = {0.963, 0.973, 0.984};
constant float3 floorTint = {0.849, 0.878, 0.911};
constant float3 ink = {0.32, 0.42, 0.53};
constant float3 light = {-0.34, -0.5, 0.8};
constant float minElevation = 0.025;
constant float majorInterval = 5.0;
constant float edgeBias = 0.000012;
constant float shadowReach = 0.45;
constant float3 shadowTint = {0.78,0.81,0.85};
constant float3 selectionBlue = {0.19,0.62,0.98};
constant float3 stressRamp[] = {
    float3(32,91,232)/255.f, float3(0,201,216)/255.f,
    float3(255,220,64)/255.f, float3(239,56,53)/255.f
};
constant uint stressBands = 3;
constant float stressAmbient = 0.84, stressDiffuse = 0.16;
constant float wireAmbient = 0.49;
constant float wireDiffuse = 0.57;
constant float wireShine = 0.65;
constant float wireGloss = 26;
constant float turnRadians = 6.28318530718;
constant float rayTolerance = 1e-6f;
constant float opticalDepthPerRadius = 0.8f;
constant float sliceMarker = -1.f;
constant float airSpeedKnee = 25.f, airMinSpeed = 0.1f; // m/s
constant float airPressureOpacityMM = 0.24f, airFlowOpacityMM = 0.035f;
constant float sliceAmbientAlpha = 0.24f, sliceFullAlpha = 0.98f;
constant float arrowFullSpeed = 5.f; // m/s
constant float arrowMinSpan = 0.19f, arrowMaxSpan = 0.43f;
constant float arrowRadius = 0.045f, arrowHeadWidth = 0.18f;
constant float arrowHeadShare = 0.75f, arrowMinPixels = 3.f;
constant float arrowVolumeAlpha = 0.32f, arrowSliceAlpha = 0.97f;
constant uint arrowLayerStride = 3;
constant float3 arrowTint = {0.015f,0.075f,0.12f};
// Study vectors use logical points. A circle distinguishes end-on movement.
constant float studyMinSpan=15.f, studyMaxSpan=32.f, endOn=0.20f;
constant float studyHead=8.f, studyWidth=4.2f, studyShaft=1.25f;
constant float markRadius=5.f, markStroke=0.85f, dotRadius=1.55f, crossRadius=3.f;
constant float casing=0.95f, padding=2.f, antialias=0.4f;
constant float3 probeInk={0.035f,0.065f,0.125f};
constant float probeRadius=6.f, probeStroke=1.f, probeDot=1.25f;
constant uint panelVertices = 6;
constant float2 portCorners[] = {{-1,-1},{1,-1},{1,1},{-1,1}};
constant uint ringTriangle[] = {0,0,1,0,1,1};
constant uint sideTriangle[] = {0,1,1,0,1,0};
constant uint capTriangle[] = {0,1,0,0,0,1};
constant float2 corners[] = {{0,-1},{1,-1},{0,1},{0,1},{1,-1},{1,1}};

vertex Plane background(uint id [[vertex_id]]) {
    float2 xy = float2(id == 1 ? 3 : -1, id == 2 ? 3 : -1);
    return {float4(xy, 1, 1), xy};
}

float gridLines(float2 uv) {
    float2 gradient = max(fwidth(uv), 1e-6);
    float2 dist = abs(fract(uv + 0.5) - 0.5) / gradient;
    return saturate(1.0 - min(dist.x, dist.y));
}

fragment float4 paper(Plane in [[stage_in]], constant Camera &cam [[buffer(0)]]) {
    float3 base = mix(floorTint, sky, saturate(0.5 + in.ndc.y * 0.42));
    float3 ray = normalize(cam.world[2].xyz);
    if (cam.viewport.z > 0 && abs(ray.z) > minElevation) {
        float3 at = (cam.world * float4(in.ndc, 0.5, 1)).xyz;
        float2 uv = (at.xy + ray.xy * ((cam.viewport.w - at.z) / ray.z)) / cam.viewport.z;
        float grid = 0.11 * gridLines(uv) + 0.13 * gridLines(uv / majorInterval);
        base = mix(base, ink, grid * smoothstep(minElevation, 0.28, abs(ray.z)));
    }
    return float4(base, 1);
}

float3 stressColor(float stressRatio, float diffuse) {
    const float location=saturate(stressRatio)*float(stressBands);
    const uint band=min(uint(location),stressBands-1);
    const float3 stress=mix(stressRamp[band],stressRamp[band+1],location-float(band));
    return stress*(stressAmbient+stressDiffuse*diffuse);
}

vertex SurfaceVertex surface(uint id [[vertex_id]], const device float3 *points [[buffer(0)]],
                             constant Camera &cam [[buffer(1)]], constant SurfacePaint &material [[buffer(2)]],
                             const device float *ratios [[buffer(3)]]) {
    uint i = id - id % 3;
    float3 localNormal = cross(points[i+1] - points[i], points[i+2] - points[i]);
    float3 n = normalize((cam.model * float4(localNormal, 0)).xyz);
    const float4 position=cam.clip * (cam.model * float4(points[id], 1));
    // Keep the stress reading independent of selection. The feature edges
    // still use selection highlighting.
    const float stressRatio=ratios[material.indexed ? id : 0];
    if (stressRatio>=0) return {position,float3(saturate(dot(n,light))),stressRatio};
    const float4 paint=material.tint;
    float3 eye = -normalize(cam.world[2].xyz);
    float3 halfVector = normalize(light + eye);
    float diffuse = 0.64 + 0.45 * saturate(dot(n, light)) + 0.07 * n.z;
    float3 specular = 0.18 * pow(saturate(dot(n,halfVector)), 30.0);
    float rim = 0.06 * pow(1.0 - saturate(dot(n, eye)), 3.0);
    float3 tint = mix(paint.rgb, selectionBlue, paint.a);
    return {position, tint * diffuse + specular + rim,stressRatio};
}

// Interpolate the scalar before applying the ramp. A triangle spanning
// zero to yield must pass through the same intermediate colors as the key.
fragment float4 surfaceColor(SurfaceVertex v [[stage_in]]) {
    return float4(v.ratio>=0 ? stressColor(v.ratio,v.color.x) : v.color,1);
}

Vertex onGround(float3 p, constant Camera &cam) {
    float height = p.z - cam.viewport.w;
    p.xy -= light.xy * height * shadowReach;
    p.z = cam.viewport.w;
    return {cam.clip * float4(p, 1), shadowTint};
}

vertex Vertex shadow(uint id [[vertex_id]], const device float3 *points [[buffer(0)]],
                     constant Camera &cam [[buffer(1)]]) {
    return onGround((cam.model * float4(points[id],1)).xyz,cam);
}

// Uniform open helix between the live seats, swept with the design wire
// diameter. The axial compression is in radial.w in mm.
vertex Vertex coil(uint id [[vertex_id]], constant Coil &wire [[buffer(0)]],
                   constant Camera &cam [[buffer(1)]], const device float2 *fibres [[buffer(2)]]) {
    const uint rings=wire.detail.x, sides=wire.detail.y;
    const float turns=float(wire.detail.z);
    const float radius=wire.startRadius.w, gauge=wire.endWire.w;
    const uint quad=id/6;
    const bool cap=quad>=rings*sides;
    const bool last=cap && id%6>=3;
    const uint ring=cap ? (last?rings:0) : (quad/sides + ringTriangle[id%6]);
    const uint side=(quad%sides + (cap ? capTriangle[id%6] : sideTriangle[id%6]))%sides;
    const float t=float(ring)*turns/float(rings);
    const float angle=turnRadians*t;
    const float phi=turnRadians*float(side)/float(sides);
    const float3 axis=wire.axisSpan.xyz;
    const float span=wire.axisSpan.w;
    const float pitch=(span-2*gauge)/turns;
    const float advance=gauge+t*pitch;
    const float3 reference=wire.radial.xyz;
    const float3 radial=cos(angle)*reference + sin(angle)*cross(axis,reference);
    const float3 tangent=normalize(axis*pitch+cross(axis,radial)*turnRadians*radius);
    const float3 normal=radial*cos(phi)+cross(tangent,radial)*sin(phi);
    const float3 center=wire.startRadius.xyz+axis*advance+radius*radial;
    const float3 p=cap && id%3==0 ? center : center + normal*gauge;
    if (wire.display.x) return onGround(p,cam);
    const float3 n=cap ? (last?tangent:-tangent) : normal;
    const float diffuse=saturate(dot(n,light));
    if (wire.display.y) {
        const uint intervals=wire.detail.w;
        const float sampleIndex=float(ring)/float(rings)*float(intervals);
        const uint lo=min(uint(sampleIndex),intervals), hi=min(lo+1,intervals);
        const auto pair=mix(fibres[lo],fibres[hi],fract(sampleIndex));
        // Interpolate between the two solved fibres around the tube.
        const float radialCosine=cap && id%3==0 ? 0.f : cos(phi);
        const float ratio=mix(pair.x,pair.y,(radialCosine+1)*0.5f)*wire.radial.w;
        return {cam.clip*float4(p,1),stressColor(ratio,diffuse)};
    }
    const float3 eye=-normalize(cam.world[2].xyz);
    const float shine=wireShine*pow(saturate(dot(n,normalize(light+eye))),wireGloss);
    const float3 tint=mix(wire.paint.rgb,selectionBlue,wire.paint.a)*(wireAmbient+wireDiffuse*diffuse)+shine;
    return {cam.clip*float4(p,1),tint};
}

// A pressure field is an extrusion in the frame (normal, across, axis).
// Distances within its cross-section are in units of the outer radius.
vertex PressureVertex chamber(uint id [[vertex_id]], constant PressureField &gas [[buffer(0)]],
                              constant Camera &cam [[buffer(1)]], constant PressureDisplay &view [[buffer(2)]]) {
    const float3 across=cross(gas.axis,gas.normal);
    const float inner=gas.innerRadius/gas.radius;
    if (!view.sectors) {
        const float2 corner=corners[id];
        const float halfChord=gas.square ? 1.f : sqrt(saturate(1-view.fraction*view.fraction));
        const float2 radial=float2(view.fraction,corner.y*halfChord);
        const float3 chord=gas.normal*radial.x+across*radial.y;
        const float3 p=gas.base+gas.radius*chord+gas.axis*(gas.length*corner.x);
        return {cam.clip*float4(p,1), gas.color, radial, float2(0), sliceMarker, inner, gas.square};
    }
    // Emit inner wall (when present), outer wall, bottom and top.
    // Reverse winding on the inside and on the upper annular cap.
    const uint panel=id/panelVertices, corner=id%panelVertices;
    const uint band=panel/view.sectors, walls=inner>0 ? 2 : 1;
    const bool inside=inner>0 && band==0, cap=band>=walls, top=band>walls;
    const uint side=(panel+sideTriangle[corner])%view.sectors;
    const float theta=turnRadians*float(side)/float(view.sectors);
    const float2 direction=gas.square ? portCorners[side] : float2(cos(theta),sin(theta));
    const float u=float(ringTriangle[corner]);
    const float t=cap ? float(top) : (inside ? 1-u : u);
    const float scale=cap ? mix(inner,1.f,top ? 1-u : u) : (inside ? inner : 1.f);
    const float2 radial=scale*direction;
    const float3 p=gas.base+gas.radius*(gas.normal*radial.x+across*radial.y)+gas.axis*(gas.length*t);
    const float3 ray=normalize(cam.world[2].xyz);
    const float axial=dot(ray,gas.axis);
    const float remaining=axial>0 ? 1-t : t;
    const float toCap=abs(axial)>rayTolerance ? remaining*gas.length/(gas.radius*abs(axial)) : MAXFLOAT;
    const float2 radialRay=float2(dot(ray,gas.normal),dot(ray,across));
    return {cam.clip*float4(p,1), gas.color, radial, radialRay, toCap, inner, gas.square};
}

float toPortWall(float p,float d) {
    return abs(d)>rayTolerance ? (sign(d)-p)/d : MAXFLOAT;
}

fragment float4 pressure(PressureVertex v [[stage_in]]) {
    const float radius2=dot(v.radial,v.radial);
    if (v.toCap<0) {
        if (radius2<v.inner*v.inner) discard_fragment();
        return float4(v.color,1);
    }
    // Opacity integrates only this continuous interval of gas. If the
    // ray hits the bore, the far segment has its own depth-tested entry.
    float path=v.toCap;
    const float2 ray=v.radialRay;
    const float a=dot(ray,ray);
    if (v.square) {
        path=min(path,min(toPortWall(v.radial.x,ray.x),toPortWall(v.radial.y,ray.y)));
    } else if (a>rayTolerance*rayTolerance) {
        const float b=dot(v.radial,ray);
        const float innerDisc=b*b+a*(v.inner*v.inner-radius2);
        if (v.inner>0 && b<0 && innerDisc>0)
            path=min(path,(-b-sqrt(innerDisc))/a);
        else
            path=min(path,(sqrt(b*b+a*saturate(1-radius2))-b)/a);
    }
    return float4(v.color,1-exp(-max(path,0.f)*opticalDepthPerRadius));
}

// Each layer sits at actual cell centres. A slice is a single oblique
// plane, aligned with the chamber cutaway in world space.
vertex AirVertex airLayer(uint vertexID [[vertex_id]], uint layer [[instance_id]],
                          constant AirDisplay &air [[buffer(0)]], constant Camera &cam [[buffer(1)]]) {
    const float2 corner=corners[vertexID];
    const float3 cell=air.corner+air.du*corner.x+air.dv*(0.5f+0.5f*corner.y)+air.layer*float(layer);
    return {cam.clip*(air.world*float4(cell,1)),cell,layer};
}

float2 projectAir(constant AirDisplay &air,float3 t) {
    const float3 tangent=t-air.normal*dot(air.normal,t);
    return float2(dot(tangent,air.right),dot(tangent,air.up));
}

// Draw a screen-facing arrow anchored to this cell. In a section only
// in-plane velocity contributes. A vanishing projection has no arrow.
float airArrow(constant AirDisplay &air,float3 cell,float3 velocity,float pixel) {
    const float2 projected=projectAir(air,velocity);
    const float speed=length(projected);
    if (speed<airMinSpeed || pixel>1.f/arrowMinPixels) return 0;
    const float2 direction=projected/speed;
    const float3 local=(air.world*float4(fract(cell)-0.5f,0)).xyz/air.scale.y;
    const float2 p=projectAir(air,local);
    const float x=dot(p,direction), y=abs(dot(p,float2(-direction.y,direction.x)));
    const float span=mix(arrowMinSpan,arrowMaxSpan,sqrt(speed/(speed+airSpeedKnee)));
    const float along=abs(x)-span;
    const float shaft=max(along,y-arrowRadius);
    const float head=span*arrowHeadShare;
    const float triangle=max(span-head-x,y-(span-x)*arrowHeadWidth/head);
    const float coverage=1-smoothstep(-pixel/2,pixel/2,min(shaft,triangle));
    return coverage*smoothstep(airMinSpeed,arrowFullSpeed,speed);
}

fragment float4 airCell(AirVertex v [[stage_in]], constant AirDisplay &air [[buffer(0)]],
                        const device AirSample *field [[buffer(1)]]) {
    const float pixel=max(length(dfdx(v.cell)),length(dfdy(v.cell)));
    if (any(v.cell<0) || any(v.cell>=float3(air.shape.xyz))) discard_fragment();
    const auto i=uint3(v.cell);
    const auto sample=field[i.x+air.shape.x*(i.y+air.shape.y*i.z)];
    if (sample.density<=0) discard_fragment();

    const float value=air.gasConstant>0 ? sample.pressure/(sample.density*air.gasConstant) : sample.pressure;
    const float gauge=value-air.scale.x;
    const float weight=saturate(asinh(abs(gauge)/air.scale.z)/air.scale.w);
    const float3 colour=mix(air.colours[1],air.colours[gauge>0 ? 2 : 0],weight);
    const bool sliced=air.shape.w==1;
    const float3 velocity=sample.velocity;
    const float speed=length(velocity);
    // Equivalent absorption per millimetre keeps volume visibility stable
    // under refinement. The cut plane shows the local cell independently.
    const float absorption=airPressureOpacityMM*weight*weight+airFlowOpacityMM*speed/(speed+airSpeedKnee);
    const float alpha=sliced ? mix(sliceAmbientAlpha,sliceFullAlpha,sqrt(weight))
                             : 1-exp(-air.scale.y*absorption);
    float arrow=0;
    if (sliced || v.layer%arrowLayerStride==(air.shape.w/2)%arrowLayerStride)
        arrow=airArrow(air,v.cell,velocity,pixel)*(sliced ? arrowSliceAlpha : arrowVolumeAlpha);
    const float total=alpha+(1-alpha)*arrow;
    if (total<=rayTolerance) discard_fragment();
    return float4(mix(colour,arrowTint,arrow/total),total);
}

// Expand a feature edge to a screen-space strip so its weight stays
// consistent on high-DPI displays, independent of camera scale.
vertex Vertex outline(uint id [[vertex_id]], const device float3 *points [[buffer(0)]],
                      constant Camera &cam [[buffer(1)]], constant float4 &paint [[buffer(2)]]) {
    uint pair = (id / 6) * 2;
    float4 a = cam.clip * (cam.model * float4(points[pair], 1));
    float4 b = cam.clip * (cam.model * float4(points[pair+1], 1));
    float2 d = (b.xy - a.xy) * cam.viewport.xy;
    float2 side = float2(-d.y,d.x) / max(length(d), 1e-5);
    float2 corner = corners[id % 6];
    float4 p = mix(a,b,corner.x);
    p.xy += side * (corner.y * paint.a) / cam.viewport.xy;
    p.z -= edgeBias;
    return {p, paint.rgb};
}

fragment float4 colorize(Vertex v [[stage_in]]) { return float4(v.color, 1); }

vertex ScalarVertex scalarSection(uint id [[vertex_id]], constant ScalarDisplay &plane [[buffer(0)]],
                                  constant Camera &cam [[buffer(1)]]) {
    const float2 uv=float2(corners[id].x,0.5f*(corners[id].y+1));
    const float3 world=plane.origin+uv.x*plane.du+uv.y*plane.dv;
    const float4 position=cam.clip*float4(world,1);
    const float4 marker=cam.clip*float4(plane.probe,1);
    return {position,uv,(position.xy-marker.xy)*cam.viewport.xy*0.5f,plane.cells};
}

fragment float4 scalarCell(ScalarVertex v [[stage_in]],const device float3 *colours [[buffer(0)]]) {
    // Nearest cell, identical to the probe. No lighting, interpolation
    // across a shock or blending with the far side of the field.
    const uint2 cell=min(uint2(saturate(v.uv)*float2(v.cells)),v.cells-1u);
    const float3 field=colours[cell.x+v.cells.x*cell.y];
    const float radius=length(v.offset);
    const float line=min(abs(radius-probeRadius)-probeStroke,radius-probeDot);
    const float3 reticle=mix(float3(1),probeInk,smoothstep(-antialias,antialias,line));
    return float4(mix(reticle,field,smoothstep(casing-antialias,casing+antialias,line)),1);
}

// The arrow extends in front of the moving surface. Its tip is anchored
// for retreating samples, its tail for approaching ones. The same depth
// buffer as the model occludes the glyph behind unrelated solids.
vertex StudyVertex studyVector(uint id [[vertex_id]], uint index [[instance_id]],
                               const device StudyGlyph *glyphs [[buffer(0)]],
                               constant Camera &cam [[buffer(1)]]) {
    const auto glyph=glyphs[index];
    const float projected=length(glyph.delta.xy);
    const float depth=glyph.delta.z;
    const float2 corner=corners[id];
    float4 position=glyph.clip;
    float span=0;
    float2 local, offset;
    if (projected<endOn) {
        local=float2(2*corner.x-1,corner.y)*(markRadius+markStroke+padding);
        offset=local;
    } else {
        const float2 dir=glyph.delta.xy/projected;
        span=mix(studyMinSpan,studyMaxSpan,glyph.delta.w);
        local=float2(mix(-padding,span+padding,corner.x),corner.y*(studyWidth+padding));
        const float along=local.x-(depth>0 ? span : 0);
        offset=dir*along+float2(-dir.y,dir.x)*local.y;
        position.z+=along*depth/projected;
    }
    position.xy+=2*offset/cam.viewport.xy;
    position.z-=edgeBias;
    return {position,local,span,depth,glyph.tint};
}

fragment float4 studyArrow(StudyVertex v [[stage_in]]) {
    const float x=v.local.x, y=abs(v.local.y);
    float distance;
    if (v.span>0) {
        const float neck=v.span-studyHead;
        const float shaft=max(max(-x,x-neck-studyShaft),y-studyShaft);
        const float head=max(neck-x,y-(v.span-x)*studyWidth/studyHead);
        distance=min(shaft,head);
    } else {
        const float r=length(v.local);
        const float ring=abs(r-markRadius)-markStroke;
        const float mark=v.depth<0 ? r-dotRadius : max(r-crossRadius,abs(abs(x)-y)-markStroke);
        distance=min(ring,mark);
    }
    const float alpha=1-smoothstep(casing-antialias,casing+antialias,distance);
    if (alpha<=0) discard_fragment();
    return float4(mix(v.tint,arrowTint,smoothstep(-antialias,antialias,distance)),alpha);
}
