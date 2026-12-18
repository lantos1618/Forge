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
struct Step {
    Gas ambient;
    float ambientEnergy, gamma, ratio, wallFloor;
    float mass, momentum, energy;
    uint count;
    float wallTime;
};

// Both members of a face evaluate it in the same orientation. A thread
// writes only its own cell, so there are no scatter races or float atomics.
kernel void transport(device const Gas *before [[buffer(0)]],
                      device Gas *after [[buffer(1)]],
                      device const Links *links [[buffer(2)]],
                      device const float *wallSpeed [[buffer(3)]],
                      device float *wallLoad [[buffer(4)]],
                      device float4 *stats [[buffer(5)]],
                      constant Step &s [[buffer(6)]],
                      device float *densityTail [[buffer(10)]],
                      uint i [[thread_position_in_grid]],
                      uint lane [[thread_index_in_simdgroup]],
                      uint lanes [[threads_per_simdgroup]]) {
    if (!s.count) return;
    float maxWave=0, speed2=0, deviation=0, escaped=0;
    if (i<s.count && links[i].fluid) {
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
                const int j=links[i].neighbor[2*axis+side];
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
                const float e=(l.energy+s.ambientEnergy+l.p)*u
                             +(r.energy+s.ambientEnergy+r.p)*v+wave*(l.energy-r.energy);
                dq-=sign*0.5f*f;
                de-=sign*0.5f*e;
                if (j==exterior) escaped+=sign*0.5f*f.w;
            }
        }

        dq*=s.ratio;
        de*=s.ratio;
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
        // Keep sub-ULP mass changes during long, low-speed tails of a jet.
        // A coupled pass owns one cell until the next ordered dispatch.
        // Speculative air-only passes must never mutate this history.
        if (s.wallTime>0) dq.w+=densityTail[i];
        next.q=g.q+dq;
        if (s.wallTime>0) {
            const float added=next.q.w-g.q.w;
            densityTail[i]=(g.q.w-(next.q.w-added))+(dq.w-added);
        }
        next.energy=g.energy+de;
        next.inv=1.f/next.q.w;
        const float3 v=next.q.xyz*next.inv;
        next.p=p0+(s.gamma-1.f)*(next.energy-0.5f*dot(v,next.q.xyz));
        next.sound=sqrt(s.gamma*next.p*next.inv);
        after[i]=next;
        speed2=dot(v,v);
        deviation=abs(next.p-p0);
        maxWave=max(abs(v.x),max(abs(v.y),abs(v.z)))+next.sound;
        if (!(next.q.w>0 && next.p>0 && isfinite(next.q.w) && isfinite(next.p)
              && isfinite(maxWave) && isfinite(speed2))) maxWave=INFINITY;
    }
    const float4 result=float4(simd_max(maxWave),simd_max(speed2),
                               simd_max(deviation),simd_sum(escaped));
    if (!lane) stats[i/lanes]=result;
}
)MSL"
