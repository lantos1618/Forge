#include <metal_stdlib>
using namespace metal;

constant float cflAdaptive = 0.80f;
constant float cflBase = 0.95f;
constant float airGammaMinusOne = 0.4f;
constant float gasConstantNitrogen = 296.8f;
constant float gasConstantDifference = 36.96f;
constant float gasConstantHelium = 2077.1f;
constant float mirrorFactor = 2.f;
enum FailureCode : uint { WaveLimit = 1u, InvalidState = 2u };

// Buffer indices used by the original gas dispatch.
enum GasSlot : uint {
    GasSource = 0, GasDestination = 1, GasWalls = 2, GasGates = 3, GasParameters = 4,
    GasFaces = 5, GasOutside = 6, GasAmbient = 7, GasMesh = 8, GasVolume = 9, GasStatus = 10, GasIndices = 11, GasPorts = 12
};
constant uint cellIndexBits = 20u, cellIndexMask = (1u << cellIndexBits) - 1u;
constant uint failurePassShift = 24u, failureReasonShift = 20u;
constant uint tileSideMask = 15u, finalTilePass = 1u << 24u;
enum FineFace : uint { LeftFace=1u, RightFace=2u, UpperFace=4u, LowerFace=8u };
constant uint wideGridThreshold = 512u;
constant float diatomicCv = 2.5f, airGamma = 1.4f;
constant float quietCellCfl = .85f, quietCellWaveFactor = .56f;
constant float spongeStrength = .045f;
constant float fractionTolerance = .0001f, mixtureTolerance = .0002f;

// SI units. q = density, x and y momentum density, total energy density.
// s = oxygen density, signed aperture flux, He density, density of tagged gas.
struct Cell { float4 q, s; };
struct Flux { float4 q; float3 species; };
struct State { float4 q; float3 Y; float p, a; float2 v; };
struct Params {
    uint nx, ny; float dt_dx; uint pad;
    uint pass; float fraction; uint coupledCount; uint tiles;
};

// First rejected numerical pass, cause and cell index. Never transport
// diagnostic flags as species or let the moving boundary consume a bad step.
inline void rejectStep(device atomic_uint* status, constant Params& p, uint i, uint reason) {
    atomic_fetch_min_explicit(status,(p.pass<<failurePassShift)|(reason<<failureReasonShift)|i,memory_order_relaxed);
}

inline State primitive(Cell c) {
    float2 v = c.q.yz / c.q.x;
    float gm1=airGammaMinusOne;
    if (c.s.z > 0.f) {
        float he=c.s.z/c.q.x;
        float R=gasConstantNitrogen-gasConstantDifference*c.s.x/c.q.x+(gasConstantHelium-gasConstantNitrogen)*he;
        if (he>0.f) gm1=R/(diatomicCv*R-gasConstantHelium*he);
    }
    float p = gm1 * (c.q.w - 0.5f * dot(c.q.yz,v));
    return {c.q, c.s.xzw / c.q.x, p, sqrt((1.f+gm1)*p / c.q.x), v};
}

inline float4 physical(State u, float2 n, float un) {
    return un * u.q + u.p * float4(0.0f, n, un);
}

// HLLC with bounding acoustic speeds. Always order states left-to-right or
// top-to-bottom, even for the cell subtracting the opposite flux.
inline Flux riemann(State l, State r, float2 n) {
    float ul = dot(l.v,n), ur = dot(r.v,n);
    // A stationary contact has exactly zero mass and energy flux. Forming
    // star density as (rho * wave) / wave can add a spurious one-ulp leak.
    if (ul == 0.f && ur == 0.f && l.p == r.p) return {float4(0.f,l.p*n,0.f),float3(0.f)};
    float sl = min(ul - l.a, ur - r.a);
    float sr = max(ul + l.a, ur + r.a);
    if (sl >= 0) return {physical(l,n,ul), l.q.x*ul*l.Y};
    if (sr <= 0) return {physical(r,n,ur), r.q.x*ur*r.Y};
    float dl = l.q.x*(sl-ul), dr = r.q.x*(sr-ur);
    float sm = (r.p-l.p + ul*dl - ur*dr)/(dl-dr);
    State u = sm >= 0 ? l : r;
    float un = sm >= 0 ? ul : ur;
    float speed = sm >= 0 ? sl : sr;
    float d = sm >= 0 ? dl : dr;
    float rs = d/(speed-sm);
    float es = rs*(u.q.w/u.q.x + (sm-un)*(sm + u.p/d));
    float4 qs = float4(rs,rs*(u.v+(sm-un)*n),es);
    float4 f = physical(u,n,un) + speed*(qs-u.q);
    return {f, f.x*u.Y};
}

