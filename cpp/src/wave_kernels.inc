// Embedded in the native addon. All physical constants come from the
// dimensionless WaveVolume benchmark through Parameters.
R"MSL(
#include <metal_stdlib>
using namespace metal;

struct Beam {
    float x,y,height,width,thickness,mass,stiffness,damping,rigid;
};
struct Parameters {
    uint nx,ny,count,reactive;
    float dx,courant,gamma,heat;
    float threshold,tau,limiter;
    Beam beam;
};
struct Clock {
    atomic_uint maximum;
    uint slot;
    float left,ratio,decay;
    float tip,speed,force,loss,oldTip,oldSpeed;
    uint invalid;
};
struct State {
    float rho;
    packed_float3 momentum;
    float energy,reagent;
};
struct Primitive { float rho; float3 v; float p,z; };
constant uint longitudinal=0, first=0, last=2;
constant uint sweepAxis [[function_constant(0)]];
constant bool coupled [[function_constant(1)]];
constant float roundoff=2.e-5f;

inline Primitive unpack(State q,constant Parameters& p) {
    float3 m=q.momentum;
    float3 v=m/q.rho;
    float pressure=(p.gamma-1.f)*(q.energy-0.5f*dot(m,v)-p.heat*q.reagent);
    return {q.rho,v,pressure,q.reagent/q.rho};
}
inline State pack(Primitive w,constant Parameters& p) {
    float e=w.p/(p.gamma-1.f)+w.rho*(0.5f*dot(w.v,w.v)+p.heat*w.z);
    return {w.rho,packed_float3(w.rho*w.v),e,w.rho*w.z};
}
inline void react(thread State& q,float decay,constant Parameters& p) {
    if (p.reactive && unpack(q,p).p>=p.threshold*q.rho) q.reagent*=decay;
}
inline float sound(Primitive w,constant Parameters& p) {
    return sqrt(p.gamma*w.p/w.rho);
}
inline void record(Primitive w,device Clock& clock,constant Parameters& p) {
    float3 u=abs(w.v);
    float speed=max(max(u.x,u.y),u.z)+sound(w,p);
    if (!(w.rho>0 && w.p>0 && isfinite(w.rho) && isfinite(speed)
          && w.z>=0 && w.z<=1.f)) speed=INFINITY;
    // Positive finite floats retain their ordering as unsigned integer
    // bits. One atomic per SIMD group is enough to advance the CFL clock.
    const uint groupSpeed=simd_max(as_type<uint>(speed));
    if (simd_is_first()) atomic_fetch_max_explicit(&clock.maximum,groupSpeed,memory_order_relaxed);
}
inline float2 sampleField(Primitive w) {
    return float2(w.p,saturate(1.f-w.z));
}
struct Cut { float left,right,phi; };
inline Cut section(uint row,float tip,constant Parameters& p) {
    const float y=(row%p.ny+0.5f)*p.dx,z=(row/p.ny+0.5f)*p.dx;
    constant Beam& b=p.beam;
    if (z>=b.height || y<b.y-b.width*0.5f || y>=b.y+b.width*0.5f) return {0,0,0};
    const float s=z/b.height,phi=s*s*(3.f-s)*0.5f;
    const float centre=b.x+tip*phi;
    return {(centre-b.thickness*0.5f)/p.dx,(centre+b.thickness*0.5f)/p.dx,phi};
}
inline float fluid(Cut c,float x) {
    return c.phi==0 ? 1.f : saturate(c.left-x)+saturate(x+1.f-c.right);
}
inline float aperture(Cut c,Cut other,float x) {
    if (c.phi==0) return fluid(other,x);
    if (other.phi==0) return fluid(c,x);
    return saturate(min(c.left,other.left)-x)+saturate(x+1.f-max(c.right,other.right));
}
inline float2 displayCell(Primitive w,uint i,float tip,constant Parameters& p) {
    if (p.beam.height>0 && fluid(section(i/p.nx,tip,p),i%p.nx)<=0.5f) return float2(0);
    return sampleField(w);
}
kernel void prepareWave(device const State *state [[buffer(0)]],
                        device Clock &clock [[buffer(1)]],
                        device float2 *fields [[buffer(2)]],
                        constant Parameters& p [[buffer(3)]],
                        uint i [[thread_position_in_grid]]) {
    Primitive w=unpack(state[clock.slot*p.count+i],p);
    record(w,clock,p);
    fields[i]=displayCell(w,i,clock.tip,p);
}
kernel void chooseInterval(device Clock& clock [[buffer(1)]],
                           constant Parameters& p [[buffer(3)]]) {
    clock.ratio=0;
    if (clock.left<=0 || clock.invalid) return;
    float speed=as_type<float>(atomic_load_explicit(&clock.maximum,memory_order_relaxed));
    if (!(speed>0 && isfinite(speed))) return;
    float dt=min(clock.left,p.dx*p.courant/speed);
    clock.left-=dt;
    clock.ratio=dt/p.dx;
    clock.decay=exp(-0.5f*dt/p.tau);
    clock.slot^=1u;
    atomic_store_explicit(&clock.maximum,0u,memory_order_relaxed);
}

