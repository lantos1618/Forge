// Embedded so the static library, Node addon, and app share the same kernel
// independently of the working directory and without an offline Metal SDK.
R"MSL(
#include <metal_stdlib>
using namespace metal;

constant int exterior = -1;
constant int firstWall = -2;
constant uint dimensions = 3;
constant uint axial = 2;

struct Gas {
    float4 q;                    // momentum density xyz, density
    float energy, p, sound, inv; // energy relative to ambient, absolute p, c, 1/rho
};
struct Links {
    int neighbor[2*dimensions];
    uint fluid, inlet;
};
struct Reduction {
    float4 peak;
    float2 transverse;
};
struct Step {
    Gas ambient;
    float ambientEnergy, gamma, ratio, wallFloor;
    float mass, momentum, energy;
    uint count;
    float wallTime, lowMachSpeed, velocityCorrection;
};

// Both members of a face evaluate it in the same orientation. A thread
// writes only its own cell, so there are no scatter races or float atomics.
template<bool adaptive>
inline void updateGas(device const Gas *before,
                      device Gas *after,
                      device const Links *links,
                      device const float *wallSpeed,
                      device float *wallLoad,
                      device Reduction *stats,
                      constant Step &s,
                      device const float *densityTail, device float *nextTail,
                      device const uint2 *leaves, uint3 grid, uint index,
                      uint lane,
                      uint lanes) {
    if (!s.count) return;
    float maxWave=0, speed2=0, deviation=0, escaped=0;
    float2 transverse=0;
    const uint i=adaptive && index<s.count ? leaves[index].x : index;
    const bool coarse=adaptive && index<grid.x;
    const uint stride[]={1,grid.y,grid.z};
    if (index<s.count && (adaptive || links[i].fluid)) {
        const Gas g=before[i];
        const float p0=s.ambient.p;
        const float3 velocity=g.q.xyz*g.inv;
        float4 dq=0;
        float de=0;
        #pragma clang loop unroll(full)
        for (uint axis=0;axis<dimensions;++axis) {
            #pragma clang loop unroll(full)
            for (uint side=0;side<2;++side) {
                const float sign=side ? 1.f : -1.f;
                const uint face=2*axis+side;
                const bool split=coarse && (leaves[index].y & (1u<<face));
                const uint corner=i+(coarse ? side*stride[axis] : 0);
                const uint samples=split ? 4 : 1;
                const float multiplicity=coarse && !split ? 4.f : 1.f;
                const float weight=sign*0.5f*multiplicity;
                for (uint sub=0;sub<samples;++sub) {
                    const uint child=corner+(sub&1)*stride[(axis+1)%3]+(sub>>1)*stride[(axis+2)%3];
                    const int j=links[child].neighbor[face];
                    if (j<=firstWall) {
                        const int wall=firstWall-j;
                        const float speed=wallSpeed[wall];
                        const float v=(velocity[axis]-speed)*sign;
                        const float impact=g.q.w*v*(g.sound+abs(v)+v);
                        const float p=max(s.wallFloor*g.p,g.p+impact);
                        const float load=sign*(p-p0);
                        dq[axis]-=load;
                        de-=sign*p*speed;
                        if (s.wallTime>0) wallLoad[wall]+=load*s.wallTime;
                        else wallLoad[wall]=load;
                        continue;
                    }
                    Gas other=s.ambient;
                    if (j!=exterior) other=before[j];
                    const Gas l=side ? g : other, r=side ? other : g;
                    const float u=l.q[axis]*l.inv, v=r.q[axis]*r.inv;
                    const float wave=max(abs(u)+l.sound,abs(v)+r.sound);
                    float4 f=l.q*u+r.q*v+wave*(l.q-r.q);
                    f[axis]+=(l.p-p0)+(r.p-p0);
                    float e=(l.energy+s.ambientEnergy+l.p)*u
                           +(r.energy+s.ambientEnergy+r.p)*v+wave*(l.energy-r.energy);
                    if (s.velocityCorrection>0) {
                        // Like Domain::flux, reduce only acoustic diffusion of
                        // velocity jumps. Keep mass and wall pressure intact.
                        const float3 a=l.q.xyz*l.inv, b=r.q.xyz*r.inv;
                        const float3 dm=(a-b)*(0.5f*(l.q.w+r.q.w)*wave*s.velocityCorrection);
                        f.xyz-=dm;
                        e-=0.5f*dot(a+b,dm);
                    }
                    dq-=weight*f;
                    de-=weight*e;
                    if (j==exterior) escaped+=weight*f.w;
                }
            }
        }

        const float ratio=coarse ? s.ratio/8.f : s.ratio;
        dq*=ratio;
        de*=ratio;
        if (links[i].inlet) {
            if (s.mass>=0) {
                dq.w+=s.mass;
                dq[axial]+=s.momentum;
                de+=s.energy;
            } else {
                dq+=g.q*s.mass;
                de+=(g.energy+s.ambientEnergy)*s.energy;
            }
        }
        Gas next;
        // Keep sub-ULP density changes with each candidate field. A rejected
        // speculative pass must not mutate the accepted field's remainder.
        dq.w+=densityTail[i];
        next.q=g.q+dq;
        const float added=next.q.w-g.q.w;
        nextTail[i]=(g.q.w-(next.q.w-added))+(dq.w-added);
        next.energy=g.energy+de;
        next.inv=1.f/next.q.w;
        const float3 v=next.q.xyz*next.inv;
        next.p=p0+(s.gamma-1.f)*(next.energy-0.5f*dot(v,next.q.xyz));
        next.sound=sqrt(s.gamma*next.p*next.inv);
        after[i]=next;
        if (coarse) {
            for (uint c=1;c<8;++c) {
                const uint child=i+(c&1)+((c>>1)&1)*grid.y+(c>>2)*grid.z;
                after[child]=next;
                nextTail[child]=nextTail[i];
            }
        }
        speed2=dot(v,v);
        deviation=abs(next.p-p0);
        transverse=abs(v.xy)+next.sound;
        maxWave=abs(v.z)+next.sound;
        if (!(next.q.w>0 && next.p>0 && isfinite(next.q.w) && isfinite(next.p)
              && isfinite(maxWave) && isfinite(speed2))) maxWave=INFINITY;
    }
    const float4 result=float4(simd_max(maxWave),simd_max(speed2),
                               simd_max(deviation),simd_sum(escaped));
    const float2 sideWaves=simd_max(transverse);
    if (!lane) stats[index/lanes]=Reduction{result,sideWaves};
}

