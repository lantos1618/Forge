#include <metal_stdlib>
using namespace metal;

struct Camera {
    float4x4 clip;
    float4x4 world;
    float4 viewport; // logical width, height, grid spacing, ground Z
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

vertex Vertex surface(uint id [[vertex_id]], const device float3 *points [[buffer(0)]],
                      constant Camera &cam [[buffer(1)]], constant float4 &paint [[buffer(2)]]) {
    uint i = id - id % 3;
    float3 n = normalize(cross(points[i+1] - points[i], points[i+2] - points[i]));
    float3 eye = -normalize(cam.world[2].xyz);
    float3 halfVector = normalize(light + eye);
    float diffuse = 0.64 + 0.45 * saturate(dot(n, light)) + 0.07 * n.z;
    float3 specular = 0.18 * pow(saturate(dot(n,halfVector)), 30.0);
    float rim = 0.06 * pow(1.0 - saturate(dot(n, eye)), 3.0);
    float3 tint = mix(paint.rgb, float3(0.19,0.62,0.98), paint.a);
    return {cam.clip * float4(points[id], 1), tint * diffuse + specular + rim};
}

vertex Vertex shadow(uint id [[vertex_id]], const device float3 *points [[buffer(0)]],
                     constant Camera &cam [[buffer(1)]]) {
    float3 p = points[id];
    float height = p.z - cam.viewport.w;
    p.xy -= light.xy * height * 0.45;
    p.z = cam.viewport.w;
    return {cam.clip * float4(p, 1), float3(0.78,0.81,0.85)};
}

// Expand a feature edge to a screen-space strip so its weight stays
// consistent on high-DPI displays, independent of camera scale.
vertex Vertex outline(uint id [[vertex_id]], const device float3 *points [[buffer(0)]],
                      constant Camera &cam [[buffer(1)]], constant float4 &paint [[buffer(2)]]) {
    uint pair = (id / 6) * 2;
    float4 a = cam.clip * float4(points[pair], 1);
    float4 b = cam.clip * float4(points[pair+1], 1);
    float2 d = (b.xy - a.xy) * cam.viewport.xy;
    float2 side = float2(-d.y,d.x) / max(length(d), 1e-5);
    float2 corner = corners[id % 6];
    float4 p = mix(a,b,corner.x);
    p.xy += side * (corner.y * paint.a) / cam.viewport.xy;
    p.z -= edgeBias;
    return {p, paint.rgb};
}

fragment float4 colorize(Vertex v [[stage_in]]) { return float4(v.color, 1); }