inline Flux face(State here, device const Cell* cells, device const uchar* solid,
                 int neighbor, bool edge, float2 n, bool plus, float fraction, bool ambient, float4 env, float wallSpeed=0.f) {
    // Normal pressure from the mirrored state. Force exact zero mass and heat
    // transfer across the solid part of every face.
    // Most faces have neither a wall nor a gate. Skip all reflected-state work.
    if (!edge && fraction >= 1.f && !solid[neighbor]) {
        State other = primitive(cells[neighbor]);
        return plus ? riemann(here,other,n) : riemann(other,here,n);
    }
    float un = (dot(here.v,n)-wallSpeed)*(plus ? 1.f : -1.f);
    float pw = here.p + here.q.x*un*(here.a + abs(un) + un);
    float4 wall = float4(0.f, pw*n, 0.f);
    if (edge && ambient) {
        // Exterior reservoir at rest. Riemann boundary allows inflow and outflow.
        float rho = env.x/((gasConstantNitrogen-gasConstantDifference*env.z)*env.y);
        Cell air={float4(rho,0,0,env.x/airGammaMinusOne),float4(rho*env.z,0,0,0)};
        State other=primitive(air);
        return plus ? riemann(here,other,n) : riemann(other,here,n);
    }
    if (edge || fraction <= 0 || solid[neighbor]) return {wall,float3(0.f)};
    State other = primitive(cells[neighbor]);
    Flux f = plus ? riemann(here,other,n) : riemann(other,here,n);
    return {mix(wall,f.q,fraction), fraction*f.species};
}

// A partially lifted edge leaves a narrow passage above the final
// solid run. Its two gas cells share one ordered HLLC flux. Only the
// remaining rubber fraction transmits pressure to the moving body.
inline Flux lipFlux(Flux wall, State nearGas, device const Cell* src,
                    int neighbor, bool plus, float2 tip) {
    if (tip.y <= 0.f) return wall;
    int peer = neighbor + (plus ? int(tip.x) : -int(tip.x));
    State farGas = primitive(src[peer]);
    float2 axis(1.f, 0.f);
    Flux openFlux = plus ? riemann(nearGas,farGas,axis) : riemann(farGas,nearGas,axis);
    return {mix(wall.q,openFlux.q,tip.y), openFlux.species*tip.y};
}

// At a tank neck the deep side has a smaller open fraction.
// Keep the shared mass/energy/species flux and reflect pressure on the ledge.
inline Flux neckFlux(Flux f, State gas, float2 normal, bool plus, float fraction) {
    float u=dot(gas.v,normal)*(plus ? 1.f : -1.f);
    float pw=gas.p+gas.q.x*u*(gas.a+abs(u)+u);
    return {mix(float4(0.f,pw*normal,0.f),f.q,fraction),fraction*f.species};
}

inline float coverage(uchar id, float row, constant float2* gates) {
    if (id==0) return 1.f;
    if (id==1) return 0.f;
    float2 g = gates[id-2];
    return max(0.f,min(row+1.f,g.x+g.y)-max(row,g.x-g.y));
}

// In volume cells s.y stores Z momentum density.
inline State state3(Cell a){
    a.q.w -= .5f*a.s.y*a.s.y/a.q.x;
    return primitive(a);
}
inline Cell flux3(Cell a, Cell b, float3 n){
    State l=state3(a), r=state3(b);
    float u=dot(float3(l.v,a.s.y/a.q.x),n), v=dot(float3(r.v,b.s.y/b.q.x),n);
    float speed=max(abs(u)+l.a,abs(v)+r.a);
    float4 q=(u*a.q+v*b.q)-speed*(b.q-a.q);
    q.yz+=(l.p+r.p)*n.xy;
    q.w+=u*l.p+v*r.p;
    float4 s=(u*a.s+v*b.s)-speed*(b.s-a.s);
    s.y+=(l.p+r.p)*n.z;
    return {.5f*q,.5f*s};
}
// Coordinates in the Cartesian patch. Z=0 shares the displayed XY plane.
// Symmetry across Z=0 reverses normal momentum and preserves energy.
inline bool inBlock(uint x,uint y,uint4 g,uint4 t){
    uint row=y-g.z;
    return x-g.x<g.y && row<g.w && (t.w || row<g.w/2-t.y || row>=g.w/2+t.y);
}
inline uint voxel(uint x,uint y,uint k,constant Params& p,uint4 g){
    return k ? p.nx*p.ny+((k-1)*g.w+y-g.z)*g.y+x-g.x : y*p.nx+x;
}
inline Cell planar(Cell a){a.s.y=0; return a;}
inline Cell mirror3(Cell a){a.s.y=-a.s.y;return a;}
inline Cell slip3(float pressure,float3 n){
    return {float4(0,pressure*n.xy,0),float4(0,pressure*n.z,0,0)};
}
inline Cell interface3(Cell c,Cell other,float3 n,bool plus,float f,Cell wall){
    Cell h=plus ? flux3(c,other,n) : flux3(other,c,n);
    return {mix(wall.q,h.q,f),mix(wall.s,h.s,f)};
}
// Rotate a planar radial velocity into the local YZ basis. Its magnitude
// and the total energy are unchanged. The inverse rotation below returns
// the radial component of momentum flux to the section.
inline Cell lifted(Cell c, float4 link){
    float transverse=c.q.z;
    c.q.z=transverse*link.z;
    c.s.y=transverse*link.w;
    return c;
}
inline Flux projected(Cell outside, uint edge,float2 n,bool plus,device const Cell* src,
                      device const float4* ports){
    outside=planar(outside);
    Cell wall=slip3(primitive(outside).p,float3(n,0));
    Cell sum=wall;
    uint2 range=uint2(ports[edge].xy);
    for(uint j=range.x;j<range.y;j++){
        float4 link=ports[j];
        Cell c=src[uint(link.x)];
        Cell p=lifted(outside,link);
        Cell h=plus ? flux3(p,c,float3(n,0)) : flux3(c,p,float3(n,0));
        h.q.z=dot(float2(h.q.z,h.s.y),link.zw);
        sum.q+=link.y*(h.q-wall.q);
        sum.s+=link.y*h.s;
    }
    return {sum.q,sum.s.xzw};
}

