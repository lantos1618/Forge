R"MSL(
// Cross-plane V8. State exchanged with V8Cycle.ts is SI except angles in degrees.
// The CPU only supplies the initial condition and the current control set.
struct Drive {
    float bore,stroke,rod,clearance,inertia,pistonKg,rodKg,duration;
    float port,stem,lift,discharge,throttle,load,heat,ignition;
    float offsets[8],sparkEnabled,mode,distance,driveRpm;
};
struct Cylinder {
    float mass,energy,fresh,fuel,ignition,armed,fired,enabled;
    float burn,spark,intake,exhaust,jet,heat,enthalpy,work;
};
struct V8Request {
    Drive drive;
    float angle,omega,kinetic,sliding;
    Cylinder initial[8];
    float durationMs;
    uint maxSteps,capacity,workLimit;
};
struct V8Totals { Totals flow; uint words; };
constant float degree=M_PI_F/180.f;
constant bool freeRunning [[function_constant(0)]];
constant bool partitioned [[function_constant(1)]];

// Each ordered dispatch consumes one immutable snapshot and advances a
// disjoint subset of the sparse cells. The next dispatch reduces the new
// CFL maxima before touching the field. Never spin on another threadgroup.
struct V8Stage {
    float peak[32];
    float2 exported[32];
    uint done,k,n;
    float left;
#if TWO_RATE
    float clockRatio;
#endif
    float4 delta[8];
};
struct SavedCrank {
    uint offset,intervals;
    float period;
    float4 charges[8];
    float elapsed,correction,angle,remaining;
    uint sliding;
    float2 shaft;
    Cylinder state[8];
};
struct Scratch {
    Transfer flows[8];
    float ratio;
    uint last,groups;
    V8Stage stages[2];       // alternate each gas substep
    SavedCrank cranks[2];    // alternate at degree boundaries only
};
static_assert(sizeof(Scratch)<=4096,"V8 scratch buffer too small");

// The group leader writes just this tile's partials. Both generations
// live on the GPU, so no pass needs to wait for a CPU reduction.
inline void reduceTile(device V8Stage& next, float fastest,float2 flux,
                       threadgroup float* speeds,threadgroup float2* exports,
                       uint group,uint sg,uint lane,uint nsg) {
    float m=simd_max(fastest);
    float2 v=simd_sum(flux);
    if (!lane) { speeds[sg]=m; exports[sg]=v; }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (!sg) {
        m=simd_max(lane<nsg ? speeds[lane] : 0.f);
        v=simd_sum(lane<nsg ? exports[lane] : float2(0));
        if (!lane) { next.peak[group]=m; next.exported[group]=v; }
    }
}
inline float wrapCycle(float a) {
    return a<0 ? a+720.f : (a>=720.f ? a-720.f : a);
}

