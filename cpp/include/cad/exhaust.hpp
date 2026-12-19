#pragma once
#include "cad/air_solver.hpp"

namespace cad::air {

// A finite-volume exhaust open to atmosphere. The cylinder supplies its
// midpoint volume and current mass and energy. Each substep exchanges exactly
// the same mass and enthalpy at both sides of the valve.
class Exhaust {
    friend class Manifold;
    static constexpr double gasR=gasConstant, gamma=1.4, cp=gasR*gamma/(gamma-1);
    static constexpr double ambient=100000, outsideK=298.15;
    static constexpr double sampleHz=96000, maxInterval=1;
    static constexpr unsigned width=9, depth=8, headLayers=2, stemLayers=5, plane=width*width;
    static constexpr unsigned probeZ=4, probeX=2, probeIndex=plane*probeZ+plane/2+probeX;
    static constexpr auto invalid="Invalid exhaust interval, valve or cylinder state";
    static constexpr auto failed="Exhaust pressure solve left its physical domain";
    static constexpr auto badCheckpoint="Exhaust checkpoint does not match this air domain";
    enum Header : unsigned { bore, area, spacing, peak, portMass, boundaryMass, steps, headerSize };
    static constexpr double maxTurnover=0.1;
    inline static const double critical=std::pow(2/(gamma+1),gamma/(gamma-1));
    Domain air;
    std::vector<Domain::Image> images;
    double available;

    // Common valve law for the single port and multi-port manifold. The
    // equalisation bound includes the finite capacity on both sides.
    static qev::Flux exchange(double h,double mass,double energy,double volume,double area,const qev::Port& port,
                              double& jetJ) {
        const double sensitivity=(gamma-1)/volume;
        const double p=sensitivity*energy;
        const bool out=p>=port.pressure;
        const double high=out ? p : port.pressure, low=out ? port.pressure : p;
        if (!area || high==low) return {};
        const double t=out ? p*volume/(gasR*mass) : port.temperature;
        const double ratio=std::max(critical,low/high);
        const double jetFraction=1-std::pow(ratio,(gamma-1)/gamma);
        const double u=std::sqrt(2*cp*t*jetFraction);
        const double kg=area*h*u*high/(gasR*t)*std::pow(ratio,1/gamma);
        const double equal=(high-low)/(sensitivity+(gamma-1)/port.volume);
        const double donorEnergy=out ? energy : port.pressure*port.volume/(gamma-1);
        const double donorMass=out ? mass : port.pressure*port.volume/(gasR*port.temperature);
        const double joules=std::min({kg*cp*t,equal,maxTurnover*donorEnergy});
        const double moved=-donorMass*std::expm1(std::log1p(-joules/donorEnergy)/gamma);
        const double sign=out ? 1 : -1;
        if (out) jetJ+=joules*jetFraction;
        return {sign*moved,sign*joules,sign*std::sqrt(2*moved*joules*jetFraction)};
    }

