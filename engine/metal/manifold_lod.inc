R"MSL(
#if ADAPTIVE
// Base cells remain addressable even while their parent is active.
// Fine and fast merged work grow from opposite ends of the base list.
// Two-rate mode appends a separate range for complete slow blocks.
struct Block { uint first,count,offset,faces; };
struct Aperture { int face[6]; };
struct MeshParams { uint blocks,pinned,phase,period; float refine,coarsen; };
struct MeshStats {
    uint fine,coarse,minimum,maximum,changes,through,slow,pad;
    ulong updates,coarseUpdates,skipped,pairs;
};
#if TWO_RATE
#define RATE_ARGUMENTS \
    device const uint* full [[buffer(18)]], \
    device Transfer* registers [[buffer(19)]],
#define RATE_TOPOLOGY full,
#define RATE_CLOCK float clockRatio=0;
// A negative ratio defers the coarse step, a positive one settles the
// previous interval. Never leave a partial step at a remesh or crank end.
inline float interval(float previous,float ratio,bool last,uint step,constant MeshParams& rule) {
    if (previous<0) return -previous;
    return !last && (rule.phase+step)%rule.period!=0 ? -ratio : 0.f;
}
#define START_INTERVAL(step,ratio,last) clockRatio=interval(clockRatio,ratio,last,step,rule);
#define HISTORY registers,jumps,clockRatio,slow,
#else
#define RATE_ARGUMENTS
#define RATE_TOPOLOGY
#define RATE_CLOCK
#define START_INTERVAL(step,ratio,last)
#define HISTORY
#endif
#define MESH_ARGUMENTS \
    RATE_ARGUMENTS \
    device const Block* blocks [[buffer(11)]], \
    device const Aperture* apertures [[buffer(12)]], \
    device uint* split [[buffer(13)]],device uint* work [[buffer(14)]], \
    device float* jumps [[buffer(15)]],device MeshStats& mesh [[buffer(16)]], \
    constant MeshParams& rule [[buffer(17)]],
#define MESH_LOCAL threadgroup atomic_uint counts[4];
#define MESH_UPDATE(field,step) \
    if (((step)+rule.phase)%rule.period==0) \
        fastest=max(outside.sound,rebalance(field,links,cfg,blocks,split,work,jumps,mesh,rule,RATE_TOPOLOGY counts,step,t,width));

inline void sense(device const Cell* field,device const Links* links,constant Config& cfg,
                  device float* jumps,constant MeshParams& rule,uint t,uint width) {
    for (uint i=rule.pinned+t;i<cfg.cells;i+=width) {
        Cell a=field[i];
        float jump=0;
        for (uint d=0;d<6;d++) {
            int j=links[i].face[d];
            if (j<0) continue;
            Cell b=field[j];
            float3 dv=abs(a.q.xyz*a.inverse-b.q.xyz*b.inverse);
            float speed=max(dv.x,max(dv.y,dv.z));
            jump=max(jump,max(abs(a.pressure-b.pressure)/(ambient+min(a.pressure,b.pressure)),
                              speed/min(a.sound,b.sound)));
        }
        jumps[i]=jump;
    }
}

inline float rebalance(device Cell* field,device const Links* links,constant Config& cfg,
                       device const Block* blocks,device uint* split,device uint* work,
                       device float* jumps,device MeshStats& mesh,constant MeshParams& rule,
#if TWO_RATE
                       device const uint* full,
#endif
                       threadgroup atomic_uint* counts,uint step,uint t,uint width,bool sensed=false) {
    if (!sensed) {
        threadgroup_barrier(mem_flags::mem_device);
        sense(field,links,cfg,jumps,rule,t,width);
    }
    if (t<4) atomic_store_explicit(counts+t,0u,memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_device|mem_flags::mem_threadgroup);
    for (uint k=rule.pinned+t;k<rule.blocks;k+=width) {
        Block patch=blocks[k];
        float jump=0;
        for (uint j=patch.first;j<patch.first+patch.count;j++) jump=max(jump,jumps[j]);
        uint previous=split[k],fine=uint(jump>(previous ? rule.coarsen : rule.refine));
        if (fine!=previous) {
            atomic_fetch_add_explicit(counts+2,1u,memory_order_relaxed);
            split[k]=fine;
            if (!fine) {
                // Restrict conserved density, momentum and total energy.
                Cell c={};
                for (uint j=patch.first;j<patch.first+patch.count;j++) {
                    c.q+=field[j].q;
                    c.energy+=field[j].energy;
                }
                c.q/=float(patch.count); c.energy/=float(patch.count);
                if (abs(c.energy)<0x1p-12f) c.energy=rint(c.energy*0x1p35f)*0x1p-35f;
                refresh(c);
                for (uint j=patch.first;j<patch.first+patch.count;j++) field[j]=c;
            }
        }
#if TWO_RATE
        // Reuse this block's sensor slots as interface tags. Pinned
        // voxels are always fast and never enter the sensor pass.
        bool slow=full[k] && !fine;
        for (uint j=patch.first;j<patch.first+patch.count;j++) jumps[j]=float(slow);
        if (slow) {
            uint pos=atomic_fetch_add_explicit(counts+3,1u,memory_order_relaxed);
            work[cfg.cells+pos]=k;
            continue;
        }
#endif
        if (fine) {
            uint pos=rule.pinned+atomic_fetch_add_explicit(counts,patch.count,memory_order_relaxed);
            for (uint i=0;i<patch.count;i++) work[pos+i]=patch.first+i;
        } else {
            uint pos=atomic_fetch_add_explicit(counts+1,1u,memory_order_relaxed);
            work[cfg.cells-1-pos]=k;
        }
    }
    threadgroup_barrier(mem_flags::mem_device|mem_flags::mem_threadgroup);
    if (!t) {
        mesh.updates+=ulong(step-mesh.through)*(mesh.fine+mesh.coarse);
        mesh.coarseUpdates+=ulong(step-mesh.through)*mesh.coarse;
        mesh.through=step;
        mesh.fine=rule.pinned+atomic_load_explicit(counts,memory_order_relaxed);
        mesh.slow=atomic_load_explicit(counts+3,memory_order_relaxed);
        mesh.coarse=mesh.slow+atomic_load_explicit(counts+1,memory_order_relaxed);
        mesh.changes+=atomic_load_explicit(counts+2,memory_order_relaxed);
        mesh.minimum=min(mesh.minimum,mesh.fine+mesh.coarse);
        mesh.maximum=max(mesh.maximum,mesh.fine+mesh.coarse);
    }
    float peak=0;
    for (uint i=t;i<cfg.cells;i+=width) {
        Cell c=field[i];
        peak=max(peak,refresh(c));
    }
    threadgroup_barrier(mem_flags::mem_device);
    return peak;
}

