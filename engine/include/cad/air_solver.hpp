#pragma once

#include "cad/air.hpp"
#include "cad/qev.hpp"
#include <algorithm>
#include <cmath>
#include <span>
#include <stdexcept>

namespace cad::air {

// Finite-volume compressible Euler in an orthonormal frame aligned with
// the exit. Each interior face has a single flux shared by both cells.
class Domain {
    friend class Metal;
    friend class Exhaust;
    friend class Manifold;
    static constexpr auto invalidGrid="Invalid air domain, spacing, orientation or bore";
    static constexpr auto invalidGas="Air left the positive density/pressure domain";
    static constexpr auto invalidMask="Air mask does not match grid";
    static constexpr auto invalidStep="Air step outside the acoustic stability range";
    static constexpr unsigned minWidth=7,maxWidth=63,minDepth=5,maxDepth=96;
    static constexpr unsigned dimensions=3, throatLayers=2, channels=5;
    static constexpr unsigned outletAxis=dimensions-1;
    static constexpr double airR=gasConstant, cfl=0.76, poleLimit=0.9;
    static constexpr double pressureTolerance=0.25, velocityTolerance=0.001; // Pa, m/s
    static constexpr double lowMachLimit=0.3;
    static constexpr double minStep=1.e-12, minWallRatio=0.01;
    static constexpr BodyId nozzle=fluid-1;
    struct Gas {
        double density{};
        Vec3 momentum{};
        double energy{};
        Gas& operator+=(Gas q) {
            density+=q.density; momentum+=q.momentum; energy+=q.energy; return *this;
        }
        Gas& operator-=(Gas q) {
            density-=q.density; momentum-=q.momentum; energy-=q.energy; return *this;
        }
        Gas operator*(double factor) const {
            return {density*factor,momentum*factor,energy*factor};
        }
    };
    struct Primitive {
        Vec3 velocity;
        double pressure, sound;
    };
    struct Outside { unsigned cell; int sign; unsigned copies=1; };
    // Only used by a fixed port with mirror symmetry. Momentum and
    // velocity transform as vectors under the grid's reflections.
    struct Image {
        unsigned src,dst;
        bool swap;
        int sx,sy;
        Vec3 reflect(Vec3 v) const {
            if (swap) std::swap(v.x,v.y);
            return {sx*v.x,sy*v.y,v.z};
        }
    };
public:
    // Solid interface at one side of a fluid cell. Signed normal is
    // outward from the cell. Wall loads accumulate until the rigid step.
    struct Wall {
        unsigned cell,axis;
        int sign;
        BodyId id;
        double velocity{}, impulse{};
    };
    std::vector<Wall> walls;
    State state;
private:
    const Grid grid;
    const double bore, gamma, area, volume;
    const unsigned plane, count;
    const std::array<unsigned,dimensions> stride;
    const Gas atmosphere;
    std::vector<Gas> gas, delta;
    std::vector<Primitive> primitive;
    std::vector<BodyId> previous;
    std::array<std::vector<unsigned>,dimensions> faces;
    std::array<std::vector<Outside>,dimensions> outside;
    std::vector<unsigned> ports, cells;
    std::vector<Image> halo;
    void mirror(const Image& m) {
        auto& q=gas[m.dst];
        auto& p=primitive[m.dst];
        q=gas[m.src];
        p=primitive[m.src];
        q.momentum=m.reflect(q.momentum);
        p.velocity=m.reflect(p.velocity);
    }
    unsigned portSize{};
    double speedBound{}, wallSpeed{};
    bool initialized{};

    // Each open face has the same area. A corner cell contributes once
    // per exposed face. Omit the plane behind the nozzle, including its
    // open edges normal to the outlet axis. Walls are absent from outside.
    template<class Pressure>
    double exteriorPressurePa(Pressure pressure) const {
        double gauge=0;
        unsigned facesSeen=0;
        for (unsigned a=0;a<dimensions;++a) for (const auto& face:outside[a]) {
            if (a==outletAxis && face.sign<0) continue;
            gauge+=(pressure(face.cell)-state.ambient)*face.copies;
            facesSeen+=face.copies;
        }
        return facesSeen ? gauge/facesSeen : 0.;
    }