template<typename T>
inline T limited(T l,T m,T r,float limiter) {
    T dl=m-l,dr=r-m;
    T magnitude=min(limiter*min(abs(dl),abs(dr)),0.5f*abs(r-l));
    return 0.25f*(sign(dl)+sign(dr))*magnitude;
}
struct Faces { Primitive minus,plus; };
inline Faces predict(Primitive l,Primitive m,Primitive r,uint axis,float ratio,constant Parameters& p) {
    const float dr=limited(l.rho,m.rho,r.rho,p.limiter),dp=limited(l.p,m.p,r.p,p.limiter);
    const float dz=limited(l.z,m.z,r.z,p.limiter);
    const float3 dv=limited(l.v,m.v,r.v,p.limiter);
    const float advect=ratio*m.v[axis],expand=ratio*dv[axis];
    const float rho=m.rho*(1.f-expand)-advect*dr;
    const float pressure=m.p*(1.f-p.gamma*expand)-advect*dp,z=m.z-advect*dz;
    if (rho<=abs(dr) || pressure<=abs(dp) || z<abs(dz) || z+abs(dz)>1.f) return {m,m};
    float3 v=m.v-dv*advect;
    v[axis]-=ratio*dp/m.rho;
    return {{rho-dr,v-dv,pressure-dp,z-dz},{rho+dr,v+dv,pressure+dp,z+dz}};
}
inline State flux(Primitive w,State q,uint axis) {
    const float u=w.v[axis];
    float3 m=float3(q.momentum)*u;
    m[axis]+=w.p;
    return {q.rho*u,packed_float3(m),(q.energy+w.p)*u,q.reagent*u};
}
inline State boundary(Primitive w,float side,uint axis,constant Parameters& p) {
    if (axis==longitudinal) return flux(w,pack(w,p),axis);
    float3 m=0;
    const float u=side*w.v[axis];
    m[axis]=w.p+w.rho*u*(sound(w,p)+abs(u)+u);
    return {0,packed_float3(m),0,0};
}
inline State face(Primitive l,Primitive r,uint axis,constant Parameters& p) {
    const float ul=l.v[axis],ur=r.v[axis];
    if (ul==0 && ur==0 && l.p==r.p) {
        float3 m=0;
        m[axis]=l.p;
        return {0,packed_float3(m),0,0};
    }
    const float cl=sound(l,p),cr=sound(r,p);
    const float left=min(ul-cl,ur-cr),right=max(ul+cl,ur+cr);
    if (left>=0) return flux(l,pack(l,p),axis);
    if (right<=0) return flux(r,pack(r,p),axis);
    const float dl=l.rho*(left-ul),dr=r.rho*(right-ur);
    const float contact=(r.p-l.p+dl*ul-dr*ur)/(dl-dr);
    const Primitive w=contact>=0 ? l : r;
    const float s=contact>=0 ? left : right,d=contact>=0 ? dl : dr;
    const auto q=pack(w,p);
    const float rho=d/(s-contact);
    const float e=q.energy/w.rho+(contact-w.v[axis])*(contact+w.p/d);
    float3 v=w.v;
    v[axis]=contact;
    const auto f=flux(w,q,axis);
    return {f.rho+(rho-q.rho)*s,packed_float3(float3(f.momentum)+(rho*v-float3(q.momentum))*s),
            f.energy+(rho*e-q.energy)*s,f.reagent+(rho*w.z-q.reagent)*s};
}