// Four adjacent lanes solve the exterior of a merged block. Reusing
// the six-direction stencil keeps each direction uniform across SIMD.
inline float coarseStep(uint k,uint slot,device const Cell* src,device Cell* dst,device const Block* blocks,
                        device const Aperture* apertures,Cell outside,
#if TWO_RATE
                        device Transfer* registers,device const float* jumps,float clockRatio,bool slow,
#endif
                        float ratio,bool last,thread float2& exported) {
    Block patch=blocks[k];
    Cell c=src[patch.first];
    float3 v=c.q.xyz*c.inverse;
    float4 flow=0;
    float energy=0;
    for (uint a=patch.offset+slot;a<patch.offset+patch.faces;a+=4) {
        Aperture edge=apertures[a];
        #pragma unroll
        for (uint f=0;f<6;++f) {
            int j=edge.face[f];
            if (j==-3) continue;
#if TWO_RATE
            // The fast side advances on both passes. Register only the
            // interface impulse on the first. Coarse/coarse faces and
            // walls use the combined duration once on the second.
            bool fastFace=!slow || (j>=0 && jumps[j]==0);
            if (clockRatio<0 && !fastFace) continue;
            float span=fastFace ? ratio : ratio+clockRatio;
            addFace(c,v,j,f,span,src,outside,ratio,flow,energy,exported);
#else
            addFace(c,v,j,f,1.f,src,outside,ratio,flow,energy,exported);
#endif
        }
    }
#if TWO_RATE
    if (slow && clockRatio<0) {
        registers[4*k+slot]=Transfer{flow,energy};
        dst[patch.first+slot]=c;
        dst[patch.first+slot+4]=c;
        return c.sound+max(max(abs(v.x),abs(v.y)),abs(v.z));
    }
    if (slow && clockRatio>0) {
        Transfer first=registers[4*k+slot];
        flow+=first.q;
        energy+=first.energy;
    }
#endif
    for (ushort d=1;d<=2;d*=2) {
        flow+=simd_shuffle_xor(flow,d);
        energy+=simd_shuffle_xor(energy,d);
    }
#if TWO_RATE
    const float scale=1.f/float(patch.count);
#else
    const float scale=ratio/float(patch.count);
#endif
    c.q-=scale*flow;
    c.energy-=scale*energy;
    if (last && abs(c.energy)<0x1p-12f) c.energy=rint(c.energy*0x1p35f)*0x1p-35f;
    float peak=refresh(c);
    for (uint j=patch.first+slot;j<patch.first+patch.count;j+=4) dst[j]=c;
    return peak;
}
#define FINE_COUNT mesh.fine
#define FINE_ID(idx) work[idx]
#if TWO_RATE
#define COUNT_PAIRS(begin) \
    if (!(begin) && clockRatio<0 && mesh.slow) { mesh.pairs++; mesh.skipped+=mesh.slow; }
#else
#define COUNT_PAIRS(begin)
#endif
#define COARSE_SWEEP(begin,stride,ratio,last,peak) \
    COUNT_PAIRS(begin) \
    for (uint q=(begin);q<mesh.coarse*4;q+=(stride)) { \
        bool slow=q/4<mesh.slow; \
        uint k=work[slow ? cfg.cells+q/4 : cfg.cells-1-(q/4-mesh.slow)]; \
        peak=max(peak,coarseStep(k,q%4,src,dst,blocks,apertures,outside,HISTORY ratio,last,exported)); \
    }
#else
#define MESH_ARGUMENTS
#define MESH_LOCAL
#define MESH_UPDATE(field,step)
#define RATE_CLOCK
#define START_INTERVAL(step,ratio,last)
#define FINE_COUNT cfg.cells
#define FINE_ID(idx) (idx)
#define COARSE_SWEEP(begin,stride,ratio,last,peak)
#endif
)MSL"