inline void volumeStep(uint i,uint x,uint y,uint k,device const Cell* src,device Cell* dst,
                    device const uchar* solid,device const float4* ports,constant Params& p,
                    uint4 g,uint4 t,constant float4& env,device atomic_uint* status) {
    if(solid[i]){dst[i]=src[i];return;}
    Cell c=src[i];
    State s=state3(c);
    float4 q=c.q, v=c.s;
    for(uint axis=0;axis<3;axis++){
        float3 n=float3(axis==0,axis==1,axis==2);
        Cell wall=slip3(s.p,n);
        Cell f[2];
        for(uint side=0;side<2;side++){
            bool plus=side==1;
            uint delta=plus?1u:~0u;
            uint X=x+(axis==0?delta:0), Y=y+(axis==1?delta:0);
            bool reflect=axis==2&&!k&&!plus;
            uint K=reflect ? 1 : k+(axis==2?delta:0);
            Cell h=wall;
            if(X-g.x<g.y && Y-g.z<g.w && K<=t.x){
                if(K || inBlock(X,Y,g,t)){
                    uint j=voxel(X,Y,K,p,g);
                    if(!solid[j]){
                        Cell other=src[j];
                        if(reflect)other=mirror3(other);
                        h=plus ? flux3(c,other,n) : flux3(other,c,n);
                    }
                }
            }else if(t.w){
                float rho=env.x/((gasConstantNitrogen-gasConstantDifference*env.z)*env.y);
                Cell air={float4(rho,0,0,env.x/airGammaMinusOne),float4(rho*env.z,0,0,0)};
                h=plus ? flux3(c,air,n) : flux3(air,c,n);
            }else if(axis<2){
                uint size=2*(g.w+g.y);
                uint edge=axis==0 ? (plus ? g.w : 0)+y-g.z : 2*g.w+(plus ? g.y : 0)+x-g.x;
                float4 link=ports[(k+1)*size+edge];
                if(link.y>0 && !solid[uint(link.x)]){
                    Cell outside=lifted(src[uint(link.x)],link);
                    h=interface3(c,outside,n,plus,link.y,wall);
                }
            }
            f[side]=h;
        }
        q+=p.dt_dx*(f[0].q-f[1].q);
        v+=p.dt_dx*(f[0].s-f[1].s);
    }
    if(!k)v.y=0;
    float cfl=p.dt_dx*(abs(s.v.x)+abs(s.v.y)+abs(c.s.y/c.q.x)+3*s.a);
    float limit=p.fraction>1.f ? cflAdaptive : cflBase;
    if(!(cfl<=limit) || !(q.x>0 && 2*q.w*q.x>dot(q.yz,q.yz)+v.y*v.y)
        || !all(isfinite(q)) || !all(isfinite(v))){
        rejectStep(status,p,i,cfl>limit ? WaveLimit : InvalidState);dst[i]=c;return;
    }
    v.z=max(0.f,v.z);
    dst[i]={q,v};
}
// All planar stencils share the conservative update, rejection checks and
// boundary relaxation. Both dispatches finish before the next pass starts.
inline void integratePlanar(Cell current, State c, Flux a, Flux b, Flux d, Flux e,
                            float ratio, bool absorb, float edgeDistance, bool trackFlux, uint i,
                            device Cell* dst, constant Params& p, float4 env, device atomic_uint* status) {
    float4 q = c.q + ratio*((a.q-b.q)+(d.q-e.q));
    float3 species = current.s.xzw + ratio*((a.species-b.species)+(d.species-e.species));
    // Relax only the ambient region, leaving internal reservoirs untouched.
    if(absorb){
        float ramp=1.f-edgeDistance/env.w, weight=spongeStrength*ramp*ramp;
        if(p.fraction!=1.f) weight=1.f-pow(1.f-weight,p.fraction);
        float rho=env.x/((gasConstantNitrogen-gasConstantDifference*env.z)*env.y);
        q=mix(q,float4(rho,0,0,env.x/airGammaMinusOne),weight);
        species=mix(species,float3(rho*env.z,0.f,0.f),weight);
    }
    float cfl = ratio*(abs(c.v.x)+abs(c.v.y)+2*c.a);
    float limit=p.fraction>1.f ? cflAdaptive : cflBase;
    if (!(cfl<=limit) || !(q.x>0 && q.w*q.x>0.5f*dot(q.yz,q.yz))
        || !all(isfinite(q)) || !all(isfinite(species))) {
        rejectStep(status,p,i,cfl>limit ? WaveLimit : InvalidState);
        dst[i]=current;
        return;
    }
    dst[i] = {q,float4(species.x,trackFlux ? b.q.x : 0.f,max(0.f,species.y),species.z)};
}