    static Grid makeGrid(const Outlet& out,double bore) {
        const double length=norm(out.axis);
        if (out.width<minWidth || out.width>maxWidth || out.width%2==0 ||
            out.depth<minDepth || out.depth>maxDepth ||
            !(length>0 && std::isfinite(length) && std::isfinite(norm(out.origin))) ||
            !(out.spacing>0 && bore>=2*out.spacing && bore<=(out.width-2)*out.spacing && std::isfinite(bore)))
            throw std::invalid_argument(invalidGrid);
        const Vec3 z=out.axis/length;
        const auto pole=std::abs(z.y)<poleLimit ? Vec3{0,1,0} : Vec3{1,0,0};
        const auto x=cross(pole,z)/norm(cross(pole,z)), y=cross(z,x);
        const auto first=out.origin-((x+y)*(out.width/2)+z*(throatLayers-0.5))*out.spacing;
        return {out.width,out.depth,out.spacing,first,{x,y,z}};
    }

    bool inBore(unsigned i) const {
        const double mid=grid.width/2;
        const double x=i%grid.width-mid, y=i%plane/grid.width-mid;
        return (x*x+y*y)*area <= bore*bore/4;
    }

    // Preserve conserved quantities as a voxel changes ownership. Near a
    // moving boundary share its contents among adjacent surviving cells.
    // Newly uncovered cells borrow from those same neighbours. A fully
    // isolated voxel uses the open reservoir and records that exchange.
    void remap(const std::vector<BodyId>& solid) {
        for (unsigned i=0;i<count;++i) {
            const bool covered=solid[i]!=fluid;
            if (covered==(previous[i]!=fluid)) continue;
            unsigned n=0;
            std::array<unsigned,2*dimensions> adjacent{};
            for (unsigned a=0;a<dimensions;++a) {
                const auto step=stride[a], extent=a==2?grid.depth:grid.width;
                const auto coordinate=(i/step)%extent;
                auto add=[&](unsigned j) {
                    if (solid[j]==fluid && previous[j]==fluid) adjacent[n++]=j;
                };
                if (coordinate>0) add(i-step);
                if (coordinate+1<extent) add(i+step);
            }
            if (!n) {
                const auto next=covered ? Gas{} : atmosphere;
                state.boundaryMass+=(gas[i].density-next.density)*volume;
                gas[i]=next;
            } else if (covered) {
                const auto share=gas[i]*(1./n);
                for (unsigned k=0;k<n;++k) gas[adjacent[k]]+=share;
                gas[i]={};
            } else {
                for (unsigned k=0;k<n;++k) {
                    auto& donor=gas[adjacent[k]];
                    const auto share=donor*(1./(n+1));
                    donor-=share;
                    gas[i]+=share;
                }
            }
        }
    }

    // The uncut bore continues across the two inlet layers even when the
    // CAD housing is sectioned for inspection. All other walls come from CAD.
    void topology(const std::vector<BodyId>& solid,const std::vector<std::array<BodyId,3>>& blocked) {
        for (auto& f:faces) f.clear();
        for (auto& f:outside) f.clear();
        ports.clear();
        walls.clear();
        cells.clear();
        portSize=0;
        for (unsigned i=0;i<count;++i) {
            const bool inlet=i<plane && inBore(i);
            if (inlet) ++portSize;
            if (solid[i]!=fluid) continue;
            if (inlet) ports.push_back(i);
            cells.push_back(i);
            for (unsigned a=0;a<dimensions;++a) {
                const auto step=stride[a], extent=a==2?grid.depth:grid.width;
                const auto coordinate=(i/step)%extent;
                for (int sign:{-1,1}) {
                    if (sign>0 ? coordinate+1==extent : coordinate==0) {
                        if (inlet && a==2) walls.push_back({i,a,sign,nozzle});
                        else outside[a].push_back({i,sign});
                        continue;
                    }
                    const auto j=sign>0 ? i+step : i-step;
                    auto owner=solid[j]!=fluid ? solid[j] : blocked[std::min(i,j)][a];
                    if (a!=2 && i<throatLayers*plane && inBore(i)!=inBore(j))
                        owner=nozzle;
                    if (owner!=fluid) walls.push_back({i,a,sign,owner});
                    else if (sign>0) faces[a].push_back(i);
                }
            }
        }
        state.leafCells=cells.size();
        state.coarseCells=0;
    }

