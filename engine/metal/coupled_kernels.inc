// The controller and grid dispatches execute in order on one Metal queue.
// One SIMD group reduces the previous field and advances the valve. The
// following grid dispatch consumes its source directly from device memory.
R"MSL(
struct Slide {
    float position, speed, inverseMass, acceleration;
    float lower, upper, damping, stiffness, rest;
    float coilRate, freeLength, solidLength, initialSpan, slope, maxCompression, start;
};
struct Run {
    Step step;
    ValveState valve;
    Slide slides[2];
    float remaining, peakVent, peakExhaust, outlet, peakOutlet, speed, wave;
    float inlet, vent, transfer, exhaust, escaped;
    uint rigid, chambers, passes, active, pending, failed;
};
struct Coupling {
    ValveParams valve;
    float pitch, area, volume, wallSpeed, dt, cfl, minStep;
    float pressureTolerance, velocityTolerance, ambientSound, fraction, gasConstant;
    uint particles, ports, partials, walls, steps, supplying, bodies;
};
struct RigidBody {
    float4 velocity, omega, centreAndInverseMass, acceleration;
    float4 inverseInertia[3];
    float4 slideAxis;
};
struct WallFace {
    float4 centre;
    uint body, axis, pad0, pad1;
};

inline void moveSlide(thread Slide& s,float gas,float dt) {
    s.start=s.position;
    const float spring=s.stiffness*(s.rest-s.position);
    const float length=s.initialSpan+s.slope*s.position;
    const float compression=max(0.f,s.freeLength-max(length,s.solidLength));
    s.maxCompression=max(s.maxCompression,compression);
    const float force=gas+spring+s.slope*s.coilRate*compression-s.damping*s.speed;
    s.speed+=dt*(s.acceleration+force*s.inverseMass);
    s.position+=dt*s.speed;
    if (s.position<s.lower || s.position>s.upper) {
        s.position=clamp(s.position,s.lower,s.upper);
        s.speed=0;
    }
}

