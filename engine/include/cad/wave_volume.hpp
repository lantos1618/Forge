#pragma once

#include "cad/math.hpp"
#include "cad/wave.hpp"
#include "cad/wave_beam.hpp"
#include <array>
#include <exception>
#include <span>
#if defined(__APPLE__) && !defined(FORGE_PORTABLE_CPU)
#include <dispatch/dispatch.h>
#endif

namespace cad::wave {

// A dimensionless 4 × 1 × 1 extension of the travelling-wave benchmark.
// The independent 1D reference and this solver share the equation of
// state, initial longitudinal profile and reaction law.
class WaveVolume {
    friend class MetalVolume;
    enum Axis : unsigned { X,Y,Z };
    static constexpr unsigned aspect=4, minCells=64, maxCells=320, channels=6;
    static constexpr unsigned fieldsPerCell=2, maxSubsteps=64;
    static constexpr double half=0.5, corrugation=0.1;
    static constexpr auto gamma=detail::gamma, heat=detail::heat;
    static constexpr auto invalidGrid="Expected 64–320 longitudinal cells in a multiple of four";
    static constexpr auto invalidState="Incompatible 3D wave checkpoint";
    static constexpr auto invalidStep="Wave time step too small";
    enum Header : unsigned { FrameIndex, Width, Reaction, Corrugated, NetMass, NetEnergy, HeaderSize };

    struct Cell {
        double rho{};
        Vec3 momentum{};
        double energy{}, reagent{};
        Cell operator+(Cell q) const {
            return {rho+q.rho,momentum+q.momentum,energy+q.energy,reagent+q.reagent};
        }
        Cell operator-(Cell q) const {
            return {rho-q.rho,momentum-q.momentum,energy-q.energy,reagent-q.reagent};
        }
        Cell operator*(double s) const { return {rho*s,momentum*s,energy*s,reagent*s}; }
    };
    struct Primitive {
        double rho;
        Vec3 v;
        double p,z;
        Cell conserved() const {
            return {rho,rho*v,p/(gamma-1)+rho*(half*dot(v,v)+heat*z),rho*z};
        }
        double sound() const { return std::sqrt(gamma*p/rho); }
        template<Axis a> Cell flux(Cell q) const {
            Cell f=q*v[a];
            f.momentum[a]+=p;
            f.energy+=p*v[a];
            return f;
        }
    };
    static Primitive unpack(Cell q) {
        const auto v=q.momentum/q.rho;
        const auto p=(gamma-1)*(q.energy-half*dot(q.momentum,v)-heat*q.reagent);
        const auto z=q.reagent/q.rho;
        if (!(q.rho>0 && p>0 && z>=-detail::roundoff && z<=1+detail::roundoff &&
              std::isfinite(p) && std::isfinite(q.rho)))
            throw std::runtime_error(detail::invalidGas);
        return {q.rho,v,p,z};
    }

    // HLLC in face-normal coordinates. The star state changes only the
    // normal component of velocity. Both tangential momenta and fresh gas
    // advect across the contact with the same mass flux.
    template<Axis a>
    static Cell face(Primitive l,Primitive r) {
        const double ul=l.v[a],ur=r.v[a];
        // Preserve stationary contacts exactly, including a uniform
        // section perpendicular to a planar wave.
        if (ul==0 && ur==0 && l.p==r.p) {
            Cell stationary;
            stationary.momentum[a]=l.p;
            return stationary;
        }
        const double cl=l.sound(),cr=r.sound();
        const double left=std::min(ul-cl,ur-cr), right=std::max(ul+cl,ur+cr);
        if (left>=0) return l.flux<a>(l.conserved());
        if (right<=0) return r.flux<a>(r.conserved());
        const double dl=l.rho*(left-ul),dr=r.rho*(right-ur);
        const double contact=(r.p-l.p+dl*ul-dr*ur)/(dl-dr);
        const Primitive w=contact>=0 ? l : r;
        const double s=contact>=0 ? left : right,d=contact>=0 ? dl : dr;
        const auto q=w.conserved();
        const double rho=d/(s-contact);
        const double e=q.energy/w.rho+(contact-w.v[a])*(contact+w.p/d);
        Vec3 v=w.v;
        v[a]=contact;
        const Cell star{rho,rho*v,rho*e,rho*w.z};
        return w.flux<a>(q)+(star-q)*s;
    }
    template<Axis a>
    static Cell boundary(Primitive w,int side) {
        if constexpr (a==X) return w.flux<a>(w.conserved()); // transmissive
        // HLLC with a mirrored ghost cell. Only normal momentum crosses
        // a slip wall. Set mass, energy and species flux exactly to zero.
        const double u=side*w.v[a];
        Cell wall;
        wall.momentum[a]=w.p+w.rho*u*(w.sound()+std::abs(u)+u);
        return wall;
    }

