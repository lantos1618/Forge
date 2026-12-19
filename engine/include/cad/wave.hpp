#pragma once
#include <algorithm>
#include <cmath>
#include <numbers>
#include <stdexcept>
#include <utility>
#include <vector>

namespace cad::wave {
// Dimensionless benchmark only. Roussel & Schneider (2015), equations
// (2)–(6), (35)–(39), §4.1.1, https://arxiv.org/pdf/1502.05235#page=14.
// The initial condition is an already moving wave. There are no dimensional
// species, ignition controls, wall losses, viscosity or geometry inputs.
constexpr double xMin=-3, xMax=1, tEnd=2.2;
constexpr unsigned frameCount=101;

struct Frame {
    double time{}, front{};
    std::vector<double> pressure, reacted; // Cell centres, increasing x
};
struct Budget {
    double initial{}, final{}, netInflow{};
};
struct Solution {
    std::vector<Frame> frames;
    Budget mass, energy;
};

namespace detail {
constexpr double gamma=1.4, heat=1, threshold=0.22, tau=0.1, x0=-2;
constexpr double delta=1/std::numbers::sqrt3; // Eq. (36), gamma=7/5
constexpr double freshPressure=1-gamma*delta;
constexpr double courant=0.42, limiter=1.5, roundoff=1e-12;
constexpr unsigned coarse=200, medium=400, fine=800;
constexpr auto invalidGrid="Wave benchmark expects 200, 400 or 800 cells";
constexpr auto endOfRun="Wave benchmark has reached its final sample";
constexpr auto invalidGas="Nonphysical reactive Euler state";
constexpr auto lostFront="Leading pressure jump left the benchmark domain";

struct State {
    double rho{}, momentum{}, energy{}, reagent{};
    State operator+(State b) const {
        return {rho+b.rho,momentum+b.momentum,energy+b.energy,reagent+b.reagent};
    }
    State operator-(State b) const {
        return {rho-b.rho,momentum-b.momentum,energy-b.energy,reagent-b.reagent};
    }
    State operator*(double s) const { return {rho*s,momentum*s,energy*s,reagent*s}; }
};
struct Primitive {
    double rho{}, velocity{}, pressure{}, z{};
    State conserved() const {
        return {rho,rho*velocity,pressure/(gamma-1)+rho*(velocity*velocity/2+heat*z),rho*z};
    }
    State flux(State q) const {
        return {q.momentum,q.momentum*velocity+pressure,
                velocity*(q.energy+pressure),velocity*q.reagent};
    }
    double sound() const { return std::sqrt(gamma*pressure/rho); }
};
inline Primitive primitive(State q) {
    const double u=q.momentum/q.rho, z=q.reagent/q.rho;
    const double p=(gamma-1)*(q.energy-u*q.momentum/2-heat*q.reagent);
    if (!(q.rho>0 && p>0 && z>=-roundoff && z<=1+roundoff &&
          std::isfinite(q.rho) && std::isfinite(u) && std::isfinite(p)))
        throw std::runtime_error(invalidGas);
    return {q.rho,u,p,z};
}

inline Primitive initial(double x) {
    // Galilean shift v' = v - delta in §4.1. The two velocities in
    // equations (35) and (37) become zero and delta, respectively.
    if (x>x0) return {gamma/(1+delta),-delta,freshPressure,1};
    const double z=std::exp((x-x0)/tau);
    return {std::lerp(gamma,gamma/(1-delta),z),delta*z,1+gamma*delta*z,z};
}

// An exact source substep changes only the reactant partial density.
// The energy includes its chemical contribution, so heating follows
// from the equation of state and the total stays fixed during reaction.
inline void react(std::vector<State>& q,double dt) {
    const double fraction=std::exp(-dt/tau);
    for (auto& cell:q)
        if (primitive(cell).pressure>=threshold*cell.rho) cell.reagent*=fraction;
}

// HLLC interface flux with bounding acoustic speeds. The passive reactant
// fraction crosses the contact with the same mass flux as the mixture.
inline State interfaceFlux(Primitive l,Primitive r) {
    const double a=l.sound(), b=r.sound();
    const double left=std::min(l.velocity-a,r.velocity-b);
    const double right=std::max(l.velocity+a,r.velocity+b);
    if (left>=0) return l.flux(l.conserved());
    if (right<=0) return r.flux(r.conserved());
    const double dl=l.rho*(left-l.velocity), dr=r.rho*(right-r.velocity);
    const double contact=(r.pressure-l.pressure+dl*l.velocity-dr*r.velocity)/(dl-dr);
    const Primitive w=contact>=0 ? l : r;
    const double speed=contact>=0 ? left : right;
    const double d=contact>=0 ? dl : dr;
    const State q=w.conserved();
    const double rho=d/(speed-contact);
    const double specific=q.energy/w.rho+(contact-w.velocity)*(contact+w.pressure/d);
    const State star{rho,rho*contact,rho*specific,rho*w.z};
    return w.flux(q)+(star-q)*speed;
}

// Generalized minmod on primitive variables, returning the increment
// between the cell centre and right face of a piecewise linear profile.
inline double increment(double a,double b,double c) {
    const double l=b-a,r=c-b;
    if (l*r<=0) return 0;
    return std::copysign(std::min({limiter*std::abs(l),limiter*std::abs(r),std::abs(c-a)/2})/2,l);
}

class Grid {
    static unsigned checkSize(unsigned count) {
        if (count!=coarse && count!=medium && count!=fine) throw std::invalid_argument(invalidGrid);
        return count;
    }
    const unsigned n;
    const double dx;
    const bool reactive;
    unsigned output{};
    double time{};
    std::vector<State> cells,stage,flux;
    std::vector<Primitive> w;
    State inflow{};

