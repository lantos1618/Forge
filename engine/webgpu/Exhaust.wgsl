// Uniform-grid Euler sweep. Pressure and energy are relative to the
// atmosphere, so quiet pressure waves survive f32 subtraction.
fn gather(port: u32) -> vec3f {
    var sum = vec3f(0);
    let count = portCount(port);
    for (var k = 0u; k < count; k++) {
        let c = src[portCell(port, k)];
        sum += vec3f(c.pressure, c.q.w, c.energy + e0);
    }
    return sum;
}

// Series for 1 - (1 - x)^(1/gamma). The valve limits x to [0, 0.1].
fn movedFraction(x: f32) -> f32 {
    let a = 1.0 / 1.4;
    return a*x*(1+x*(1-a)/2*(1+x*(2-a)/3*(1+x*(3-a)/4*
                       (1+x*(4-a)/5*(1+x*(5-a)/6*(1+x*(6-a)/7))))));
}

// One writer per valve. Positive transfers add conserved quantities per
// unit volume. Negative values remove fractions of each local cell.
fn exchange(i: u32, h: f32) {
    let charge = s.charges[i];
    if (charge.w <= 0) {
        s.valves[i] = Transfer();
        return;
    }
    let sum = gather(i);
    let count = f32(portCount(i));
    let delta = s.delta[i];
    let mass = charge.x - delta.x;
    let energy = charge.y - delta.y;
    let sensitivity = 0.4 / charge.z;
    let p = sensitivity * energy;
    let pipe = ambient + sum.x / count;
    let forward = p >= pipe;
    let high = max(p, pipe);
    let low = min(p, pipe);
    let rt = select(pipe * count / sum.y, p * charge.z / mass, forward);
    let ratio = max(0.5282817877, low / high);
    let jet = max(0.0, 1.0 - pow(ratio, 2.0/7.0));
    let u = sqrt(7.0 * rt * jet);
    let kg = charge.w * h * u * high / rt * pow(ratio, 5.0/7.0);
    let v = count * s.volume;
    let equal = (high - low) / (sensitivity + 0.4 / v);
    let donor = select(pipe * v / 0.4, energy, forward);
    let joules = min(min(kg * 3.5 * rt, equal), 0.1 * donor);
    let moved = select(sum.y * s.volume, mass, forward) * movedFraction(joules / donor);
    if (forward) {
        s.delta[i] = delta + vec4f(moved, joules, joules * jet, 0);
        let impulse = sqrt(2.0 * moved * joules * jet);
        s.valves[i] = Transfer(vec4f(portAxis(i).xyz * impulse, moved) / v, joules / v);
    } else {
        s.delta[i] = delta - vec4f(moved, joules, 0, 0);
        s.valves[i] = Transfer(vec4f(-moved / (sum.y * s.volume)), -joules / (sum.z * s.volume));
    }
}

fn advanceCell(i: u32, outside: Cell, ratio: f32) -> f32 {
    var c = src[i];
    let v = c.q.xyz * c.inverse;
    var flow = vec4f(0);
    var energy = 0.0;
    for (var f = 0u; f < 6u; f++) {
        let axis = f / 2u;
        let direction = select(-1.0, 1.0, (f & 1u) != 0u);
        let u = v[axis] * direction;
        let j = links[7u*i + f];
        if (j == -2) {
            let impact = c.q.w * u * (c.sound + abs(u) + u);
            flow[axis] += direction * max(0.01*(c.pressure + ambient) - ambient, c.pressure + impact);
            continue;
        }
        // Rusanov flux for an internal face or a face open to atmosphere.
        var b = outside;
        if (j >= 0) { b = src[u32(j)]; }
        let w = direction * b.q[axis] * b.inverse;
        let wave = max(abs(u) + c.sound, abs(w) + b.sound);
        var flux = 0.5 * (u*c.q + w*b.q + wave*(c.q - b.q));
        flux[axis] += 0.5 * direction * (c.pressure + b.pressure);
        let je = 0.5 * (u*(c.energy + c.pressure + e0 + ambient)
                      + w*(b.energy + b.pressure + e0 + ambient) + wave*(c.energy - b.energy));
        flow += flux;
        energy += je;
        if (j < 0) { exported[i] += ratio * vec2f(flux.w, je); }
    }
    var dq = -ratio * flow;
    var de = -ratio * energy;
    let valve = links[7u*i + 6u];
    if (valve >= 0) {
        let add = s.valves[u32(valve)];
        if (add.q.w < 0) {
            dq += c.q * add.q.w;
            de += (c.energy + e0) * add.energy;
        } else {
            dq += add.q;
            de += add.energy;
        }
    }
    c.q += dq;
    c.energy += de;
    // Match the double checkpoint's 2^-35 J/m³ spacing around e0 at
    // crank boundaries so loading a checkpoint preserves the next step.
    if (s.left <= 0 && s.n == s.intervals && abs(c.energy) < 0x1p-12) {
        c.energy = round(c.energy * 0x1p35) * 0x1p-35;
    }
    return storeCell(i, c);
}

fn storeCell(i: u32, state: Cell) -> f32 {
    var c = state;
    c.inverse = 1.0 / c.q.w;
    let velocity = c.q.xyz * c.inverse;
    c.pressure = 0.4 * (c.energy - 0.5 * dot(c.q.xyz, velocity));
    let p = ambient + c.pressure;
    c.sound = sqrt(1.4 * p * c.inverse);
    dst[i] = c;
    let bound = c.sound + max(max(abs(velocity.x), abs(velocity.y)), abs(velocity.z));
    return select(1e30, bound, c.q.w > 0 && p > 0 && bitcast<u32>(bound) < 0x7f800000u);
}

// Workgroup memory starts at zero. Nonnegative finite floats have the
// same ordering as their unsigned representations.
var<workgroup> peakBits: atomic<u32>;

// Rebuild the derived fields from the conserved checkpoint on the same
// device as the sweep. CPU reciprocal and dot products can round differently.
@compute @workgroup_size(256)
fn refreshGrid(@builtin(global_invocation_id) id: vec3u, @builtin(local_invocation_index) lane: u32,
               @builtin(workgroup_id) group: vec3u, @builtin(num_workgroups) groups: vec3u) {
    var peak = sqrt(1.4 * ambient * (1.0 / s.density));
    for (var i = id.x; i < s.cells; i += groups.x * 256u) {
        peak = max(peak, storeCell(i, dst[i]));
    }
    atomicMax(&peakBits, bitcast<u32>(peak));
    workgroupBarrier();
    if (lane == 0u) { s.peaks[group.x] = bitcast<f32>(atomicLoad(&peakBits)); }
}

@compute @workgroup_size(256)
fn sweep(@builtin(global_invocation_id) id: vec3u, @builtin(local_invocation_index) lane: u32,
         @builtin(workgroup_id) group: vec3u, @builtin(num_workgroups) groups: vec3u) {
    let running = s.status == 0u;
    var peak = 0.0;
    if (running) {
        let inv = 1.0 / s.density;
        let sound = sqrt(1.4 * ambient * inv);
        let outside = Cell(vec4f(0, 0, 0, s.density), 0, 0, sound, inv);
        peak = sound;
        for (var i = id.x; i < s.cells; i += groups.x * 256u) {
            peak = max(peak, advanceCell(i, outside, s.ratio));
        }
    }
    atomicMax(&peakBits, bitcast<u32>(peak));
    workgroupBarrier();
    if (running && lane == 0u) {
        s.peaks[group.x] = bitcast<f32>(atomicLoad(&peakBits));
    }
}