// Exact rest stencil only. Any change in momentum, density, energy or
// helium in the five cells immediately resumes the normal face solve.
inline bool stationaryAir(Cell c, device const Cell* src, uint i, uint w, float ratio) {
    return c.q.x>0 && c.q.w>0 && c.q.y==0 && c.q.z==0 && c.s.z==0 &&
        all(src[i-1].q==c.q) && all(src[i+1].q==c.q) &&
        all(src[i-w].q==c.q) && all(src[i+w].q==c.q) &&
        src[i-1].s.z==0 && src[i+1].s.z==0 && src[i-w].s.z==0 && src[i+w].s.z==0 &&
        ratio*2.f*sqrt(quietCellWaveFactor*c.q.w/c.q.x)<cflAdaptive;
}

// Full-depth, unobstructed faces. No gate, wall, mesh, neck or projection
// branches are needed in this kernel. Keep the ordered HLLC solve identical.
kernel void advanceRegular(device const Cell* src [[buffer(GasSource)]],
                           device Cell* dst [[buffer(GasDestination)]],
                           constant Params& p [[buffer(GasParameters)]],
                           constant float4& env [[buffer(GasAmbient)]],
                           device atomic_uint* status [[buffer(GasStatus)]],
                           device const uint* indices [[buffer(GasIndices)]],
                           uint tid [[thread_position_in_grid]]) {
    uint key=indices[p.coupledCount+tid], i=key&cellIndexMask, w=p.nx;
    uint distance=key>>cellIndexBits;
    Cell current=src[i];
    if (distance==0 && stationaryAir(current,src,i,w,p.dt_dx)) {
        current.s.y=0;
        dst[i]=current;
        return;
    }
    State c=primitive(current);
    float2 x(1,0), y(0,1);
    Flux a=riemann(primitive(src[i-1]),c,x);
    Flux b=riemann(c,primitive(src[i+1]),x);
    Flux d=riemann(primitive(src[i-w]),c,y);
    Flux e=riemann(c,primitive(src[i+w]),y);
    integratePlanar(current,c,a,b,d,e,p.dt_dx,distance!=0,float(distance),true,i,dst,p,env,status);
}

// Each tile advances a single finite volume. A fine neighbour sees the same
// ordered flux as the corresponding subface here, including advected species.
inline Flux tileFace(State c, device const Cell* src, int base, int delta, int stride,
                     int n, float2 normal, bool plus, bool refined) {
    if (!refined) {
        State peer = primitive(src[base + (plus ? n : -n) * delta]);
        return plus ? riemann(c,peer,normal) : riemann(peer,c,normal);
    }
    int first = base + (plus ? n : -1) * delta;
    Flux sum = {float4(0.f), float3(0.f)};
    for (int k=0; k<n; ++k) {
        State peer = primitive(src[first+k*stride]);
        Flux f = plus ? riemann(c,peer,normal) : riemann(peer,c,normal);
        sum.q += f.q;
        sum.species += f.species;
    }
    return {sum.q / float(n), sum.species / float(n)};
}