    // The regular outlet grid and compact pipe grid use the same Euler
    // state, face flux, slip wall and acoustic stability limit.
    static Primitive unpack(const Gas& q,double gamma) {
        const Vec3 v=q.momentum/q.density;
        const double p=(gamma-1)*(q.energy-0.5*dot(v,q.momentum));
        if (!(q.density>0 && p>0 && std::isfinite(p)))
            throw std::runtime_error(invalidGas);
        return {v,p,std::sqrt(gamma*p/q.density)};
    }
    Primitive unpack(const Gas& q) const { return unpack(q,gamma); }
    void refresh() {
        double wave=0,speed2=0,deviation=0;
        for (auto i:cells) {
            const auto p=primitive[i]=unpack(gas[i]);
            const auto v=p.velocity;
            const double fastest=std::max({std::abs(v.x),std::abs(v.y),std::abs(v.z)});
            wave=std::max(wave,fastest+p.sound);
            speed2=std::max(speed2,dot(v,v));
            deviation=std::max(deviation,std::abs(p.pressure-state.ambient));
        }
        state.peakSpeed=std::sqrt(speed2);
        state.active=deviation>pressureTolerance || state.peakSpeed>velocityTolerance;
        speedBound=std::max(wave,unpack(atmosphere).sound);
        for (auto& m:halo) mirror(m);
        state.outletPressure=port().pressure;
        state.peakPressure=std::max(state.peakPressure,state.outletPressure);
    }

    // On a slowly moving boundary the acoustic viscosity of Rusanov can
    // dominate the motion. Blend out only its velocity-jump term at low
    // Mach. Keep the acoustic mass, pressure and wall fluxes. Revert to
    // full Rusanov as soon as a compressible jet crosses the grid.
    double velocityCorrection() const {
        if (wallSpeed<velocityTolerance) return 0;
        const double limit=lowMachLimit*unpack(atmosphere).sound;
        return std::max(0.,1.-std::max(state.peakSpeed,wallSpeed)/limit);
    }

    // Local Lax-Friedrichs (Rusanov) flux. Subtract the same uniform
    // reference pressure on every face for a well-balanced resting state.
    template<unsigned axis>
    static Gas flux(const Gas& l,const Gas& r,const Primitive& a,const Primitive& b,double correction,double ambient) {
        const double u=a.velocity[axis], v=b.velocity[axis];
        const double wave=std::max(std::abs(u)+a.sound,std::abs(v)+b.sound);
        const double dl=u+wave,dr=v-wave;
        Gas f{l.density*dl+r.density*dr,l.momentum*dl+r.momentum*dr,
              l.energy*dl+r.energy*dr+a.pressure*u+b.pressure*v};
        if (correction>0) {
            // [rho v] = mean(v) [rho] + mean(rho) [v]. The associated
            // kinetic-energy flux is mean(v) dot the momentum correction.
            const auto dm=(a.velocity-b.velocity)*(0.5*(l.density+r.density)*wave*correction);
            f.momentum-=dm;
            f.energy-=0.5*dot(a.velocity+b.velocity,dm);
        }
        f.momentum[axis]+=a.pressure+b.pressure-2*ambient;
        return f*0.5;
    }
    template<unsigned axis>
    void transport(double ratio,double correction) {
        const auto step=stride[axis];
        for (auto i:faces[axis]) {
            const auto j=i+step;
            const auto f=flux<axis>(gas[i],gas[j],primitive[i],primitive[j],correction,state.ambient)*ratio;
            delta[i]-=f;
            delta[j]+=f;
        }
        const auto ext=unpack(atmosphere);
        double exchange=0;
        for (const auto& f:outside[axis]) {
            const auto i=f.cell;
            const auto out=f.sign>0 ? flux<axis>(gas[i],atmosphere,primitive[i],ext,correction,state.ambient)
                                     : flux<axis>(atmosphere,gas[i],ext,primitive[i],correction,state.ambient);
            const auto amount=out*(ratio*f.sign);
            delta[i]-=amount;
            exchange+=amount.density*f.copies;
        }
        state.boundaryMass+=exchange*volume;
    }