// Volume and reciprocating contribution to shaft inertia. Evaluate the
// same slider-crank geometry at both ends and the half degree.
inline float2 slider(constant Drive& d,float angle) {
    float r=d.stroke*0.5f,theta=angle*degree;
    float x=r*sin(theta),reach=sqrt(d.rod*d.rod-x*x);
    float slope=x*(1.f+r*cos(theta)/reach);
    // Rationalize rod - reach to retain clearance close to TDC.
    float descent=r*(1.f-cos(theta))+x*x/(d.rod+reach);
    return float2(M_PI_F*0.25f*d.bore*d.bore*(d.clearance+descent),
        d.pistonKg*slope*slope+d.rodKg*(r*r+x*slope+slope*slope)/3.f);
}
// Only used to test whether a hand-driven shaft has enough energy to
// coast past the next detent after release.
inline float gasWork(constant Drive& d,threadgroup const Cylinder* state,float angle,float step) {
    float total=0;
    for (uint i=0;i<8;++i) {
        float p=angle-d.offsets[i];
        float v0=slider(d,p).x,v1=slider(d,p+step).x;
        total+=state[i].energy*(1.f-powr(v0/v1,0.4f))-ambient*(v1-v0);
    }
    return total;
}
inline float curtain(constant Drive& d,float angle,float open) {
    float lift=sin(M_PI_F*angle/d.duration);
    float area=2.f*d.port*d.lift*lift*lift;
    return M_PI_F*d.discharge*min(area,(d.port*d.port-d.stem*d.stem)*open);
}
// Ambient intake with sonic limit and finite mass equalization.
inline float2 inlet(float mass,float energy,float volume,float area,float dt) {
    float p=0.4f*energy/volume;
    bool out=p>ambient;
    float high=max(p,ambient);
    float ratio=max(0.5282817877f,min(p,ambient)/high);
    float rt=out ? p*volume/mass : 287.05f*298.15f;
    float kg=area*dt*high*sqrt(7.f*powr(ratio,10.f/7.f)*max(0.f,1.f-powr(ratio,2.f/7.f))/rt);
    if (out) {
        float remaining=max(1.f-kg/mass,powr(ambient/p,5.f/7.f));
        return float2(mass*remaining,energy*powr(remaining,1.4f));
    }
    float h=3.5f*rt;
    kg=min(kg,max(0.f,e0*volume-energy)/h);
    return float2(mass+kg,energy+h*kg);
}
inline Cylinder finishCharge(constant Drive& d,Cylinder c,float phase,float dt,float step,
                             float4 charge,float4 transfer,float endVolume) {
    float compressed=charge.y,mid=charge.z;
    float previous=phase-step,middle=wrapCycle(phase-step*0.5f);
    if (step>0 && phase>0 && previous<=0) {
        c.fresh=0;
        c.armed=1; c.fired=0; c.burn=0;
    }
    if (step<0 && (middle>720.f-d.duration || (middle<d.duration && c.fired))) c.armed=0;
    if (step>0 && phase>=d.duration && previous<d.duration && c.armed) {
        c.fuel=d.heat;
        c.ignition=d.ignition;
        c.enabled=d.sparkEnabled;
        c.fired=0; c.burn=0;
    }
    c.spark=step>0 && c.enabled && c.armed && !c.fired && phase>=c.ignition && previous<c.ignition ? 1.f : 0.f;
    if (c.spark) c.fired=1;
    c.intake=c.exhaust=c.jet=c.heat=c.enthalpy=0;
    float halfEnergy=compressed;
    if (middle>=d.duration && middle<=720.f-d.duration) {
        float since=min(46.f,phase-c.ignition);
        if (step>0 && c.armed && c.fired && since>c.burn) {
            float energy=min(c.fuel,1.2e6f*c.fresh);
            c.heat=energy*0.5f*(cos(M_PI_F/46.f*c.burn)-cos(M_PI_F/46.f*since));
            c.burn=since;
            halfEnergy+=c.heat;
        }
    } else if (middle<d.duration) {
        float opening=1.f-cos(0.5f*M_PI_F*d.throttle);
        float2 next=inlet(c.mass,compressed,mid,curtain(d,middle,opening),dt);
        c.intake=next.x-c.mass;
        c.fresh=c.intake>=0 ? c.fresh+c.intake : c.fresh*next.x/c.mass;
        c.mass=next.x;
        halfEnergy=next.y;
        c.enthalpy=halfEnergy-compressed;
    } else {
        c.exhaust=transfer.x;
        c.jet=transfer.z;
        c.mass-=transfer.x;
        c.enthalpy=-transfer.y;
        halfEnergy-=transfer.y;
    }
    float end=halfEnergy*powr(mid/endVolume,0.4f);
    c.work=(c.energy-compressed)+(halfEnergy-end);
    c.energy=end;
    return c;
}

// Adaptive records include the active count at this crank angle. A
// single submission can cover many degrees with different resolutions.
constant uint traceHeader=145+ADAPTIVE;
inline void sampleBank(device const Cell* cells,End port,device const uint* indices,
                       uint lane,device float* sample) {
    float2 sum=0;
    for (uint j=lane;j<port.count;j+=32) {
        Cell c=cells[indices[port.start+j]];
        sum+=float2(c.pressure,dot(c.q.xyz,port.axisArea.xyz)*c.inverse);
    }
    sum=simd_sum(sum);
    if (!lane) {
        sample[0]=sum.x/port.count;
        sample[1]=sum.y*port.axisArea.w/port.count;
    }
}

