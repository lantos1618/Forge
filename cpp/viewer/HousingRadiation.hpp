#pragma once
#include "Microphone.hpp"

namespace viewer::audio {
// SI. Dimensions describe the closed pressure shell, even in a cutaway.
// Pressure drives two elastic modes. A stationary precharge is the rest state.
struct Solid {
    double density{},young{},poisson{};
    bool valid() const {
        return density>0 && young>0 && poisson>-1 && poisson<0.5 &&
               std::isfinite(density) && std::isfinite(young);
    }
    double constrainedModulus() const { return young/(1-poisson*poisson); }
};
struct Housing {
    double radius{},wall{},length{},cap{},damping{};
    Solid barrel{},head{};
    bool valid() const {
        return radius>0 && wall>0 && length>0 && cap>0 && damping>0 && damping<1 &&
               std::isfinite(radius+wall+length+cap) && barrel.valid() && head.valid();
    }
};

class Radiator {
    // Exact solution over a linear pressure ramp. x is displacement
    // relative to instantaneous static equilibrium, divided by compliance.
    // Keep pressure units until converting the change to swept volume.
    struct Mode {
        double compliance{},omega2{},decay{},frequency{},x{},v{};
        void configure(double mass,double stiffness,double loadedArea,double radiatingArea,double damping) {
            compliance=loadedArea*radiatingArea/stiffness;
            omega2=stiffness/mass;
            decay=damping*std::sqrt(omega2);
            frequency=std::sqrt(omega2-decay*decay);
        }
        double advance(double dp,double dt) {
            if (!dp && !x && !v) return 0;
            const double rate=dp/dt;
            const double offset=-2*decay*rate/omega2;
            const double u=x-offset, diff=v-rate;
            const double envelope=std::exp(-decay*dt);
            const double c=envelope*std::cos(frequency*dt);
            const double s=envelope*std::sin(frequency*dt)/frequency;
            const double next=offset+(c+decay*s)*u+s*diff;
            v=rate+(c-decay*s)*diff-omega2*s*u;
            const double dv=dp+(next-x);
            x=next;
            return compliance*dv;
        }
    };
    static constexpr double pi=std::numbers::pi, airDensity=1.204;
    Mode hoop,plate;
    double pressure{},volume{},elapsed{},lastDuration{},lastFlow{};
    PressureFilter filter;
public:
    void reset(const Housing& h,double pa) {
        *this={};
        if (!h.valid() || !std::isfinite(pa)) return;
        pressure=pa;
        filter.reset(0);
        const double radius=h.radius,mid=radius+h.wall/2;
        const double band=2*pi*mid*h.length;
        // Uniform radial motion, axial strain constrained. Pressure acts
        // on the inner surface and the outer surface displaces air.
        hoop.configure(h.barrel.density*h.wall*band,h.barrel.constrainedModulus()*h.wall*band/(mid*mid),
                       2*pi*radius*h.length,2*pi*(radius+h.wall)*h.length,h.damping);
        // Clamped cap w(r) = q (1 - r²/R²)². Integrating w and w² gives
        // the area and mass fractions. The static centre compliance is R⁴/64D.
        const double area=pi*radius*radius;
        const double rigidity=h.head.constrainedModulus()*h.cap*h.cap*h.cap/12;
        plate.configure(h.head.density*h.cap*area/5,64*pi*rigidity/(3*radius*radius),
                        area/3,area/3,h.damping);
        if (!std::isfinite(hoop.compliance+plate.compliance+hoop.omega2+plate.omega2)) *this={};
    }
    bool enabled() const { return hoop.omega2>0 && plate.omega2>0; }
    void advance(double pa,double dt) {
        if (!enabled() || !(dt>0) || !std::isfinite(dt) || !std::isfinite(pa)) return;
        const double dp=pa-pressure;
        pressure=pa;
        volume+=hoop.advance(dp,dt)+plate.advance(dp,dt);
        elapsed+=dt;
    }
    // Pressure at the reference distance in free air. Differentiate
    // interval-averaged volume velocities so unresolved modes are attenuated.
    // Presentation rate changes pitch, never the integration time in seconds.
    double pressurePa() {
        if (!(elapsed>0)) return 0;
        const auto flow=volume/elapsed;
        const auto acceleration=2*(flow-lastFlow)/(elapsed+(lastDuration>0 ? lastDuration : elapsed));
        lastDuration=elapsed;
        lastFlow=flow;
        elapsed=volume=0;
        return airDensity*acceleration/(4*pi*referenceDistanceM);
    }
    float sample(double referencePa) { return filter.sample(pressurePa(),PressureFilter::referencePa/referencePa); }
};

// Split a pressure ramp at every PCM boundary and every solver knot.
// A short transient between display frames must still excite the shell.
struct WallSignal {
    // Fixed monitor ranges. With no direct path, the listener needs
    // microphone gain for weak structure-borne radiation alone.
    static constexpr double mixedPa=0.5, isolatedPa=0.0004;
    Radiator solver;
    double pa{};
    void reset(const Housing& shape,double pressure) {
        solver.reset(shape,pressure);
        pa=pressure;
    }
    void mix(std::span<float> output,double phase,double frames,double seconds,double endPa,double gain,
             double referencePa=mixedPa) {
        if (!(seconds>0) || !solver.enabled()) return;
        double at=0;
        for (size_t i=0;i<output.size();++i) {
            const auto t=std::clamp((i+1-phase)/frames,at,1.);
            solver.advance(std::lerp(pa,endPa,t),(t-at)*seconds);
            output[i]=std::clamp(output[i]+float(solver.sample(referencePa)*gain),-1.f,1.f);
            at=t;
        }
        solver.advance(endPa,(1-at)*seconds);
        pa=endPa;
    }
};
} // namespace viewer::audio