inline float traction(State q,float speed,float side,float decay,constant Parameters& p) {
    react(q,decay,p);
    const Primitive w=unpack(q,p);
    const float u=side*(w.v.x-speed);
    return max(0.f,w.p+w.rho*u*(sound(w,p)+abs(u)+u));
}
// A single group reduces pressure on the two immersed faces. The next
// gas sweep consumes the new motion directly, without a host round trip.
kernel void bendBeam(device const State* storage [[buffer(0)]],
                     device Clock& clock [[buffer(1)]],
                     constant Parameters& p [[buffer(3)]],
                     uint lane [[thread_position_in_threadgroup]],
                     uint size [[threads_per_threadgroup]]) {
    if (!clock.ratio) return;
    threadgroup float2 loads[128];
    float2 load=0;
    for (uint row=lane;row<p.ny*p.ny;row+=size) {
        const Cut c=section(row,clock.tip,p);
        if (c.phi==0) continue;
        device const State *line=storage+(clock.slot^1u)*p.count+row*p.nx;
        const float v=clock.speed*c.phi;
        const float pa=traction(line[uint(c.left)-1],v,1.f,clock.decay,p);
        const float pb=traction(line[uint(ceil(c.right))],v,-1.f,clock.decay,p);
        load+=(pa-pb)*float2(1.f,c.phi);
    }
    loads[lane]=load;
    for (uint s=size/2;s>0;s/=2) {
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (lane<s) loads[lane]+=loads[lane+s];
    }
    if (lane) return;
    constant Beam& b=p.beam;
    clock.force=loads[0].x*p.dx*p.dx;
    clock.oldTip=clock.tip;
    clock.oldSpeed=clock.speed;
    if (b.rigid) return;
    const float dt=clock.ratio*p.dx,h=dt*0.5f,c=2.f*b.damping*sqrt(b.mass*b.stiffness);
    const float mid=(b.mass*clock.speed+h*(loads[0].y*p.dx*p.dx-b.stiffness*clock.tip))/
                    (b.mass+h*(c+h*b.stiffness));
    const float tip=clock.tip+dt*mid;
    if (!(abs(dt*mid)<p.dx && b.x+tip-b.thickness*0.5f>=3.f*p.dx &&
          b.x+tip+b.thickness*0.5f<=4.f-3.f*p.dx)) {
        clock.invalid=1;
        clock.ratio=0;
        return;
    }
    clock.tip=tip;
    clock.speed=2.f*mid-clock.speed;
    clock.loss+=dt*c*mid*mid;
}
inline State addScaled(State a,State b,float scale) {
    return {a.rho+scale*b.rho,packed_float3(float3(a.momentum)+scale*float3(b.momentum)),
            a.energy+scale*b.energy,a.reagent+scale*b.reagent};
}
inline State blend(State wall,State gas,float area) {
    return addScaled(wall,addScaled(gas,wall,-1.f),area);
}
// In each affected row two merged control volumes follow the wall.
// Each starts at a full cell on the fluid side and ends at the surface.
// Crossing a cell boundary repartitions the same mass and energy.
kernel void moveStrips(device State* storage [[buffer(0)]],
                       device Clock& clock [[buffer(1)]],
                       constant Parameters& p [[buffer(3)]],
                       uint row [[thread_position_in_grid]]) {
    if (!clock.ratio) return;
    const Cut a=section(row,clock.oldTip,p),b=section(row,clock.tip,p);
    if (!a.phi) return;
    device const State *src=storage+(clock.slot^1u)*p.count+row*p.nx;
    device State *dst=storage+clock.slot*p.count+row*p.nx;
    const float v=a.phi*clock.oldSpeed,mid=a.phi*(clock.oldSpeed+clock.speed)*0.5f;
    for (int side=1;side>=-1;side-=2) {
        const float left=side>0 ? a.left : p.nx-a.right;
        const float right=side>0 ? b.left : p.nx-b.right;
        const int start=int(min(left,right))-1;
        const int index=side>0 ? start : int(p.nx)-1-start;
        const uint wallCell=side>0 ? uint(a.left)-1 : uint(ceil(a.right));
        const float pressure=traction(src[wallCell],v,side,clock.decay,p);
        const State wall={0,packed_float3(pressure,0,0),pressure*mid,0};
        State l=src[min(index,index-side)],r=src[max(index,index-side)];
        react(l,clock.decay,p); react(r,clock.decay,p);
        const State open=face(unpack(l,p),unpack(r,p),0,p);
        State sum=addScaled(State{},addScaled(open,wall,-1.f),side*clock.ratio);
        for (int j=start;j<left;++j) {
            State q=src[index+side*(j-start)];
            react(q,clock.decay,p);
            sum=addScaled(sum,q,min(1.f,left-j));
        }
        const State result=addScaled(State{},sum,1.f/(right-start));
        for (int j=start;j<right;++j) dst[index+side*(j-start)]=result;
    }
}