// No per-dispatch host readback. Only a complete physical step is exposed
// to the rigid contact solver. A closed seat can advance while air is idle.
kernel void couple(device Run& stored [[buffer(6)]],
                   device const Gas *field [[buffer(0)]],
                   device const Reduction *stats [[buffer(5)]],
                   device const uint *ports [[buffer(7)]],
                   constant Coupling& cfg [[buffer(8)]],
                   constant uint& finish [[buffer(9)]],
                   uint lane [[thread_index_in_simdgroup]],
                   uint lanes [[threads_per_simdgroup]]) {
    if (stored.failed || (!stored.pending && stored.rigid==cfg.steps && stored.remaining<=0)) return;
    float4 maxima=0;
    float2 transverse=0;
    float escaped=0;
    if (stored.pending) {
        for (uint j=lane;j<cfg.partials;j+=lanes) {
            const float4 v=stats[j].peak;
            transverse=max(transverse,stats[j].transverse);
            maxima=max(maxima,v);
            escaped+=v.w;
        }
    }
    float3 port=0;
    for (uint j=lane;j<cfg.ports;j+=lanes) {
        const Gas cell=field[ports[j]];
        port+=float3(cell.p,cell.q.w,cell.energy+stored.step.ambientEnergy);
    }
    maxima=simd_max(maxima);
    transverse=simd_max(transverse);
    escaped=simd_sum(escaped);
    port=simd_sum(port);
    if (lane) return;
    Run r=stored;
    if (r.pending) {
        // Unsplit Rusanov uses the sum of the directional spectral radii.
        // cfg.cfl already contains the division by three. Include ambient
        // in every direction, even for a cold expanding jet.
        const float3 radii=max(float3(transverse,maxima.x),cfg.ambientSound);
        r.wave=(radii.x+radii.y+radii.z)/float(dimensions);
        r.speed=sqrt(maxima.y);
        r.active=maxima.z>cfg.pressureTolerance || r.speed>cfg.velocityTolerance;
        r.escaped+=escaped*cfg.area*r.step.wallTime;
        r.pending=0;
        if (!isfinite(maxima.x) || !isfinite(r.escaped)) r.failed=1;
    }
    r.step.count=0;
    // Already completed or invalid batches must not consume a stale
    // alternate buffer when more dispatches were reserved than needed.
    if (stored.pending || !r.passes) {
        r.outlet=cfg.ports ? port.x/float(cfg.ports) : cfg.valve.ambient;
        r.peakOutlet=max(r.peakOutlet,r.outlet);
        loadValve(r.valve,cfg.valve,r.outlet);
    }
    if (finish || r.failed || (r.rigid==cfg.steps && r.remaining<=0)) {
        stored=r;
        return;
    }
    const float portTemp=cfg.ports ? port.x/(port.y*cfg.gasConstant) : cfg.valve.ramTemperature;
    const float portVolume=cfg.volume*float(max(1u,cfg.ports));
    r.step.velocityCorrection=cfg.wallSpeed<cfg.velocityTolerance ? 0.f :
        max(0.f,1.f-max(r.speed,cfg.wallSpeed)/r.step.lowMachSpeed);
    const float courant=min(cfg.cfl,(1.f-0.5f*r.step.velocityCorrection)/float(dimensions));
    const float stable=courant*cfg.pitch/(r.wave+cfg.wallSpeed);
    if (!(stable>=cfg.minStep)) {
        stored.failed=1;
        stored.step.count=0;
        return;
    }
    while (r.rigid<cfg.steps || r.remaining>0) {
        if (r.remaining<=0) {
            moveSlide(r.slides[0],r.valve.pilotForce,cfg.dt);
            moveSlide(r.slides[1],r.valve.ramForce,cfg.dt);
            r.remaining=cfg.dt;
            ++r.rigid;
        }
        const bool still=!r.active && cfg.wallSpeed<cfg.velocityTolerance;
        const bool shut=r.slides[0].position>=0 && r.slides[0].start>=0;
        const float dt=still && shut ? r.remaining : min(stable,r.remaining);
        r.remaining-=dt;
        const float t=1.f-r.remaining/cfg.dt;
        const float pilot=mix(r.slides[0].start,r.slides[0].position,t);
        const float ram=mix(r.slides[1].start,r.slides[1].position,t);
        const ValveFlux f=tickValve(r.valve,cfg.valve,pilot,ram,dt,cfg.supplying!=0,
                                    r.outlet,portTemp,portVolume,cfg.fraction);
        if (r.valve.invalid || !isfinite(f.mass) || !isfinite(f.energy)) {
            r.failed=1;
            break;
        }
        ++r.chambers;
        r.inlet+=f.inlet;
        r.vent+=f.vent;
        r.transfer+=f.transfer;
        r.exhaust+=f.mass;
        r.peakVent=max(r.peakVent,f.vent/dt);
        r.peakExhaust=max(r.peakExhaust,f.mass/dt);
        if (still && f.mass==0 && f.energy==0) continue;
        r.step.ratio=dt/cfg.pitch;
        r.step.wallTime=dt;
        r.step.count=cfg.particles;
        r.step.mass=f.mass>=0 ? f.mass/portVolume : f.mass/(cfg.volume*port.y);
        r.step.energy=f.mass>=0 ? f.energy/portVolume : f.energy/(cfg.volume*port.z);
        r.step.momentum=f.momentum/portVolume;
        r.pending=1;
        ++r.passes;
        break;
    }
    stored=r;
}

// Each body integrates its own linear and angular impulse from the actual
// exposed faces. Collision projection uses the resulting velocity in Jolt.
kernel void integrateBodies(device RigidBody *bodies [[buffer(0)]],
                            device const WallFace *faces [[buffer(1)]],
                            device const float *loads [[buffer(2)]],
                            constant Coupling& cfg [[buffer(3)]],
                            device const Run& run [[buffer(4)]],
                            uint id [[threadgroup_position_in_grid]],
                            uint lane [[thread_index_in_simdgroup]],
                            uint lanes [[threads_per_simdgroup]]) {
    if (id>=cfg.bodies || run.failed || run.rigid!=cfg.steps || run.remaining>0) return;
    RigidBody b=bodies[id];
    const float inv=b.centreAndInverseMass.w;
    if (!inv) return;
    float3 impulse=0, torque=0;
    if (run.passes) {
        for (uint i=lane;i<cfg.walls;i+=lanes) {
            const WallFace wall=faces[i];
            if (wall.body!=id) continue;
            float3 f=0;
            f[wall.axis]=loads[i]*cfg.area;
            impulse+=f;
            torque+=cross(wall.centre.xyz-b.centreAndInverseMass.xyz,f);
        }
    }
    impulse=simd_sum(impulse);
    torque=simd_sum(torque);
    if (lane) return;
    const float h=cfg.dt*float(cfg.steps);
    const float3 axis=b.slideAxis.xyz;
    const float3 friction=axis*(b.slideAxis.w*dot(axis,b.velocity.xyz));
    b.velocity.xyz+=h*(b.acceleration.xyz-inv*friction)+inv*impulse;
    b.omega.xyz+=float3(dot(torque,b.inverseInertia[0].xyz),dot(torque,b.inverseInertia[1].xyz),
                         dot(torque,b.inverseInertia[2].xyz));
    bodies[id]=b;
}
)MSL"
