R"MSL(
#include <metal_stdlib>
using namespace metal;

// Same sparse Euler stencil and valve law as Manifold::advance. Keeping
// gauge energy and pressure avoids cancellation at quiet open ends.
constant float ambient=100000.f, e0=250000.f;
struct Cell { float4 q; float energy,pressure,sound,inverse; }; // momentum, density
struct Links { int face[6],valve; };
struct End { float4 axisArea; uint start,count; };
struct Config {
    uint cells,inlets,mouths,intervals;
    float dx,volume,period,density;
};
struct Totals { float mass,energy; uint steps,error; };
struct Transfer { float4 q; float energy; };

inline float refresh(thread Cell& c) {
    c.inverse=1.f/c.q.w;
    float3 v=c.q.xyz*c.inverse;
    c.pressure=0.4f*(c.energy-0.5f*dot(c.q.xyz,v));
    float p=ambient+c.pressure;
    c.sound=sqrt(1.4f*p*c.inverse);
    float bound=c.sound+max(max(abs(v.x),abs(v.y)),abs(v.z));
    // Propagate invalid states through the maximum reduction, even under
    // fast math. All lanes then stop together at the next barrier.
    return c.q.w>0 && p>0 && as_type<uint>(bound)<0x7f800000u ? bound : FLT_MAX;
}

inline float3 gather(device const Cell* src, End port, device const uint* indices, uint lane) {
    float3 sum=0;
    for (uint k=lane;k<port.count;k+=32) {
        Cell c=src[indices[port.start+k]];
        sum+=float3(c.pressure,c.q.w,c.energy+e0);
    }
    return simd_sum(sum);
}

// 1-(1-x)^(1/gamma), for 0 <= x <= 0.1. Subtracting two numbers
// near one in float would round away quiet valve flow.
inline float movedFraction(float x) {
    constexpr float a=1.f/1.4f;
    return a*x*(1+x*(1-a)/2*(1+x*(2-a)/3*(1+x*(3-a)/4*
                         (1+x*(4-a)/5*(1+x*(5-a)/6*(1+x*(6-a)/7))))));
}

inline Transfer exchange(float h,float volume,End port,float4 charge,float3 sum,thread float4& delta) {
    float mass=charge.x-delta.x, energy=charge.y-delta.y;
    float sensitivity=0.4f/charge.z;
    float p=sensitivity*energy, pipe=ambient+sum.x/port.count;
    bool out=p>=pipe;
    float high=max(p,pipe), low=min(p,pipe);
    float rt=out ? p*charge.z/mass : pipe*port.count/sum.y;
    float ratio=max(0.5282817877f,low/high);
    float jet=max(0.f,1.f-powr(ratio,2.f/7.f));
    float u=sqrt(7.f*rt*jet);
    float kg=charge.w*h*u*high/rt*powr(ratio,5.f/7.f);
    float v=port.count*volume;
    float equal=(high-low)/(sensitivity+0.4f/v);
    float donor=out ? energy : pipe*v/0.4f;
    float joules=min(min(kg*3.5f*rt,equal),0.1f*donor);
    float moved=(out ? mass : sum.y*volume)*movedFraction(joules/donor);
    if (out) {
        delta.xyz+=float3(moved,joules,joules*jet);
        float impulse=sqrt(2.f*moved*joules*jet);
        return {float4(port.axisArea.xyz*impulse,moved)/v,joules/v};
    }
    delta.xy-=float2(moved,joules);
    // Reverse flow removes a fraction of the local momentum and energy.
    return {float4(-moved/(sum.y*volume)),-joules/(sum.z*volume)};
}

// Solve one oriented aperture. Fine/coarse interfaces use the identical
// Rusanov flux on both sides, repeated only for distinct incident states.
inline void addFace(Cell c,float3 v,int j,uint f,float area,device const Cell* src,
                    Cell outside,float ratio,thread float4& flow,thread float& energy,
                    thread float2& exported) {
    uint axis=f/2;
    float sign=(f&1) ? 1.f : -1.f;
    float u=v[axis]*sign;
    if (j==-2) {
        float impact=c.q.w*u*(c.sound+abs(u)+u);
        flow[axis]+=area*sign*max(0.01f*(c.pressure+ambient)-ambient,c.pressure+impact);
        return;
    }
    Cell b=j<0 ? outside : src[j];
    float w=sign*b.q[axis]*b.inverse;
    float wave=max(abs(u)+c.sound,abs(w)+b.sound);
    float4 flux=0.5f*(u*c.q+w*b.q+wave*(c.q-b.q));
    flux[axis]+=0.5f*sign*(c.pressure+b.pressure);
    float je=0.5f*(u*(c.energy+c.pressure+e0+ambient)+w*(b.energy+b.pressure+e0+ambient)
                  +wave*(c.energy-b.energy));
    flow+=area*flux;
    energy+=area*je;
    if (j<0) exported+=ratio*area*float2(flux.w,je);
}