    // MUSCL–Hancock half-step predictor in primitive variables. Slopes
    // are half-cell increments. Use the cell average if extrapolation
    // would leave the admissible range at a discontinuity.
    template<Axis a>
    static std::pair<Primitive,Primitive> predict(Primitive l,Primitive m,Primitive r,double dtDx) {
        using detail::increment;
        const double dr=increment(l.rho,m.rho,r.rho),dp=increment(l.p,m.p,r.p);
        const double dz=increment(l.z,m.z,r.z);
        const Vec3 dv{increment(l.v.x,m.v.x,r.v.x),increment(l.v.y,m.v.y,r.v.y),increment(l.v.z,m.v.z,r.v.z)};
        const double advect=dtDx*m.v[a], expand=dtDx*dv[a];
        const double rho=m.rho*(1-expand)-advect*dr;
        const double p=m.p*(1-gamma*expand)-advect*dp,z=m.z-advect*dz;
        if (rho<=std::abs(dr) || p<=std::abs(dp) || z<std::abs(dz) || z+std::abs(dz)>1) return {m,m};
        Vec3 v=m.v-dv*advect;
        v[a]-=dtDx*dp/m.rho;
        return {{rho-dr,v-dv,p-dp,z-dz},{rho+dr,v+dv,p+dp,z+dz}};
    }