kernel void advanceAirTiles(device const Cell* src [[buffer(GasSource)]],
                            device Cell* dst [[buffer(GasDestination)]],
                            constant Params& p [[buffer(GasParameters)]],
                            constant float4& env [[buffer(GasAmbient)]],
                            device atomic_uint* status [[buffer(GasStatus)]],
                            device const uint* indices [[buffer(GasIndices)]],
                            uint tid [[thread_position_in_grid]]) {
    uint key=indices[(p.tiles & cellIndexMask)+tid];
    uint sides=key >> cellIndexBits;
    int n=int((p.tiles >> cellIndexBits) & tileSideMask);
    int base=int(key & cellIndexMask), w=int(p.nx);
    Cell current=src[base];
    State c=primitive(current);
    float2 x(1,0), y(0,1);
    Flux a=tileFace(c,src,base,1,w,n,x,false,(sides & LeftFace)!=0);
    Flux b=tileFace(c,src,base,1,w,n,x,true,(sides & RightFace)!=0);
    Flux d=tileFace(c,src,base,w,1,n,y,false,(sides & UpperFace)!=0);
    Flux e=tileFace(c,src,base,w,1,n,y,true,(sides & LowerFace)!=0);
    int col=base%w, row=base/w;
    float distance=float(min(min(col,w-col-n),min(row,int(p.ny)-row-n)))+0.5f*float(n-1);
    integratePlanar(current,c,a,b,d,e,p.dt_dx/float(n),distance<env.w,distance,true,base,dst,p,env,status);
    // Coarse neighbours read only the representative. Update boundary tiles
    // on every pass and materialise the full field before returning to the host.
    if (sides || (p.tiles & finalTilePass)) {
        Cell value=dst[base];
        for (int j=0; j<n; ++j) {
            for (int i=(j==0 ? 1 : 0); i<n; ++i) dst[base+j*w+i]=value;
        }
    }
}