// In single-group mode this kernel performs an entire request. In tiled
// mode one invocation controls one substep. Only the last substep of an
// interval can finish the charge, advance the crank and open a new record.
kernel void v8Batch(
    device Cell* src [[buffer(0)]],device Cell* dst [[buffer(1)]],
    device const Links* links [[buffer(2)]],device const End* ports [[buffer(3)]],
    device const uint* indices [[buffer(4)]],constant V8Request& request [[buffer(5)]],
    device float* trace [[buffer(6)]],device Scratch& scratch [[buffer(7)]],
    device V8Totals& totals [[buffer(8)]],constant Config& cfg [[buffer(9)]],
    constant uint& pass [[buffer(10)]],
    MESH_ARGUMENTS
    uint t [[thread_index_in_threadgroup]],uint width [[threads_per_threadgroup]],
    uint lane [[thread_index_in_simdgroup]],uint sg [[simdgroup_index_in_threadgroup]],
    uint nsg [[simdgroups_per_threadgroup]]) {
    threadgroup float speeds[32];
    threadgroup float2 exports[32];
    threadgroup Transfer flows[8];
    threadgroup float4 charges[8],feedback[8],volumes[8];
    threadgroup Cylinder state[8];
    threadgroup float2 shaft;
    MESH_LOCAL
    constant Drive& d=request.drive;
    // Normal rotation, prescribed speed, coast, torque handle or slow start.
    const float mode=freeRunning ? 0.f : d.mode;
    const uint groups=partitioned ? scratch.groups : 1u;
    const uint sweep=partitioned ? pass : 0;
    device V8Stage& prev=scratch.stages[(sweep+1)&1];
    device V8Stage& nextStage=scratch.stages[sweep&1];
    const bool resume=partitioned && sweep>1;
    if (resume && prev.done) {
        if (!t) nextStage.done=1;
        return;
    }
    const uint start=resume ? prev.k : 0;
    device SavedCrank& saved=scratch.cranks[start&1];
    // Most substeps are inside a crank interval. Reuse the mid-volume
    // charges until every substep for this angle has been integrated.
    if (resume && (prev.left>0 || prev.n<saved.intervals)) {
        if (!(sweep&1)) { device Cell* tmp=src; src=dst; dst=tmp; }
        float bound=simd_max(lane<groups ? prev.peak[lane] : 0.f);
        if (bound>0.76f*cfg.dx/3.e-12f || sweep>65536) {
            if (!t) { totals.flow.error=1; nextStage.done=1; }
            return;
        }
        uint n=prev.n;
        float left=prev.left;
        if (left<=0) {
            if (sg<2) sampleBank(src,ports[8+sg],indices,lane,trace+saved.offset+traceHeader+4*n+sg*2);
            left=saved.period;
            ++n;
        }
        float h=min(left,0.76f*cfg.dx/(3.f*bound));
        if (sg<8) {
            float4 charge=saved.charges[sg];
            End port=ports[sg];
            float3 sum=charge.w>0 ? gather(src,port,indices,lane) : float3(0);
            if (!lane) {
                float4 delta=prev.delta[sg];
                scratch.flows[sg]=charge.w>0 ? exchange(h,cfg.volume,port,charge,sum,delta)
                                             : Transfer{float4(0),0};
                nextStage.delta[sg]=delta;
            }
        }
        if (!t) {
            scratch.ratio=h/cfg.dx;
            scratch.last=uint(n==saved.intervals && left==h);
            nextStage.done=0; nextStage.k=start;
            nextStage.n=n; nextStage.left=left-h;
        }
        return;
    }
    if (t<8) state[t]=resume ? saved.state[t] : request.initial[t];
    if (!t) shaft=resume ? saved.shaft : float2(request.omega,request.kinetic);
    Cell outside={float4(0,0,0,cfg.density),0,0,0,0};
    float fastest=refresh(outside);
    RATE_CLOCK
    if (!partitioned) for (uint i=t;i<cfg.cells;i+=width) {
        Cell c=src[i];
        fastest=max(fastest,refresh(c));
        src[i]=c;
    }
    float2 exported=0;
    uint steps=partitioned ? sweep-1 : 0,offset=resume ? saved.offset : 0;
    if (steps&1) { device Cell* tmp=src; src=dst; dst=tmp; }
    float elapsed=resume ? saved.elapsed : 0,correction=resume ? saved.correction : 0;
    float angle=resume ? saved.angle : request.angle,remaining=resume ? saved.remaining : d.distance;
    bool sliding=resume ? saved.sliding!=0 : request.sliding!=0;
    threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
    for (uint k=start;k<request.maxSteps;++k) {
        float2 before=shaft;
        const bool continuing=resume && k==start;
        if (!continuing && ((mode==0 && before.x<2.f) || steps>=request.workLimit)) break;
        float oldAngle=angle,oldRemaining=remaining;
        float dt=0.002f,step=1.f,imposed=0,loss=0,handle=0;
        if (mode==1) {
            float speed=d.driveRpm*M_PI_F/30.f;
            step=0;
            if (remaining*speed>0 && abs(remaining)>=1.e-9f) {
                imposed=speed;
                step=copysign(min(abs(remaining),min(1.f,abs(speed)*dt/degree)),speed);
                dt=step*degree/speed;
                remaining-=step;
            }
        } else if (mode==2) {
            float detent=sign(before.x);
            if (abs(before.x)*dt>=degree) {
                dt=degree/abs(before.x);
                step=detent;
            } else step=before.x*dt/degree;
            if (before.x!=0 && before.y<=1200.f*degree &&
                (before.y+gasWork(d,state,angle,detent)<=0 ||
                 (step!=detent && before.y+gasWork(d,state,angle,step)<=0))) {
                loss=before.y;
                before.y=step=0;
            }
        } else if (mode>=3) {
            // The older angle-only handle has a torque limit. At rest the
            // gas work over one degree determines whether it breaks away.
            if (before.x<0) { loss=before.y; before=0; }
            float gas=before.x==0 ? gasWork(d,state,angle,1.f)/degree : 0.f;
            if (mode==3) {
                float error=fmod(remaining,360.f);
                if (error>180.f) error-=360.f;
                if (error< -180.f) error+=360.f;
                handle=clamp(before.x==0 && abs(error)<0.5f ? -gas :
                    2600.f*error*degree-16.f*before.x,-1200.f,1200.f);
            }
            if (before.x>0) dt=degree/before.x;
            else if (gas+handle<=0.01f) { step=0; dt=1.f/240.f; }
            else {
                float inertia=d.inertia;
                for (uint j=0;j<8;++j) inertia+=slider(d,angle-d.offsets[j]).y;
                dt=sqrt(2.f*degree*inertia/(gas+handle));
            }
            // An extremely slow degree can need more gas substeps than a
            // single command allows. Leave it for the chunked air solver.
            if (dt>0.04f) break;
            remaining-=step;
        } else dt=degree/before.x;
        uint intervals=max(1u,uint(ceil(dt*48000.f)));
        // Each degree owns both endpoints of both outlet traces.
        uint words=traceHeader+4*(intervals+1);
        if (offset+words>request.capacity) break;
        device float* record=trace+offset;
        angle=wrapCycle(angle+step);
        if (t<8) {
            float phase=wrapCycle(angle-d.offsets[t]);
            float middle=wrapCycle(phase-step*0.5f);
            float crank=phase>=360 ? phase-360 : phase;
            float2 start=slider(d,crank-step),end=slider(d,crank);
            float mid=slider(d,crank-step*0.5f).x;
            volumes[t]=float4(start,end);
            float area=middle>720.f-d.duration ? curtain(d,middle-(720.f-d.duration),1.f) : 0.f;
            charges[t]=float4(state[t].mass,state[t].energy*powr(start.x/mid,0.4f),mid,area);
        }
        float4 delta=continuing && sg<8 && !lane ? prev.delta[sg] : float4(0);
        uint n=continuing ? prev.n : 0;
        float left=continuing ? prev.left : 0;
        while (true) {
            if (!partitioned) {
                float peak=simd_max(fastest);
                if (!lane) speeds[sg]=peak;
            }
            threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
            float bound=partitioned ? simd_max(lane<groups ? prev.peak[lane] : 0.f)
                                    : simd_max(lane<nsg ? speeds[lane] : 0.f);
            if (bound>0.76f*cfg.dx/3.e-12f || steps>=65536) {
                if (!t) {
                    totals.flow.error=1;
                    if (partitioned) nextStage.done=1;
                }
                return;
            }
            if (left<=0) {
                if (sg<2) sampleBank(src,ports[8+sg],indices,lane,record+traceHeader+4*n+sg*2);
                if (n==intervals) break;
                left=dt/float(intervals);
                ++n;
            }
            float h=min(left,0.76f*cfg.dx/(3.f*bound));
            if (sg<8) {
                float4 charge=charges[sg];
                End port=ports[sg];
                float3 sum=charge.w>0 ? gather(src,port,indices,lane) : float3(0);
                if (!lane) {
                    Transfer flux=charge.w>0 ? exchange(h,cfg.volume,port,charge,sum,delta)
                                             : Transfer{float4(0),0};
                    if (partitioned) scratch.flows[sg]=flux;
                    else flows[sg]=flux;
                }
            }
            if (!partitioned) threadgroup_barrier(mem_flags::mem_threadgroup);
            fastest=outside.sound;
            if (partitioned) {
                // The transport dispatch consumes the transfers, then
                // publishes a fresh CFL maximum for every group.
                device SavedCrank& save=scratch.cranks[k&1];
                if (t<8) {
                    save.state[t]=state[t];
                    save.charges[t]=charges[t];
                }
                if (!lane && sg<8) nextStage.delta[sg]=delta;
                if (!t) {
                    save.intervals=intervals; save.period=dt/float(intervals);
                    save.elapsed=elapsed; save.correction=correction;
                    save.angle=oldAngle; save.remaining=oldRemaining;
                    save.sliding=sliding; save.shaft=shaft;
                    save.offset=offset;
                    nextStage.done=0; nextStage.k=k;
                    nextStage.n=n; nextStage.left=left-h;
                    scratch.ratio=h/cfg.dx;
                    scratch.last=uint(n==intervals && left==h);
                }
                return;
            }
            START_INTERVAL(steps+1,h/cfg.dx,n==intervals && h==left)
            for (uint j=t;j<FINE_COUNT;j+=width) {
                uint i=FINE_ID(j);
                Cell c=advance(i,src,links,flows,outside,h/cfg.dx,exported);
                if (n==intervals && h==left && abs(c.energy)<0x1p-12f)
                    c.energy=rint(c.energy*0x1p35f)*0x1p-35f;
                fastest=max(fastest,refresh(c));
                dst[i]=c;
            }
            COARSE_SWEEP(t,width,h/cfg.dx,n==intervals && h==left,fastest)
            MESH_UPDATE(dst,steps+1)
            device Cell* temp=src; src=dst; dst=temp;
            left-=h;
            ++steps;
        }
        if (sg<8) {
            End port=ports[sg];
            delta.w=ambient+gather(src,port,indices,lane).x/port.count;
            if (!lane) feedback[sg]=delta;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (sg==0) {
            float4 work=0;
            if (t<8) {
                float4 v=volumes[t];
                float phase=wrapCycle(angle-d.offsets[t]);
                Cylinder c=finishCharge(d,state[t],phase,dt,step,
                                        charges[t],feedback[t],v.z);
                state[t]=c;
                work=float4(c.work-ambient*(v.z-v.x),v.y,v.w,0);
                if (mode==1 && step==0) {
                    float r=0.5f*d.stroke,x=r*sin(phase*degree);
                    float slope=x*(1.f+r*cos(phase*degree)/sqrt(d.rod*d.rod-x*x));
                    work.w=-(0.4f*c.energy/v.z-ambient)*M_PI_F*0.25f*d.bore*d.bore*slope;
                }
                if (!(c.mass>0 && c.energy>0 && as_type<uint>(c.energy)<0x7f800000u))
                    work.x=-FLT_MAX;
                device float* row=record+8+t*16;
                row[0]=c.mass; row[1]=c.energy; row[2]=c.fresh; row[3]=c.fuel;
                row[4]=c.ignition; row[5]=c.armed; row[6]=c.fired; row[7]=c.enabled;
                row[8]=c.burn; row[9]=c.spark; row[10]=c.intake; row[11]=c.exhaust;
                row[12]=c.jet; row[13]=c.heat; row[14]=c.enthalpy; row[15]=c.work;
                record[136+t]=feedback[t].w;
            }
            float4 net=simd_sum(work);
            if (!t) {
                float available=before.y+net.x;
                float inertia=d.inertia+net.z;
                constexpr float reference=3200.f*M_PI_F/30.f;
                float drag=d.load/(reference*reference);
                float rotation=step*degree;
                float grip=handle,applied=0;
                if (mode==3 && step!=0) {
                    applied=max(-available,handle*degree);
                    grip=applied/degree;
                    available+=applied;
                }
                float fraction=4.f*drag*abs(rotation)/(d.inertia+net.y+inertia);
                // Accurate 1-exp(-x) for the small brake fraction per degree.
                float brake=available*(fraction<0.01f ?
                    fraction*(1.f-fraction*(0.5f-fraction/6.f)) : 1.f-exp(-fraction));
                float kinetic=available-brake;
                float omega=kinetic>0 ? sign(step)*sqrt(2.f*kinetic/inertia) : 0.f;
                if (mode==1) {
                    omega=imposed;
                    kinetic=0.5f*inertia*omega*omega;
                    brake=drag*omega*abs(omega)*rotation;
                    if (rotation!=0) {
                        applied=kinetic-available+brake;
                        grip=applied/rotation;
                    } else {
                        loss+=available;
                        grip=net.w;
                    }
                }
                if (mode==3 && applied>1200.f*degree) kinetic=-1;
                if (net.x<-1.e30f) kinetic=-FLT_MAX;
                shaft=float2(omega,kinetic);
                record[0]=dt; record[1]=omega; record[2]=kinetic; record[3]=brake;
                record[4]=step; record[5]=grip; record[6]=applied; record[7]=loss;
                record[144]=float(intervals+1);
#if ADAPTIVE
                record[145]=float(mesh.fine+mesh.coarse);
#endif
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (shaft.y<-1.e30f || as_type<uint>(abs(shaft.y))>=0x7f800000u) {
            if (!t) {
                totals.flow.error=1;
                if (partitioned) nextStage.done=1;
            }
            return;
        }
        if (mode==3 && step!=0 && sliding && shaft.x==0) {
            remaining=0;
            sliding=false;
        }
        if (step!=0 && ((mode==3 && shaft.y<0) ||
                        (mode!=3 && mode!=1 && shaft.y<=0))) {
            if (!t) record[0]=0; // terminal marker for the consumer
            ++offset;
            break;
        }
        offset+=words;
        float add=dt*1000.f-correction;
        float next=elapsed+add;
        correction=(next-elapsed)-add;
        elapsed=next;
        if (elapsed>=request.durationMs) break;
    }
    if (partitioned) {
        if (!t) {
            float2 total=0;
            for (uint j=0;j<groups;++j) total+=prev.exported[j];
            totals.flow={total.x*cfg.volume,total.y*cfg.volume,steps,0};
            totals.words=offset;
            nextStage.done=1;
        }
        return;
    }
    float2 subtotal=simd_sum(exported);
    if (!lane) exports[sg]=subtotal;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (!t) {
        float2 total=0;
        for (uint j=0;j<nsg;++j) total+=exports[j];
        totals.flow={total.x*cfg.volume,total.y*cfg.volume,steps,0};
        totals.words=offset;
    }
}

// Sweep zero refreshes the uploaded state. Subsequent sweeps read only
// the prior field, including neighbours across group boundaries.
kernel void sweepTiles(
    device Cell* src [[buffer(0)]],device Cell* dst [[buffer(1)]],
    device const Links* links [[buffer(2)]],device Scratch& scratch [[buffer(7)]],
    constant Config& cfg [[buffer(9)]],constant uint& pass [[buffer(10)]],
    MESH_ARGUMENTS
    uint group [[threadgroup_position_in_grid]],uint groups [[threadgroups_per_grid]],
    uint t [[thread_index_in_threadgroup]],uint width [[threads_per_threadgroup]],
    uint lane [[thread_index_in_simdgroup]],uint sg [[simdgroup_index_in_threadgroup]],
    uint nsg [[simdgroups_per_threadgroup]]) {
    threadgroup float speeds[32];
    threadgroup float2 exports[32];
    device V8Stage& prev=scratch.stages[(pass+1)&1];
    device V8Stage& out=scratch.stages[pass&1];
    Cell outside={float4(0,0,0,cfg.density),0,0,0,0};
    float peak=refresh(outside);
    float2 exported=0;
    if (!pass) {
        if (!group && !t) scratch.groups=groups;
#if TWO_RATE
        if (!group && !t) out.clockRatio=0;
#endif
        for (uint i=group*width+t;i<cfg.cells;i+=width*groups) {
            Cell c=src[i];
            peak=max(peak,refresh(c));
            src[i]=c;
        }
    } else {
        if (out.done) return;
        if (!(pass&1)) { device Cell* tmp=src; src=dst; dst=tmp; }
#if TWO_RATE
        float clockRatio=interval(prev.clockRatio,scratch.ratio,scratch.last,pass,rule);
        if (!group && !t) out.clockRatio=clockRatio;
#endif
#if ADAPTIVE
        const uint start=lane+32*(group+sg*groups);
#else
        const uint start=group*width+t;
#endif
        for (uint j=start;j<FINE_COUNT;j+=width*groups) {
            uint i=FINE_ID(j);
            Cell c=advance(i,src,links,scratch.flows,outside,scratch.ratio,exported);
            if (scratch.last && abs(c.energy)<0x1p-12f)
                c.energy=rint(c.energy*0x1p35f)*0x1p-35f;
            peak=max(peak,refresh(c));
            dst[i]=c;
        }
        COARSE_SWEEP(start,width*groups,scratch.ratio,scratch.last,peak)
        if (!t) exported+=prev.exported[group];
    }
    reduceTile(out,peak,exported,speeds,exports,group,sg,lane,nsg);
}

#if ADAPTIVE
// Compute the pressure/velocity jumps in parallel across all tiles.
// The following dispatch can then restrict the field in place.
kernel void senseTiles(
    device Cell* front [[buffer(0)]],device Cell* back [[buffer(1)]],
    device const Links* links [[buffer(2)]],device Scratch& scratch [[buffer(7)]],
    constant Config& cfg [[buffer(9)]],constant uint& pass [[buffer(10)]],
    MESH_ARGUMENTS
    uint t [[thread_position_in_grid]],uint width [[threads_per_grid]]) {
    if (!scratch.stages[pass&1].done)
        sense((pass&1) ? back : front,links,cfg,jumps,rule,t,width);
}

// Publish the new CFL maximum without returning the field to the CPU.
kernel void adaptTiles(
    device Cell* front [[buffer(0)]],device Cell* back [[buffer(1)]],
    device const Links* links [[buffer(2)]],device Scratch& scratch [[buffer(7)]],
    constant Config& cfg [[buffer(9)]],constant uint& pass [[buffer(10)]],
    MESH_ARGUMENTS
    uint t [[thread_index_in_threadgroup]],uint width [[threads_per_threadgroup]],
    uint lane [[thread_index_in_simdgroup]],uint sg [[simdgroup_index_in_threadgroup]],
    uint nsg [[simdgroups_per_threadgroup]]) {
    MESH_LOCAL
    threadgroup float maxima[32];
    device V8Stage& current=scratch.stages[pass&1];
    if (current.done) return;
    float peak=rebalance((pass&1) ? back : front,links,cfg,blocks,split,work,jumps,mesh,
                         rule,RATE_TOPOLOGY counts,pass,t,width,true);
    float speed=simd_max(peak);
    if (!lane) maxima[sg]=speed;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (!sg) {
        float bound=simd_max(lane<nsg ? maxima[lane] : 0.f);
        current.peak[lane]=lane ? 0.f : max(bound,sqrt(1.4f*ambient/cfg.density));
    }
}
#endif
)MSL"