    const unsigned nx,ny;
    const bool reactive,corrugated;
    const double dx;
    unsigned frame{};
    std::vector<Cell> cells;
    double netMass{},netEnergy{};
    BeamSpec beam{};
    BeamState motion{},previous{};
    struct Cut {
        double left{},right{};
        bool active{};
        double fluid(double i) const {
            if (!active) return 1;
            return std::clamp(left-i,0.,1.)+std::clamp(i+1-right,0.,1.);
        }
        double aperture(Cut other,double i) const {
            if (!active) return other.fluid(i);
            if (!other.active) return fluid(i);
            return std::clamp(std::min(left,other.left)-i,0.,1.)+
                   std::clamp(i+1-std::max(right,other.right),0.,1.);
        }
    };
    Cut cut(unsigned j,unsigned k,double tip) const {
        const double z=(k+half)*dx;
        if (!beam || !beam.intersects((j+half)*dx,z)) return {};
        const double centre=beam.x+beam.mode(z)*tip;
        return {(centre-half*beam.thickness)/dx,(centre+half*beam.thickness)/dx,true};
    }
    static double contactPressure(Primitive w,double side,double speed) {
        const double u=side*(w.v.x-speed);
        return std::max(0.,w.p+w.rho*u*(w.sound()+std::abs(u)+u));
    }
    void advanceBeam(double dt) {
        previous=motion;
        double load=0,modal=0;
        for (unsigned k=0;k<ny;++k) for (unsigned j=0;j<ny;++j) {
            const auto c=cut(j,k,previous.tip);
            if (!c.active) continue;
            const auto line=cells.data()+nx*(j+ny*k);
            const double phi=beam.mode((k+half)*dx),v=phi*previous.speed;
            const double pa=contactPressure(unpack(line[unsigned(c.left)-1]),1,v);
            const double pb=contactPressure(unpack(line[unsigned(std::ceil(c.right))]),-1,v);
            load+=pa-pb;
            modal+=phi*(pa-pb);
        }
        motion.step(beam,dt,load*dx*dx,modal*dx*dx,dx);
    }
    // Merge each moving sliver with the adjacent full cell. Integrate the
    // conserved quantities over the old strip, then divide by its new
    // volume. Both sides use the exact load applied to the bending mode.
    void bridge(Cell *line,const std::array<Primitive,maxCells>& row,double ratio,
                double mode,Cut old,Cut next) const {
        const double v=mode*previous.speed,mid=mode*(previous.speed+motion.speed)*half;
        for (int side:{1,-1}) {
            const double a=side>0 ? old.left : nx-old.right;
            const double b=side>0 ? next.left : nx-next.right;
            const unsigned start=unsigned(std::min(a,b))-1;
            const auto cell=[&](unsigned i){ return side>0 ? i : nx-1-i; };
            const auto pressure=contactPressure(row[cell(unsigned(a)-1)],side,v);
            const Cell wall{0,{pressure,0,0},pressure*mid,0};
            const unsigned outer=cell(start-1),inner=cell(start);
            const auto open=side>0 ? face<X>(row[outer],row[inner]) : face<X>(row[inner],row[outer]);
            Cell sum=(open-wall)*(side*ratio);
            for (unsigned i=start;i<a;++i) sum=sum+row[cell(i)].conserved()*std::min(1.,a-i);
            const auto q=sum*(1/(b-start));
            for (unsigned i=start;i<b;++i) line[cell(i)]=q;
        }
    }
    template<Axis a>
    bool obstructedRow(Cell *line,unsigned stride,unsigned length,
                       const std::array<Primitive,maxCells>& row,double ratio) {
        const auto base=unsigned(line-cells.data());
        const unsigned x=base%nx,y=(base/nx)%ny,z=base/(nx*ny);
        if constexpr (a==X) {
            const auto next=cut(y,z,motion.tip);
            if (!next.active) return false;
            const auto old=cut(y,z,previous.tip);
            const unsigned left=unsigned(std::min(old.left,next.left))-1;
            const unsigned right=unsigned(std::ceil(std::max(old.right,next.right)))+1;
            auto incoming=boundary<X>(row[0],-1);
            const auto outgoing=boundary<X>(row[nx-1],1);
            const auto value=[&](unsigned i){
                return i==0 || i==nx-1 ? std::pair{row[i],row[i]} :
                    predict<X>(row[i-1],row[i],row[i+1],ratio);
            };
            for (unsigned i=0;i<nx;++i) {
                if (i>=left && i<right) continue;
                if (i==right) incoming=face<X>(row[i-1],row[i]);
                const auto out=i+1==nx ? outgoing : i+1==left ? face<X>(row[i],row[i+1]) :
                    face<X>(value(i).second,value(i+1).first);
                line[i]=line[i]+(incoming-out)*ratio;
                incoming=out;
            }
            bridge(line,row,ratio,beam.mode((z+half)*dx),old,next);
            return true;
        } else {
            if (std::abs((x+half)*dx-beam.x)>half*beam.thickness+std::abs(motion.tip)+dx) return false;
            const auto section=[&](unsigned i){return cut(a==Y ? i : y,a==Z ? i : z,motion.tip);};
            for (unsigned i=0;i<length;++i) {
                const auto own=section(i);
                const double fluid=own.fluid(x);
                if (!fluid) continue;
                const auto across=[&](int side) {
                    const auto wall=boundary<a>(row[i],side);
                    if ((side<0 && !i) || (side>0 && i+1==length)) return wall;
                    const unsigned j=i+side;
                    const double area=own.aperture(section(j),x);
                    if (!area) return wall;
                    const auto open=side>0 ? face<a>(row[i],row[j]) : face<a>(row[j],row[i]);
                    return wall+(open-wall)*(area/fluid);
                };
                auto& q=line[i*stride];
                q=q+(across(-1)-across(1))*ratio;
            }
            return true;
        }
    }
    static unsigned checked(unsigned width) {
        if (width<minCells || width>maxCells || width%aspect) throw std::invalid_argument(invalidGrid);
        return width;
    }
    struct Slab {
        double mass{},energy{};
        std::exception_ptr error;
    };
    // A sweep touches only its own rows. Each slab spans the longitudinal
    // axis and one transverse axis, chosen to contain whole rows.
    template<Axis a>
    void rows(unsigned slab,double ratio,Slab& result) {
        const unsigned length=a==X ? nx : ny, stride=a==X ? 1 : a==Y ? nx : nx*ny;
        const unsigned base=slab*(a==Z ? nx : nx*ny);
        const unsigned lines=a==X ? ny : nx, spacing=a==X ? nx : 1;
        std::array<Primitive,maxCells> row;
        for (unsigned j=0;j<lines;++j) {
            Cell *line=cells.data()+base+j*spacing;
            for (unsigned i=0;i<length;++i) row[i]=unpack(line[i*stride]);
            auto right=row.front();
            auto incoming=boundary<a>(right,-1);
            const auto outgoing=boundary<a>(row[length-1],1);
            if constexpr (a==X) {
                const auto change=(incoming-outgoing)*(ratio*dx*dx*dx);
                result.mass+=change.rho;
                result.energy+=change.energy;
            }
            if (beam && obstructedRow<a>(line,stride,length,row,ratio)) continue;
            // Neighbours use a single shared flux. Finish one cell once
            // both faces are known, retaining the old row for slopes.
            for (unsigned i=1;i<length;++i) {
                const auto [minus,plus]=i+1<length ? predict<a>(row[i-1],row[i],row[i+1],ratio)
                                                   : std::pair{row[i],row[i]};
                const auto flux=face<a>(right,minus);
                auto& q=line[(i-1)*stride];
                q=q+(incoming-flux)*ratio;
                incoming=flux;
                right=plus;
            }
            auto& last=line[(length-1)*stride];
            last=last+(incoming-outgoing)*ratio;
        }
    }
    template<Axis a>
    void sweep(double ratio) {
        std::array<Slab,maxCells/aspect> slabs;
#if defined(__APPLE__) && !defined(FORGE_PORTABLE_CPU)
        struct Work { WaveVolume *grid; Slab *out; double ratio; };
        Work work{this,slabs.data(),ratio};
        const auto queue=dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0);
        dispatch_apply_f(ny,queue,&work,[](void *context,size_t i) {
            auto& w=*static_cast<Work*>(context);
            try { w.grid->template rows<a>(unsigned(i),w.ratio,w.out[i]); }
            catch (...) { w.out[i].error=std::current_exception(); }
        });
#else
        for (unsigned i=0;i<ny;++i) rows<a>(i,ratio,slabs[i]);
#endif
        // Reduce in slab order so a checkpoint produces identical values
        // regardless of worker count or scheduling.
        for (unsigned i=0;i<ny;++i) {
            if (slabs[i].error) std::rethrow_exception(slabs[i].error);
            if constexpr (a==X) {
                netMass+=slabs[i].mass;
                netEnergy+=slabs[i].energy;
            }
        }
    }
    double stableStep() const {
        double speed=0;
        for (const auto& q:cells) {
            const auto w=unpack(q);
            const double u=std::max({std::abs(w.v.x),std::abs(w.v.y),std::abs(w.v.z)});
            speed=std::max(speed,u+w.sound());
        }
        return detail::courant*dx/speed;
    }
    void react(double dt) {
        if (!reactive) return;
        const double remaining=std::exp(-dt/detail::tau);
        for (auto& q:cells)
            if (unpack(q).p>=detail::threshold*q.rho) q.reagent*=remaining;
    }
    static double displacement(double y,double z) {
        // A smooth transverse disturbance with zero normal slope at
        // both pairs of walls. Applied only to the initial condition.
        constexpr double pi=std::numbers::pi;
        return corrugation*(std::cos(pi*y)+std::cos(pi*z));
    }
public:
    WaveVolume(unsigned width,bool reaction,bool ripple,BeamSpec spec={}):nx(checked(width)),ny(nx/aspect),
            reactive(reaction),corrugated(ripple),dx((xMax-xMin)/nx),cells(nx*ny*ny),beam(spec) {
        if (beam) beam.validate(dx);
        for (unsigned k=0;k<ny;++k) for (unsigned j=0;j<ny;++j) {
            const double shift=ripple ? displacement((j+half)*dx,(k+half)*dx) : 0;
            for (unsigned i=0;i<nx;++i) {
                const auto q=detail::initial(xMin+(i+half)*dx-shift).conserved();
                cells[i+nx*(j+ny*k)]={q.rho,{q.momentum,0,0},q.energy,q.reagent};
            }
        }
    }
    void step() {
        if (frame>=frameCount-1) throw std::out_of_range(detail::endOfRun);
        unsigned substeps=0;
        double left=tEnd/(frameCount-1);
        while (left>0) {
            if (++substeps>maxSubsteps) throw std::runtime_error(invalidStep);
            const double dt=std::min(left,stableStep()),ratio=dt/dx;
            react(half*dt);
            // Directionally split sweeps, reversing order between frames
            // to avoid consistently favouring a single axis.
            if (beam) {
                advanceBeam(dt);
                sweep<X>(ratio);
                if (frame%2) { sweep<Y>(ratio); sweep<Z>(ratio); }
                else { sweep<Z>(ratio); sweep<Y>(ratio); }
            } else if (frame%2) {
                sweep<X>(ratio);
                sweep<Y>(ratio);
                sweep<Z>(ratio);
            } else {
                sweep<Z>(ratio);
                sweep<Y>(ratio);
                sweep<X>(ratio);
            }
            react(half*dt);
            left-=dt;
        }
        ++frame;
    }
    size_t fieldSize() const { return fieldsPerCell*cells.size(); }
    void fields(std::span<float> out) const {
        if (out.size()!=fieldSize()) throw std::invalid_argument(invalidState);
        size_t i=0;
        for (const auto& q:cells) {
            if (beam) {
                const auto n=i/fieldsPerCell;
                if (cut(n/nx%ny,n/nx/ny,motion.tip).fluid(n%nx)<=half) {
                    out[i++]=0;
                    out[i++]=0;
                    continue;
                }
            }
            const auto w=unpack(q);
            out[i++]=float(w.p);
            out[i++]=float(std::clamp(1-w.z,0.,1.));
        }
    }
    BeamState beamState() const { return motion; }
    size_t checkpointSize() const { return HeaderSize+cells.size()*channels+(beam ? BeamState::saved : 0); }
    void checkpoint(std::span<double> data) const {
        if (data.size()!=checkpointSize()) throw std::invalid_argument(invalidState);
        data[FrameIndex]=frame;
        data[Width]=nx;
        data[Reaction]=reactive;
        data[Corrugated]=corrugated;
        data[NetMass]=netMass;
        data[NetEnergy]=netEnergy;
        if (beam) motion.save(beam,data.last(BeamState::saved));
        auto it=data.begin()+HeaderSize;
        for (const auto& q:cells) {
            *it++=q.rho;
            *it++=q.momentum.x;
            *it++=q.momentum.y;
            *it++=q.momentum.z;
            *it++=q.energy;
            *it++=q.reagent;
        }
    }
    void restore(std::span<const double> data) {
        if (data.size()!=checkpointSize() || data[Width]!=nx || data[Reaction]!=reactive ||
            data[Corrugated]!=corrugated || !(data[FrameIndex]>=0 && data[FrameIndex]<frameCount &&
            std::trunc(data[FrameIndex])==data[FrameIndex]) ||
            !std::isfinite(data[NetMass]) || !std::isfinite(data[NetEnergy])) throw std::invalid_argument(invalidState);
        auto it=data.begin()+HeaderSize;
        std::vector<Cell> next(cells.size());
        for (auto& q:next) {
            q={*it++,{*it++,*it++,*it++},*it++,*it++};
            unpack(q);
        }
        if (beam) motion=BeamState::load(beam,data.last(BeamState::saved),dx);
        frame=unsigned(data[FrameIndex]);
        netMass=data[NetMass];
        netEnergy=data[NetEnergy];
        cells.swap(next);
    }
    struct Totals {
        double mass{},energy{},lateralY{},lateralZ{};
    };
    Totals totals() const {
        Totals result;
        for (const auto& q:cells) {
            const auto n=size_t(&q-cells.data());
            const auto fluid=beam ? cut(n/nx%ny,n/nx/ny,motion.tip).fluid(n%nx) : 1.;
            result.mass+=fluid*q.rho;
            result.energy+=fluid*q.energy;
            result.lateralY+=std::abs(q.momentum.y);
            result.lateralZ+=std::abs(q.momentum.z);
        }
        const double volume=dx*dx*dx;
        const double work=half*(beam.mass*motion.speed*motion.speed+beam.stiffness*motion.tip*motion.tip)+motion.loss;
        return {result.mass*volume-netMass,result.energy*volume-netEnergy+work,
                result.lateralY*volume,result.lateralZ*volume};
    }
};
} // namespace cad::wave