kernel void advance(device const Cell* src [[buffer(GasSource)]],
                    device Cell* dst [[buffer(GasDestination)]],
                    device const uchar* solid [[buffer(GasWalls)]],
                    device const uchar* exterior [[buffer(GasOutside)]],
                    device const uchar* faces [[buffer(GasFaces)]],
                    constant float2* gate [[buffer(GasGates)]],
                    constant Params& p [[buffer(GasParameters)]],
                    constant float4& env [[buffer(GasAmbient)]],
                    device float4* mesh [[buffer(GasMesh)]],
                    constant uint4* ring [[buffer(GasVolume)]],
                    device atomic_uint* status [[buffer(GasStatus)]],
                    device const uint* indices [[buffer(GasIndices)]],
                    device const float4* ports [[buffer(GasPorts)]],
                    uint2 threadID [[thread_position_in_grid]]) {
    uint2 id=threadID;
    if(p.coupledCount){
        uint j=indices[threadID.x];
        id=uint2(j%p.nx,j/p.nx);
    }
    if (id.x >= p.nx) return;
    uint4 g=ring[0], t=ring[1];
    if(id.y>=p.ny || inBlock(id.x,id.y,g,t)){
        uint linear=id.y*p.nx+id.x;
        uint x=id.x,y=id.y,k=0;
        if(id.y>=p.ny){
            uint a=linear-p.nx*p.ny;
            if(a>=g.y*g.w*t.x)return;
            x=g.x+a%g.y; y=g.z+(a/g.y)%g.w; k=1+a/(g.y*g.w);
        }
        volumeStep(linear,x,y,k,src,dst,solid,ports,p,g,t,env,status);return;
    }
    int i = int(id.y*p.nx + id.x), w = int(p.nx);
    if (solid[i]) { dst[i] = src[i]; return; }
    // A rest stencil with identical pressure has zero HLLC mass, tracer
    // and energy flux. The two pressure forces on each axis cancel.
    // Exclude exterior edges and keep the same CFL and positivity checks.
    Cell current=src[i];
    float edgeDistance=float(min(min(id.x,p.nx-id.x-1),min(id.y,p.ny-id.y-1)));
    bool absorb=env.w>edgeDistance && exterior[i]==1;
    // Identical, stationary section gas, clear of moving surfaces and annular ports.
    if (p.nx>wideGridThreshold && p.pad && !absorb && id.x>0 && id.x+1<p.nx && id.y>0 && id.y+1<p.ny &&
        id.x+1-g.x>=g.y+2 && !solid[i-1] && !solid[i+1] && !solid[i-w] && !solid[i+w] &&
        stationaryAir(current,src,i,w,p.dt_dx)) {
        current.s.y=0;
        dst[i]=current;
        return;
    }
    if (!p.pad && !absorb && id.x>0 && id.x+1<p.nx && id.y>0 && id.y+1<p.ny &&
        current.q.y==0 && current.q.z==0 &&
        all(src[i-1].q.yzw==current.q.yzw) && all(src[i+1].q.yzw==current.q.yzw) &&
        all(src[i-w].q.yzw==current.q.yzw) && all(src[i+w].q.yzw==current.q.yzw)) {
        current.s.y=0;
        float speed=sqrt(airGamma*(airGammaMinusOne*current.q.w)/current.q.x);
        if(!(current.q.x>0 && current.q.w>0) || !(p.dt_dx*2.f*speed<=quietCellCfl)) rejectStep(status,p,i,speed>0 ? WaveLimit : InvalidState);
        dst[i]=current;
        return;
    }
    State c = primitive(current);
    uchar left = faces[i], right = id.x+1 < p.nx ? faces[i+1] : 1;
    float2 x(1,0), y(0,1);
    // x is relative gas volume. y and z accumulate the pressure impulses
    // on the two possible moving walls. Solid cells instead store the tip
    // run length and opening in y/z, with wall speed in w.
    bool L=p.pad && id.x>0 && solid[i-1]>1;
    bool R=p.pad && id.x+1<p.nx && solid[i+1]>1;
    Flux a = face(c,src,solid,i-1,id.x==0,x,false,coverage(left,id.y,gate),exterior[i]==1,env,L?mesh[i-1].w:0.f);
    Flux b = face(c,src,solid,i+1,id.x+1==p.nx,x,true,coverage(right,id.y,gate),exterior[i]==1,env,R?mesh[i+1].w:0.f);
    Flux d = face(c,src,solid,i-w,id.y==0,y,false,1.f,exterior[i]==1,env);
    Flux e = face(c,src,solid,i+w,id.y+1==p.ny,y,true,1.f,exterior[i]==1,env);
    if(g.y && !t.w && id.x+1-g.x < g.y+2 && id.y+1-g.z < g.w+2){
        if(id.x==g.x+g.y && inBlock(id.x-1,id.y,g,t)) a=projected(current,g.w+id.y-g.z,x,false,src,ports);
        if(id.x+1==g.x && inBlock(id.x+1,id.y,g,t)) b=projected(current,id.y-g.z,x,true,src,ports);
        if(id.y==g.z+g.w && id.x-g.x<g.y) d=projected(current,2*g.w+g.y+id.x-g.x,y,false,src,ports);
        if(id.y+1==g.z && id.x-g.x<g.y) e=projected(current,2*g.w+id.x-g.x,y,true,src,ports);
        // The inner radius is a wall on the XYZ side. Keep the same
        // impermeable boundary if the adjacent planar row is gas.
        if(id.x-g.x<g.y && id.y==g.z+g.w/2-t.y) d={float4(0,0,c.p,0),float3(0)};
        if(id.x-g.x<g.y && id.y+1==g.z+g.w/2+t.y) e={float4(0,0,c.p,0),float3(0)};
    }
    float ratio=p.pad ? p.dt_dx/mesh[i].x : p.dt_dx;
    // A volume extrusion scales BOTH the interior face areas and the
    // cell volume. Their ratio cancels except at the connection to a tube.
    if (p.pad && exterior[i]==2 && mesh[i].x>1.f) {
        float f=1.f/mesh[i].x;
        ratio=p.dt_dx;
        if(!solid[i-1] && exterior[i-1]!=2) a=neckFlux(a,c,x,false,f);
        if(!solid[i+1] && exterior[i+1]!=2) b=neckFlux(b,c,x,true,f);
        if(!solid[i-w] && exterior[i-w]!=2) d=neckFlux(d,c,y,false,f);
        if(!solid[i+w] && exterior[i+w]!=2) e=neckFlux(e,c,y,true,f);
    }
    if (L || R) {
        float2 prev=p.pad==1 ? float2(0.f) : mesh[i].yz;
        float2 lTip = L ? mesh[i-1].yz : float2(0.f);
        float2 rTip = R ? mesh[i+1].yz : float2(0.f);
        mesh[i].yz=prev+p.fraction*float2(L?a.q.y*(1.f-lTip.y):0.f,R?b.q.y*(1.f-rTip.y):0.f);
        if (lTip.y > 0.f) a = lipFlux(a,c,src,i-1,false,lTip);
        if (rTip.y > 0.f) b = lipFlux(b,c,src,i+1,true,rTip);
    }
    integratePlanar(current,c,a,b,d,e,ratio,absorb,edgeDistance,p.pad || right>1,i,dst,p,env,status);
}

