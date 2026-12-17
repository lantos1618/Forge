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
    float radius, length;
};
struct PressureDisplay { uint sectors; float fraction; };
struct PressureVertex {
    float4 position [[position]];
    float3 color;
    float3 radial, radialRay;
    float toCap;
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

vertex Vertex surface(uint id [[vertex_id]], const device float3 *points [[buffer(0)]],
                      constant Camera &cam [[buffer(1)]], constant float4 &paint [[buffer(2)]],
                      constant float &stressRatio [[buffer(3)]]) {
    uint i = id - id % 3;
    float3 localNormal = cross(points[i+1] - points[i], points[i+2] - points[i]);
    float3 n = normalize((cam.model * float4(localNormal, 0)).xyz);
    const float4 position=cam.clip * (cam.model * float4(points[id], 1));
    // Keep the stress reading independent of selection. The feature edges
    // still use selection highlighting.
    if (stressRatio>=0) return {position,stressColor(stressRatio,saturate(dot(n, light)))};
    float3 eye = -normalize(cam.world[2].xyz);
    float3 halfVector = normalize(light + eye);
    float diffuse = 0.64 + 0.45 * saturate(dot(n, light)) + 0.07 * n.z;
    float3 specular = 0.18 * pow(saturate(dot(n,halfVector)), 30.0);
    float rim = 0.06 * pow(1.0 - saturate(dot(n, eye)), 3.0);
    float3 tint = mix(paint.rgb, selectionBlue, paint.a);
    return {position, tint * diffuse + specular + rim};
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

// Generate a capped chamber directly from the current world-space seal
// positions. A section cuts the same cylinder at a signed radial offset.
vertex PressureVertex chamber(uint id [[vertex_id]], constant PressureField &gas [[buffer(0)]],
                              constant Camera &cam [[buffer(1)]], constant PressureDisplay &view [[buffer(2)]]) {
    const float3 across=cross(gas.axis,gas.normal);
    if (!view.sectors) {
        const float2 corner=corners[id];
        const float halfChord=sqrt(saturate(1-view.fraction*view.fraction));
        const float3 chord=gas.normal*view.fraction+across*(corner.y*halfChord);
        const float3 p=gas.base+gas.radius*chord+gas.axis*(gas.length*corner.x);
        return {cam.clip*float4(p,1), gas.color, float3(0), float3(0), sliceMarker};
    }
    const uint panel=id/6;
    const bool cap=panel>=view.sectors;
    const uint side=(panel+(cap ? capTriangle[id%6] : sideTriangle[id%6]))%view.sectors;
    const float t=cap ? float(id%6>=3) : float(ringTriangle[id%6]);
    const float theta=turnRadians*float(side)/float(view.sectors);
    const float3 radial=cap && id%3==0 ? float3(0) : cos(theta)*gas.normal+sin(theta)*across;
    const float3 p=gas.base+gas.radius*radial+gas.axis*(gas.length*t);
    const float3 ray=normalize(cam.world[2].xyz);
    const float axial=dot(ray,gas.axis);
    const float remaining=axial>0 ? 1-t : t;
    const float toCap=abs(axial)>rayTolerance ? remaining*gas.length/(gas.radius*abs(axial)) : MAXFLOAT;
    return {cam.clip*float4(p,1), gas.color, radial, ray-gas.axis*axial, toCap};
}

fragment float4 pressure(PressureVertex v [[stage_in]]) {
    if (v.toCap<0) return float4(v.color,1);
    // The solver reports one pressure per chamber. Only opacity varies
    // with the distance travelled to the nearer of the wall and end cap.
    const float a=dot(v.radialRay,v.radialRay);
    const float b=dot(v.radial,v.radialRay);
    const float c=saturate(1-dot(v.radial,v.radial));
    const float toWall=a>rayTolerance*rayTolerance ? (sqrt(b*b+a*c)-b)/a : MAXFLOAT;
    const float path=min(toWall,v.toCap);
    return float4(v.color,1-exp(-path*opticalDepthPerRadius));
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
