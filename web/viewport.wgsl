struct Camera {
    right: vec4f,
    up: vec4f,
    eye: vec4f,
    focus: vec4f,
    grid: vec4f,
}
struct Instance {
    rotation: vec4f,
    offset: vec4f,
    color: vec4f,
}
@group(0) @binding(0) var<uniform> camera: Camera;
@group(0) @binding(1) var<storage, read> parts: array<Instance>;

struct Vertex {
    @builtin(position) clip: vec4f,
    @location(0) world: vec3f,
    @location(1) color: vec4f,
    @location(2) scalar: f32,
}

fn project(p: vec3f) -> vec4f {
    let d = p - camera.focus.xyz;
    return vec4f(dot(d,camera.right.xyz)*camera.right.w, dot(d,camera.up.xyz)*camera.up.w,
                 0.5 - dot(d,camera.eye.xyz)*camera.eye.w, 1.0);
}

@vertex fn model(@location(0) v: vec4f, @builtin(instance_index) i: u32) -> Vertex {
    let instance = parts[i];
    let q = instance.rotation;
    let p = v.xyz + 2.0 * cross(q.xyz, cross(q.xyz, v.xyz) + q.w * v.xyz) + instance.offset.xyz;
    return Vertex(project(p), p, instance.color, v.w);
}

@vertex fn shadow(@location(0) v: vec4f, @builtin(instance_index) i: u32) -> @builtin(position) vec4f {
    let q = parts[i].rotation;
    let p = v.xyz + 2.0 * cross(q.xyz, cross(q.xyz, v.xyz) + q.w * v.xyz) + parts[i].offset.xyz;
    return project(vec3f(p.xy + vec2f(0.22, 0.15) * (p.z-camera.focus.w), camera.focus.w));
}

@fragment fn shadeGround() -> @location(0) vec4f { return vec4f(0.79, 0.825, 0.864, 1); }

fn ramp(ratio: f32) -> vec3f {
    let t = clamp(ratio, 0.0, 1.0);
    let cold = mix(vec3f(0.09, 0.36, 0.84), vec3f(0.08, 0.81, 0.78), smoothstep(0.0, 0.48, t));
    let hot = mix(vec3f(1.0, 0.78, 0.21), vec3f(0.94, 0.19, 0.09), smoothstep(0.7, 1.0, t));
    return mix(cold, hot, smoothstep(0.4, 0.72, t));
}

@fragment fn shade(v: Vertex) -> @location(0) vec4f {
    let raw = normalize(cross(dpdx(v.world), dpdy(v.world)));
    let n = select(-raw, raw, dot(raw, camera.eye.xyz) > 0);
    let light = normalize(camera.eye.xyz + 1.8 * camera.up.xyz - camera.right.xyz);
    let diffuse = 0.67 + 0.35 * max(0.0, dot(n, light)) + 0.12 * n.z;
    let shine = 0.13 * pow(max(0.0, dot(n, normalize(light + camera.eye.xyz))), 20.0);
    let base = select(v.color.rgb, ramp(v.scalar), v.scalar >= 0.0);
    let color = select(base * diffuse + shine, base, v.color.a < 1.0);
    return vec4f(color, v.color.a);
}

@fragment fn ink() -> @location(0) vec4f { return vec4f(0.071, 0.124, 0.195, 1); }

struct Plane {
    @builtin(position) clip: vec4f,
    @location(0) uv: vec2f,
}
@vertex fn background(@builtin(vertex_index) i: u32) -> Plane {
    let uv = vec2f(f32((i << 1u) & 2u), f32(i & 2u)) * 2.0 - 1.0;
    return Plane(vec4f(uv, 1.0, 1.0), uv);
}
fn lines(cell: vec2f) -> f32 {
    let dist = abs(fract(cell + 0.5) - 0.5) / max(fwidth(cell), vec2f(0.00001));
    return 1.0 - smoothstep(0.0, 1.0, min(dist.x,dist.y));
}
@fragment fn grid(p: Plane) -> @location(0) vec4f {
    let ray = camera.focus.xyz + camera.right.xyz * p.uv.x / camera.right.w +
              camera.up.xyz * p.uv.y / camera.up.w;
    let xy = ray.xy - camera.eye.xy * (ray.z-camera.focus.w)/max(camera.eye.z, 0.00001);
    let cell = xy / camera.grid.x;
    let intensity = (0.07*lines(cell) + 0.075*lines(cell/5.0)) * camera.grid.y * smoothstep(0.04, 0.36, camera.eye.z);
    return vec4f(vec3f(0.917, 0.939, 0.963) + p.uv.y * 0.036 - intensity * vec3f(0.92, 0.72, 0.54), 1.0);
}