kernel void transport(device const Gas *before [[buffer(0)]],
                      device Gas *after [[buffer(1)]],
                      device const Links *links [[buffer(2)]],
                      device const float *wallSpeed [[buffer(3)]],
                      device float *wallLoad [[buffer(4)]],
                      device Reduction *stats [[buffer(5)]],
                      constant Step &s [[buffer(6)]],
                      device const float *densityTail [[buffer(10)]],
                      device float *nextTail [[buffer(13)]],
                      uint i [[thread_position_in_grid]],
                      uint lane [[thread_index_in_simdgroup]],
                      uint lanes [[threads_per_simdgroup]]) {
    updateGas<false>(before,after,links,wallSpeed,wallLoad,stats,s,densityTail,nextTail,
                     nullptr,uint3(0),i,lane,lanes);
}

kernel void adaptiveTransport(device const Gas *before [[buffer(0)]],
                      device Gas *after [[buffer(1)]],
                      device const Links *links [[buffer(2)]],
                      device const float *wallSpeed [[buffer(3)]],
                      device float *wallLoad [[buffer(4)]],
                      device Reduction *stats [[buffer(5)]],
                      constant Step &s [[buffer(6)]],
                      device const float *densityTail [[buffer(10)]],
                      device float *nextTail [[buffer(13)]],
                      device const uint2 *leaves [[buffer(11)]],
                      constant uint3 &grid [[buffer(12)]],
                      uint i [[thread_position_in_grid]],
                      uint lane [[thread_index_in_simdgroup]],
                      uint lanes [[threads_per_simdgroup]]) {
    updateGas<true>(before,after,links,wallSpeed,wallLoad,stats,s,densityTail,nextTail,
                    leaves,grid,i,lane,lanes);
}
)MSL"