    double centre(unsigned i) const { return xMin+(i+0.5)*dx; }
    State integral() const {
        State sum{};
        for (const auto& q:cells) sum=sum+q;
        return sum*dx;
    }
    double stableStep() const {
        double maxSpeed=0;
        for (const auto& q:cells) {
            const auto p=primitive(q);
            maxSpeed=std::max(maxSpeed,std::abs(p.velocity)+p.sound());
        }
        return courant*dx/maxSpeed;
    }
    void reconstruct(const std::vector<State>& q) {
        for (unsigned i=0;i<n;++i) w[i]=primitive(q[i]);
        // Transmissive edges. Every internal face has a single shared flux.
        flux.front()=w.front().flux(q.front());
        flux.back()=w.back().flux(q.back());
        auto previous=w.front();
        for (unsigned i=1;i+1<n;++i) {
            const auto a=w[i-1], b=w[i], c=w[i+1];
            const double dr=increment(a.rho,b.rho,c.rho);
            const double du=increment(a.velocity,b.velocity,c.velocity);
            const double dp=increment(a.pressure,b.pressure,c.pressure);
            const double dz=increment(a.z,b.z,c.z);
            flux[i]=interfaceFlux(previous,{b.rho-dr,b.velocity-du,b.pressure-dp,b.z-dz});
            previous={b.rho+dr,b.velocity+du,b.pressure+dp,b.z+dz};
        }
        flux[n-1]=interfaceFlux(previous,w.back());
    }
    void advance(double dt) {
        // Strang splitting, second-order SSP Runge–Kutta transport on a
        // uniform grid. This uses a simpler flux and mesh than the paper.
        if (reactive) react(cells,dt/2);
        const double step=dt/dx;
        reconstruct(cells);
        inflow=inflow+(flux.front()-flux.back())*(dt/2);
        for (unsigned i=0;i<n;++i) stage[i]=cells[i]+(flux[i]-flux[i+1])*step;
        reconstruct(stage);
        inflow=inflow+(flux.front()-flux.back())*(dt/2);
        for (unsigned i=0;i<n;++i)
            cells[i]=(cells[i]+stage[i]+(flux[i]-flux[i+1])*step)*0.5;
        if (reactive) react(cells,dt/2);
    }

    Frame sample() const {
        Frame frame{time,0,std::vector<double>(n),std::vector<double>(n)};
        for (unsigned i=0;i<n;++i) {
            const auto p=primitive(cells[i]);
            frame.pressure[i]=p.pressure;
            frame.reacted[i]=std::clamp(1-p.z,0.,1.); // Output roundoff only
        }
        // Track the rightmost half-height crossing. It comes entirely
        // from the numerical pressure field, including in the inert run.
        const auto& p=frame.pressure;
        const double level=(freshPressure+*std::max_element(p.begin(),p.end()))/2;
        for (unsigned i=n-1;i>0;--i) {
            if (p[i-1]<level || p[i]>=level) continue;
            frame.front=centre(i-1)+dx*(p[i-1]-level)/(p[i-1]-p[i]);
            return frame;
        }
        throw std::runtime_error(lostFront);
    }
public:
    Grid(unsigned count,bool reaction):n(checkSize(count)),dx((xMax-xMin)/n),reactive(reaction),
        cells(n),stage(n),flux(n+1),w(n) {
        for (unsigned i=0;i<n;++i) cells[i]=initial(centre(i)).conserved();
    }
    unsigned produced() const { return output; }
    bool done() const { return output==frameCount; }
    // The first request returns only the initial condition. Pause between
    // requests without losing the grid or taking any extra transport steps.
    Frame next() {
        if (done()) throw std::out_of_range(endOfRun);
        const double target=tEnd*output/(frameCount-1);
        while (time<target) {
            const double dt=std::min(stableStep(),target-time);
            advance(dt);
            time+=dt;
        }
        ++output;
        return sample();
    }
    static Solution run(unsigned count,bool reaction) {
        Grid grid(count,reaction);
        Solution result;
        const auto begin=grid.integral();
        result.frames.reserve(frameCount);
        while (!grid.done()) result.frames.push_back(grid.next());
        const auto end=grid.integral();
        result.mass={begin.rho,end.rho,grid.inflow.rho};
        result.energy={begin.energy,end.energy,grid.inflow.energy};
        return result;
    }
};
} // namespace detail

inline Solution solve(unsigned cells,bool reactive) {
    return detail::Grid::run(cells,reactive);
}
} // namespace cad::wave