// The screen's y axis points down. Positive physical curl is counterclockwise.
// Use one-sided differences next to solids, never sample across a valve seat.
kernel void curlField(device const Cell* cells [[buffer(0)]],
                      device const uchar* mask [[buffer(1)]],
                      device const uchar* faces [[buffer(2)]],
                      device float* out [[buffer(3)]],
                      constant float& invDx [[buffer(4)]],
                      uint2 id [[thread_position_in_grid]],
                      uint2 dim [[threads_per_grid]]) {
    int w=dim.x, i=id.y*w+id.x;
    if (mask[i]) {out[i]=0;return;}
    int l=id.x>0 && !mask[i-1] && !faces[i];
    int r=id.x+1<dim.x && !mask[i+1] && !faces[i+1];
    int u=id.y>0 && !mask[i-w];
    int d=id.y+1<dim.y && !mask[i+w];
    float4 above=cells[i-u*w].q, below=cells[i+d*w].q;
    float4 left=cells[i-l].q, right=cells[i+r].q;
    float du=(below.y/below.x-above.y/above.x)/float(max(1,u+d));
    float dv=(right.z/right.x-left.z/left.x)/float(max(1,l+r));
    out[i]=(du-dv)*invDx;
}

// Low-Mach isothermal D2Q9 in lattice units. One pull-stream and BGK
// collision per dispatch. Populations occupy the existing ping-pong buffers.
constant int2 direction9[9] = {{0,0},{1,0},{0,1},{-1,0},{0,-1},{1,1},{-1,1},{-1,-1},{1,-1}};
constant int reverse9[9] = {0,3,4,1,2,7,8,5,6};
inline bool obstacle(int2 p, uint mode) {
    int x=p.x-43,y=p.y-48;
    if(mode==1) return x<=0 && abs(y)>=7 && abs(y)<=10;
    if(mode==2) return x*x+y*y<=81;
    return x<=0 && y==0;
}
kernel void lattice(device const float* src [[buffer(0)]],device float* dst [[buffer(1)]],
                    constant uint4& options [[buffer(2)]], uint2 tid [[thread_position_in_grid]]) {
    int2 p=int2(tid);
    int w=224,h=96,n=w*h,i=p.y*w+p.x;
    uint mode=options.x;
    bool init=options.y==0,wall=obstacle(p,mode);
    float dy=float(p.y-48);
    float u=mode==1 ? (abs(dy)<7 ? .085f : .002f) : (mode==2 ? .069f : (dy<0 ? .081f : .018f));
    float2 vel=float2(u,0.f);
    if(init && mode==1 && p.x>43) vel.x=.002f;
    if(wall) vel=0.f;
    if(!wall && (mode!=1 || abs(dy)<7)) vel.y=.0013f*sin(.032f*float(options.y)+.045f*float(p.x));
    float f[9],rho=1.f,omega=1.f;
    if(!wall && !init && p.x>0 && p.y>0 && p.y<h-1) {
        rho=0.f; vel=0.f;
        for(int k=0;k<9;k++){
            int2 q=p-direction9[k];
            if(p.x==w-1)q=p-int2(1,0);
            f[k]=obstacle(q,mode) ? src[reverse9[k]*n+i] : src[k*n+q.y*w+q.x];
            rho+=f[k];
            vel+=float2(direction9[k])*f[k];
        }
        vel/=rho;
        omega=1.f/.524f;
        if(p.x==w-1)omega=0.f;
    } else {
        for(int k=0;k<9;k++) f[k]=0;
    }
    for(int k=0;k<9;k++){
        float wt=k==0 ? 4.f/9.f : (k<=4 ? 1.f/9.f : 1.f/36.f);
        float eu=dot(vel,float2(direction9[k]));
        float eq=wt*rho*(1.f+3.f*eu+4.5f*eu*eu-1.5f*dot(vel,vel));
        dst[k*n+i]=mix(f[k],eq,omega);
    }
}

// Large spatial grids. Only the final small set of partial sums is read by
// the host. The flow state is read after moving-wall remapping and refill.
// Eleven float4 rows per block, eight regions and three global rows.
inline float4 diagnosticReduce(float4 v, bool extrema) {
    if (extrema) return float4(simd_sum(v.x),simd_max(v.y),simd_max(v.z),0.f);
    return simd_sum(v);
}