// Valve transfers live in threadgroup memory for a fused step and in
// device memory for ordered, multi-group sweeps.
template<typename Transfers>
inline Cell advance(uint i,device const Cell* src,device const Links* links,
                    Transfers valves,Cell outside,float ratio,
                    thread float2& exported) {
    Cell c=src[i];
    float3 v=c.q.xyz*c.inverse;
    float4 flow=0;
    float energy=0;
    Links l=links[i];
    #pragma unroll
    for (uint f=0;f<6;++f) {
        int j=l.face[f];
        addFace(c,v,j,f,1.f,src,outside,ratio,flow,energy,exported);
    }
    float4 dq=-ratio*flow;
    float de=-ratio*energy;
    if (l.valve>=0) {
        Transfer add=valves[l.valve];
        if (add.q.w<0) {
            dq+=c.q*add.q.w;
            de+=(c.energy+e0)*add.energy;
        } else {
            dq+=add.q;
            de+=add.energy;
        }
    }
    c.q+=dq;
    c.energy+=de;
    return c;
}

)MSL"
#include "manifold_lod.inc"
R"MSL(
// One group owns the connected network for an entire crank interval.
// Global CFL, valve exchange, pressure and audio taps stay on-device.
// Each lane can cover several sparse cells. No CPU fence per substep.
kernel void manifoldStep(
    device Cell* src [[buffer(0)]],device Cell* dst [[buffer(1)]],
    device const Links* links [[buffer(2)]],device const End* ports [[buffer(3)]],
    device const uint* indices [[buffer(4)]],device const float4* charges [[buffer(5)]],
    device float4* feedback [[buffer(6)]],device float2* audio [[buffer(7)]],
    device Totals& totals [[buffer(8)]],constant Config& cfg [[buffer(9)]],
    MESH_ARGUMENTS
    uint t [[thread_index_in_threadgroup]],uint width [[threads_per_threadgroup]],
    uint lane [[thread_index_in_simdgroup]],uint sg [[simdgroup_index_in_threadgroup]],
    uint nsg [[simdgroups_per_threadgroup]]) {
    threadgroup float speeds[32];
    threadgroup float2 exports[32];
    threadgroup Transfer flows[64];
    MESH_LOCAL
    Cell outside={float4(0,0,0,cfg.density),0,0,0,0};
    float fastest=refresh(outside);
    RATE_CLOCK
    for (uint i=t;i<cfg.cells;i+=width) {
        Cell c=src[i];
        fastest=max(fastest,refresh(c));
        src[i]=c;
    }
    float4 delta=0;
    float2 exported=0;
    uint steps=0, n=0;
    float left=0;
    // One simdgroup per port, with striding for networks that have more
    // ports than groups. The lane that owns the result accumulates the
    // signed cylinder transfer in registers until the crank step ends.
    while (true) {
        float peak=simd_max(fastest);
        if (!lane) speeds[sg]=peak;
        threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
        float bound=simd_max(lane<nsg ? speeds[lane] : 0.f);
        if (bound>0.76f*cfg.dx/3.e-12f || steps>=65536) {
            if (!t) totals.error=1;
            return;
        }
        if (left<=0) {
            for (uint j=sg;j<cfg.mouths;j+=nsg) {
                End port=ports[cfg.inlets+j];
                float2 sum=0;
                for (uint k=lane;k<port.count;k+=32) {
                    Cell c=src[indices[port.start+k]];
                    sum+=float2(c.pressure,dot(c.q.xyz,port.axisArea.xyz)*c.inverse);
                }
                sum=simd_sum(sum);
                if (!lane) audio[n*cfg.mouths+j]=sum*float2(1,port.axisArea.w)/float(port.count);
            }
            if (n==cfg.intervals) break;
            left=cfg.period;
            ++n;
        }
        float h=min(left,0.76f*cfg.dx/(3.f*bound));
        for (uint j=sg;j<cfg.inlets;j+=nsg) {
            float4 charge=charges[j];
            End port=ports[j];
            float3 sum=charge.w>0 ? gather(src,port,indices,lane) : float3(0);
            if (lane==j/nsg) {
                flows[j]=charge.w>0 ? exchange(h,cfg.volume,port,charge,sum,delta)
                                    : Transfer{float4(0),0};
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        fastest=outside.sound;
        START_INTERVAL(steps+1,h/cfg.dx,n==cfg.intervals && h==left)
        for (uint j=t;j<FINE_COUNT;j+=width) {
            uint i=FINE_ID(j);
            Cell c=advance(i,src,links,flows,outside,h/cfg.dx,exported);
            // Checkpoints store absolute energy in double. At 250000
            // its ulp is 2^-35. Canonicalise tiny gauge energies at
            // the step boundary so a rewind is bit-reproducible.
            if (n==cfg.intervals && h==left && abs(c.energy)<0x1p-12f)
                c.energy=rint(c.energy*0x1p35f)*0x1p-35f;
            fastest=max(fastest,refresh(c));
            dst[i]=c;
        }
        COARSE_SWEEP(t,width,h/cfg.dx,n==cfg.intervals && h==left,fastest)
        MESH_UPDATE(dst,steps+1)
        device Cell* temp=src; src=dst; dst=temp;
        left-=h;
        ++steps;
    }
    for (uint j=sg;j<cfg.inlets;j+=nsg) {
        End port=ports[j];
        delta.w=ambient+gather(src,port,indices,lane).x/port.count;
        if (lane==j/nsg) feedback[j]=delta;
    }
    float2 subtotal=simd_sum(exported);
    if (!lane) exports[sg]=subtotal;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (!t) {
        float2 total=0;
        for (uint j=0;j<nsg;++j) total+=exports[j];
        totals={total.x*cfg.volume,total.y*cfg.volume,steps,0};
    }
}
)MSL"