// Both cells adjacent to a face evaluate the same ordered HLLC problem.
// Gather the five-cell MUSCL stencil from the previous buffer only.
// Stage 0 and stage 2 include the two reaction half steps.
kernel void transportWave(device State *storage [[buffer(0)]],
                          device Clock& clock [[buffer(1)]],
                          device float2 *fields [[buffer(2)]],
                          constant Parameters& p [[buffer(3)]],
                          device float2 *ledger [[buffer(4)]],
                          constant uint& stage [[buffer(5)]],
                          uint i [[thread_position_in_grid]]) {
    const float ratio=clock.ratio;
    if (ratio==0) return;
    const uint axis=sweepAxis;
    const uint length=axis==0 ? p.nx : p.ny;
    const uint stride=axis==0 ? 1 : axis==1 ? p.nx : p.nx*p.ny;
    const uint x=i/stride%length;
    const uint slot=clock.slot^(stage&1u);
    device const State *src=storage+(slot^1u)*p.count;
    State m=src[i],l=src[i-stride*min(x,1u)],r=src[i+stride*min(length-1-x,1u)];
    State a=src[i-stride*min(x,2u)],b=src[i+stride*min(length-1-x,2u)];
    if (stage==first) {
        react(a,clock.decay,p); react(l,clock.decay,p); react(m,clock.decay,p);
        react(r,clock.decay,p); react(b,clock.decay,p);
    }
    Primitive wl=unpack(l,p),wm=unpack(m,p),wr=unpack(r,p);
    Faces own=(x==0 || x+1==length) ? Faces{wm,wm} : predict(wl,wm,wr,axis,ratio,p);
    Primitive left=x<=1 ? wl : predict(unpack(a,p),wl,wm,axis,ratio,p).plus;
    Primitive right=x+2>=length ? wr : predict(wm,wr,unpack(b,p),axis,ratio,p).minus;
    State in=x==0 ? boundary(wm,-1.f,axis,p) : face(left,own.minus,axis,p);
    State out=x+1==length ? boundary(wm,1.f,axis,p) : face(own.plus,right,axis,p);
    if (coupled && axis==longitudinal) {
        const Cut before=section(i/p.nx,clock.oldTip,p);
        if (before.phi) {
            const Cut after=section(i/p.nx,clock.tip,p);
            const uint start=uint(min(before.left,after.left))-1;
            const uint end=uint(ceil(max(before.right,after.right)))+1;
            if (x>=start && x<end) {
                storage[slot*p.count+i]=m; // Fluid strips are replaced by moveStrips.
                return;
            }
            if (x+1==start) out=face(wm,wr,axis,p);
            if (x==end) in=face(wl,wm,axis,p);
        }
    }
    if (coupled && axis!=longitudinal &&
        abs((i%p.nx+0.5f)*p.dx-p.beam.x)<=p.beam.thickness*0.5f+abs(clock.tip)+p.dx) {
        const float col=i%p.nx;
        const Cut c=section(i/p.nx,clock.tip,p);
        const float f=fluid(c,col);
        if (!f) { in=State{}; out=State{}; }
        else {
            if (x>0) {
                const float area=aperture(c,section((i-stride)/p.nx,clock.tip,p),col);
                in=blend(boundary(wm,-1.f,axis,p),face(wl,wm,axis,p),area/f);
            }
            if (x+1<length) {
                const float area=aperture(c,section((i+stride)/p.nx,clock.tip,p),col);
                out=blend(boundary(wm,1.f,axis,p),face(wm,wr,axis,p),area/f);
            }
        }
    }
    if (axis==longitudinal && (x==0 || x+1==length)) {
        const uint index=2*(i/p.nx)+(x!=0);
        const float2 amount=x==0 ? float2(in.rho,in.energy) : -float2(out.rho,out.energy);
        ledger[index]+=amount*ratio;
    }
    m.rho+=(in.rho-out.rho)*ratio;
    m.momentum=packed_float3(float3(m.momentum)+(float3(in.momentum)-float3(out.momentum))*ratio);
    m.energy+=(in.energy-out.energy)*ratio;
    m.reagent+=(in.reagent-out.reagent)*ratio;
    // Roundoff in separately advected densities must not introduce
    // negative mass fractions in an otherwise pure fluid.
    if (m.reagent>=-roundoff*m.rho && m.reagent<=m.rho*(1.f+roundoff))
        m.reagent=clamp(m.reagent,0.f,m.rho);
    if (stage==last) {
        react(m,clock.decay,p);
        const auto w=unpack(m,p);
        record(w,clock,p);
        if (clock.left<=0) fields[i]=displayCell(w,i,clock.tip,p);
    }
    storage[slot*p.count+i]=m;
}
)MSL"