kernel void measureBlocks(device const Cell *cells [[buffer(0)]],
                          device const uchar *solid [[buffer(1)]],
                          device const float4 *mesh [[buffer(2)]],
                          device const uchar *zones [[buffer(3)]],
                          device float4 *out [[buffer(4)]],
                          constant uint4 &dims [[buffer(5)]],
                          constant int4 &window [[buffer(6)]],
                          constant int4 &pitchHead [[buffer(7)]],
                          device const uchar *tags [[buffer(8)]],
                          uint i [[thread_position_in_grid]],
                          uint block [[threadgroup_position_in_grid]],
                          uint tid [[thread_index_in_threadgroup]],
                          uint lane [[thread_index_in_simdgroup]],
                          uint warp [[simdgroup_index_in_threadgroup]]) {
    // 128 threads, four 32-lane SIMD groups. Padded threads contribute zero.
    threadgroup float4 rows[44];
    uint region=255;
    float4 speeds=0.f, localGas=0.f, conserved=0.f, extrema=0.f;
    if (i<dims.x && !solid[i]) {
        Cell c=cells[i];
        float w=mesh[i].x, rho=c.q.x;
        float angular=i>=dims.y ? c.s.y : 0.f;
        float oxygen=c.s.x/rho, he=max(c.s.z,0.f)/rho, tag=c.s.w/rho;
        float R=gasConstantNitrogen-gasConstantDifference*oxygen+(gasConstantHelium-gasConstantNitrogen)*he;
        float gm=he>0.f ? R/(diatomicCv*R-gasConstantHelium*he) : airGammaMinusOne;
        float m2=c.q.y*c.q.y+c.q.z*c.q.z;
        float p=gm*(c.q.w-.5f*m2/rho)-.5f*gm*angular*angular/rho;
        region=zones[i];
        bool ok=region<dims.z && rho>0.f && w>0.f && isfinite(w)
            && all(isfinite(c.q)) && all(isfinite(c.s)) && c.s.z>=0.f
            && he+oxygen<=1.f+mixtureTolerance && oxygen>=-fractionTolerance && oxygen<=1.f+fractionTolerance
            && tag>=-fractionTolerance && tag<=1.f+fractionTolerance && p>0.f && isfinite(p);
        if (ok) {
            float T=p/(rho*R);
            float mach=sqrt((m2+angular*angular)/((1.f+gm)*rho*p));
            if(i<dims.y) {
                float speed=sqrt(m2)/rho;
                speeds.x=speed;
                if(tags[i]==2) speeds.y=speed;
                int x=int(i)%pitchHead.x, y=int(i)/pitchHead.x;
                if(x>=window.x && x<window.y && y>=window.z && y<window.w) {
                    if(x<pitchHead.y) {
                        speeds.z=speed;
                        if(pitchHead.z>=0) region=uint(pitchHead.z);
                    }
                    else speeds.w=speed;
                }
            }
            localGas=float4(p,rho,T,1.f)*w;
            conserved=float4(rho,c.q.w,c.s.x,c.s.z)*w;
            extrema=float4(c.s.w*w,mach,(!isfinite(T)||!isfinite(mach))?1.f:0.f,0.f);
        } else {
            extrema.z=1.f;
        }
    }
    for(uint k=0;k<dims.z;++k) {
        float4 sum=simd_sum(region==k ? localGas : float4(0.f));
        if(lane==0) rows[warp*11+k]=sum;
    }
    float4 integral=simd_sum(conserved);
    float4 flags=diagnosticReduce(extrema,true);
    float4 peaks=simd_max(speeds);
    if(lane==0) {
        rows[warp*11+8]=integral;
        rows[warp*11+9]=flags;
        rows[warp*11+10]=peaks;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid<dims.z || (tid>=8 && tid<=10)) {
        float4 a=rows[tid], b=rows[11+tid], c=rows[22+tid], d=rows[33+tid];
        float4 result=(a+b)+(c+d);
        if(tid==10) result=max(max(a,b),max(c,d));
        if(tid==9) result.yz=max(max(a.yz,b.yz),max(c.yz,d.yz));
        out[tid*dims.w+block]=result;
    }
}

// Reduce each row in independent stripes, then finish in Double on the host.
// A fixed order avoids atomic floating-point sums and nondeterministic replays.
kernel void measureStripes(device const float4 *blocks [[buffer(0)]],
                           device float4 *out [[buffer(1)]],
                           constant uint4 &dims [[buffer(2)]],
                           uint2 group [[threadgroup_position_in_grid]],
                           uint tid [[thread_index_in_threadgroup]],
                           uint lane [[thread_index_in_simdgroup]],
                           uint warp [[simdgroup_index_in_threadgroup]]) {
    threadgroup float4 sums[4];
    uint k=group.y;
    if(k>=dims.z && k<8) return;
    float4 v=0.f;
    uint j=group.x*256+tid;
    if(j<dims.w) v=blocks[k*dims.w+j];
    if(j+128<dims.w) {
        float4 other=blocks[k*dims.w+j+128];
        if(k==9) { v.x+=other.x; v.yz=max(v.yz,other.yz); }
        else if(k==10) v=max(v,other);
        else v+=other;
    }
    float4 sum=k==10 ? simd_max(v) : diagnosticReduce(v,k==9);
    if(lane==0) sums[warp]=sum;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if(tid==0) {
        float4 a=sums[0], b=sums[1], c=sums[2], d=sums[3];
        float4 result=(a+b)+(c+d);
        if(k==9) result.yz=max(max(a.yz,b.yz),max(c.yz,d.yz));
        if(k==10) result=max(max(a,b),max(c,d));
        out[group.x*11+k]=result;
    }
}