    static double wallPressure(const Gas& gas,const Primitive& p,double normalVelocity) {
        const double impact=gas.density*normalVelocity*(p.sound+std::abs(normalVelocity)+normalVelocity);
        return std::max(minWallRatio*p.pressure,p.pressure+impact);
    }
    static double stableInterval(double spacing,double speed,double correction) {
        // The two linear acoustic modes see the mean of the pressure
        // and velocity diffusion coefficients. Respect that Euler CFL.
        const double courant=std::min(cfl,1.-0.5*correction);
        const double h=courant*spacing/(dimensions*speed);
        if (!(h>=minStep)) throw std::runtime_error(invalidStep);
        return h;
    }
    static void transfer(const qev::Flux& source,Vec3 axis,const std::vector<unsigned>& ports,double volume,
                         const std::vector<Gas>& gas,std::vector<Gas>& delta,
                         std::span<const double> cellCounts={}) {
        if (!source.mass && !source.energy) return;
        if (ports.empty()) throw std::runtime_error(invalidMask);
        double count=ports.size();
        if (!cellCounts.empty()) {
            count=0;
            for (auto i:ports) count+=cellCounts[i];
        }
        const auto inverse=1./(count*volume);
        if (source.mass>=0) {
            const Gas share{source.mass*inverse,axis*(source.momentum*inverse),source.energy*inverse};
            for (auto i:ports) delta[i]+=share;
        } else {
            // Reverse flow carries away local momentum. Remove mass by
            // density and enthalpy by local energy so cold cells stay valid.
            double mass=0,energy=0;
            for (auto i:ports) {
                const double size=cellCounts.empty() ? 1 : cellCounts[i];
                mass+=gas[i].density*size;
                energy+=gas[i].energy*size;
            }
            const double fraction=source.mass/(mass*volume);
            for (auto i:ports) {
                auto share=gas[i]*fraction;
                share.energy=gas[i].energy*(source.energy/(energy*volume));
                delta[i]+=share;
            }
        }
    }
public:
    Domain(const Outlet& out,double diameter,const chamber::Spec& spec)
        :grid(makeGrid(out,diameter)), bore(diameter),gamma(spec.gamma),
         area(grid.spacing*grid.spacing),volume(area*grid.spacing),
         plane(grid.width*grid.width),count(plane*grid.depth),stride{1,grid.width,plane},
         atmosphere{spec.backPressure/(airR*spec.temperature),{},spec.backPressure/(gamma-1)},
         gas(count,atmosphere),delta(count),primitive(count) {
        state.grid=grid;
        state.ambient=state.outletPressure=state.peakPressure=spec.backPressure;
        state.field.resize(channels*count);
        if (!(volume>0 && std::isfinite(volume))) throw std::invalid_argument(invalidGrid);
    }
    Vec3 world(Vec3 v) const {
        return grid.axes[0]*v.x + grid.axes[1]*v.y + grid.axes[2]*v.z;
    }
    Vec3 center(unsigned i) const {
        return grid.first+world({double(i%grid.width),double(i%plane/grid.width),double(i/plane)})*grid.spacing;
    }
    void geometry(const std::vector<BodyId>& solid,const std::vector<std::array<BodyId,3>>& blocked) {
        if (solid.size()!=count || blocked.size()!=count) throw std::runtime_error(invalidMask);
        if (initialized && solid!=previous) remap(solid);
        topology(solid,blocked);
        previous=solid;
        if (!initialized) {
            for (unsigned i=0;i<count;++i) if (solid[i]!=fluid) gas[i]={};
            state.initialMass=state.mass=cells.size()*volume*atmosphere.density;
            initialized=true;
        }
        refresh();
    }
    qev::Port port() const {
        if (ports.empty()) return {state.ambient, state.ambient/(airR*atmosphere.density),volume,0.};
        double pressure=0,density=0;
        for (auto i:ports) {
            pressure+=primitive[i].pressure;
            density+=gas[i].density;
        }
        return {pressure/ports.size(),pressure/(density*airR),volume*ports.size(),double(ports.size())/portSize};
    }
    // Gauge pressure on the sides and top, sampled without a field export.
    double exteriorPressurePa() const {
        return exteriorPressurePa([&](unsigned i) { return primitive[i].pressure; });
    }
    // A probe needs only one primitive. Avoid exporting the entire grid at audio rate.
    double pressureAt(unsigned index) const {
        if (!initialized || index>=count || previous[index]!=fluid) throw std::invalid_argument(invalidMask);
        return primitive[index].pressure;
    }
    void begin() {
        wallSpeed=0;
        for (auto& wall:walls) {
            wall.impulse=0;
            wallSpeed=std::max(wallSpeed,std::abs(wall.velocity));
        }
    }
    double stableStep() const {
        return stableInterval(grid.spacing,speedBound+wallSpeed,velocityCorrection());
    }
    bool needsTransport(const qev::Flux& source) const {
        // A quiescent field at rest is a fixed point. Never erase a small
        // source or renormalize the field to manufacture a quiet state.
        return state.active || source.mass || source.energy || wallSpeed>=velocityTolerance;
    }
    void advance(double h,const qev::Flux& source) {
        if (!needsTransport(source)) return;
        ++state.transportSteps;
        state.cellUpdates+=cells.size();
        state.uniformUpdates+=state.leafCells;
        const auto ratio=h/grid.spacing;
        if (halo.empty()) std::fill(delta.begin(),delta.end(),Gas{});
        else {
            for (auto i:cells) delta[i]={};
            for (auto& m:halo) delta[m.dst]={};
        }
        const auto correction=velocityCorrection();
        transport<0>(ratio,correction);
        transport<1>(ratio,correction);
        transport<2>(ratio,correction);
        for (auto& w:walls) {
            // Reflect the relative normal velocity. This is the same
            // Rusanov wall flux as an image cell at a stationary slip wall.
            const auto& p=primitive[w.cell];
            const double v=(p.velocity[w.axis]-w.velocity)*w.sign;
            const double pressure=wallPressure(gas[w.cell],p,v);
            const double load=(pressure-state.ambient)*w.sign;
            auto& change=delta[w.cell];
            change.momentum[w.axis]-=load*ratio;
            change.energy-=pressure*w.sign*w.velocity*ratio;
            w.impulse+=load*area*h;
        }
        transfer(source,{0,0,1},ports,volume,gas,delta);
        state.portMass+=source.mass;
        for (auto i:cells) gas[i]+=delta[i];
        refresh();
    }
    const State& snapshot() {
        double density=0;
        auto field=state.field.data();
        for (unsigned i=0;i<count;++i,field+=channels) {
            if (previous[i]!=fluid) {
                std::fill_n(field,channels,0.f);
                continue;
            }
            const auto& p=primitive[i];
            const Vec3 velocity=world(p.velocity);
            density+=gas[i].density;
            field[0]=float(p.pressure);
            field[1]=float(velocity.x);
            field[2]=float(velocity.y);
            field[3]=float(velocity.z);
            field[4]=float(gas[i].density);
        }
        state.mass=density*volume;
        return state;
    }
};
} // namespace cad::air