    // The centred round port, stem and open box have the eight symmetries
    // of a square. Keep x >= y >= 0 and a one-cell halo. The same 3D flux
    // kernel runs on every face touching this region. Never apply this
    // reduction to an asymmetric outlet or a moving obstacle.
    void foldPort() {
        constexpr int mid=width/2;
        std::array<unsigned,plane*depth> copies{};
        std::array<bool,plane*depth> ghost{};
        for (auto i:air.cells) {
            const int x=int(i%width)-mid, y=int(i%plane/width)-mid;
            const auto a=std::abs(x), b=std::abs(y);
            const unsigned src=i/plane*plane+plane/2+std::max(a,b)+width*std::min(a,b);
            if (air.previous[src]!=fluid) throw std::invalid_argument(invalid);
            ++copies[src];
            if (i!=src) images.push_back({src,i,b>a,x<0?-1:1,y<0?-1:1});
        }
        std::erase_if(air.cells,[&](auto i){return !copies[i];});
        std::erase_if(air.walls,[&](auto& wall){return !copies[wall.cell];});
        for (auto i:air.ports) ghost[i]=true;
        for (unsigned axis=0;axis<air.stride.size();++axis) {
            std::erase_if(air.faces[axis],[&](auto i){
                auto j=i+air.stride[axis];
                if (!copies[i] && !copies[j]) return true;
                ghost[i]=ghost[j]=true;
                return false;
            });
            auto& boundary=air.outside[axis];
            std::erase_if(boundary,[&](auto& face){return !copies[face.cell];});
            for (auto& face:boundary) face.copies=copies[face.cell];
        }
        for (auto& m:images) if (ghost[m.dst]) air.halo.push_back(m);
    }
public:
    enum class GridMode { symmetric, full };
    struct Result {
        double mass,energy,jetJ{},outletPa{};
        std::vector<double> probe;
    };
    Exhaust(double radius,double stem,double head,GridMode mode=GridMode::symmetric)
        : air({{}, {0,0,1}, head/headLayers, width,depth},2*radius,
              {2*radius,head,ambient,ambient,gamma,outsideK}),
          available(std::numbers::pi*(radius*radius-stem*stem)) {
        if (!(stem>=0 && stem<radius)) throw std::invalid_argument(invalid);
        // Local frame at the outside of the head. Rasterise the port and
        // central stem. Lift changes the curtain area at the upstream face.
        std::vector<BodyId> mask(plane*depth,fluid);
        constexpr BodyId solid=0;
        for (unsigned i=0;i<mask.size();++i) {
            const auto p=air.center(i);
            const double r2=p.x*p.x+p.y*p.y;
            if ((i/plane<headLayers && r2>radius*radius) ||
                (i/plane<stemLayers && r2<stem*stem)) mask[i]=solid;
        }
        air.geometry(mask,std::vector<std::array<BodyId,3>>(mask.size(),{fluid,fluid,fluid}));
        if (!air.port().fraction) throw std::invalid_argument(invalid);
        if (mode==GridMode::symmetric) foldPort();
        air.begin();
    }
    Result step(double dt,double mass,double energy,double volume,double area) {
        if (!(dt>0 && dt<=maxInterval && mass>0 && energy>0 && volume>0 && area>=0 &&
              area<=available && std::isfinite(mass+energy+volume))) throw std::invalid_argument(invalid);
        const size_t n=std::ceil(dt*sampleHz);
        Result result{mass,energy,0,air.state.outletPressure,{}};
        if (!area && !air.state.active) return result;
        result.probe.reserve(n+1);
        result.probe.push_back(air.pressureAt(probeIndex)-ambient);
        for (size_t sample=0;sample<n;++sample) {
            double left=dt/n;
            while (left>0) {
                if (!area && !air.state.active) break;
                const double h=std::min(left,air.stableStep());
                auto flux=exchange(h,result.mass,result.energy,volume,area,air.port(),result.jetJ);
                result.mass-=flux.mass;
                result.energy-=flux.energy;
                air.advance(h,flux);
                left-=h;
            }
            result.probe.push_back(air.pressureAt(probeIndex)-ambient);
        }
        if (!(result.mass>0 && result.energy>0)) throw std::runtime_error(failed);
        result.outletPa=air.state.outletPressure;
        return result;
    }
    // Only the independent cells need saving. Rebuild pressure, sound speed,
    // CFL limit and the halo from their double-precision conserved quantities.
    // The displayed pressure/velocity field is a lossy float projection.
    std::vector<double> checkpoint() const {
        const auto& s=air.state;
        std::vector<double> data{air.bore,available,air.grid.spacing,s.peakPressure,s.portMass,
                                 s.boundaryMass,double(s.transportSteps)};
        data.reserve(headerSize+air.walls.size()+Domain::channels*air.cells.size());
        for (const auto& wall:air.walls) data.push_back(wall.impulse);
        for (auto i:air.cells) {
            const auto& q=air.gas[i];
            data.insert(data.end(),{q.density,q.momentum.x,q.momentum.y,q.momentum.z,q.energy});
        }
        return data;
    }
    void restore(const std::vector<double>& data) {
        if (data.size()!=headerSize+air.walls.size()+Domain::channels*air.cells.size() ||
            !std::all_of(data.begin(),data.end(),[](double x){ return std::isfinite(x); }) ||
            data[bore]!=air.bore || data[area]!=available || data[spacing]!=air.grid.spacing ||
            data[steps]<0 || data[steps]!=std::trunc(data[steps]) ||
            data[steps]>=double(std::numeric_limits<size_t>::max()/air.state.leafCells))
            throw std::invalid_argument(badCheckpoint);
        auto& s=air.state;
        s.peakPressure=data[peak];
        s.portMass=data[portMass];
        s.boundaryMass=data[boundaryMass];
        s.transportSteps=size_t(data[steps]);
        s.cellUpdates=s.transportSteps*air.cells.size();
        s.uniformUpdates=s.transportSteps*s.leafCells;
        auto p=data.begin()+headerSize;
        for (auto& wall:air.walls) wall.impulse=*p++;
        for (auto i:air.cells) air.gas[i]={*p++,{*p++,*p++,*p++},*p++};
        air.refresh();
    }
    const State& snapshot() {
        for (auto& m:images) air.mirror(m);
        return air.snapshot();
    }
};
}
