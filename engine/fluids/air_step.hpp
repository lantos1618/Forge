#pragma once

#include "cad/air_solver.hpp"
#include "metal_valve.hpp"
#include <memory>
#include <span>

namespace cad::air {

// One rigid-body interval for the reference and transport-only paths.
struct Interval {
    double pilotStart, pilotEnd, ramStart, ramEnd, duration;
    bool supplying;
    double elapsed{}, in{}, vent{}, lip{}, out{}, peakVent{}, peakExhaust{};

    double remaining() const { return duration-elapsed; }
    void tick(qev::Valve& valve,const qev::Port& port,double dt) {
        elapsed+=dt;
        const double fraction=elapsed/duration;
        valve.advance(std::lerp(pilotStart,pilotEnd,fraction),
                      std::lerp(ramStart,ramEnd,fraction),dt,supplying,&port);
        in+=dt*valve.inletFlow;
        vent+=dt*valve.ventFlow;
        lip+=dt*valve.transferFlow;
        out+=dt*valve.exhaustFlow;
        peakVent=std::max(peakVent,valve.ventFlow);
        peakExhaust=std::max(peakExhaust,valve.exhaustFlow);
    }
};

// A pressure-driven slide is one translational degree of freedom. Its
// compression coil can face either direction along the guide.
struct Slide {
    float position{}, speed{}, inverseMass{}, acceleration{};
    float lower{}, upper{}, damping{}, stiffness{}, rest{};
    float coilRate{}, freeLength{}, solidLength{}, initialSpan{}, slope{}, maxCompression{};
    float start{};
};

// SI components in the outlet frame. Positions are relative to grid.first.
using Vector=std::array<float,4>;
struct alignas(16) RigidBody {
    Vector velocity{}, omega{}, centreAndInverseMass{}, acceleration{};
    Vector inverseInertia[3]{};
    Vector slideAxis{}; // zero for a free body, w stores linear damping
};
struct Batch {
    ValveParams params;
    ValveState valve;
    Slide slides[2];
    std::span<RigidBody> bodies;
    float dt{};
    unsigned steps{};
    bool supplying{};
    double inlet{},vent{},transfer{},exhaust{},peakVent{},peakExhaust{};
};

class Accelerator {
public:
    virtual ~Accelerator()=default;
    virtual void upload(const Domain&)=0;
    virtual void download(Domain&) const=0;
    virtual double exteriorPressurePa(const Domain&) const=0;
    virtual void advance(Domain&,qev::Valve&,Interval&)=0;
    virtual void integrate(Domain&,Batch&)=0;
};

#if defined(__APPLE__) && !defined(FORGE_PORTABLE_CPU)
std::unique_ptr<Accelerator> createMetal(Domain& domain);
#endif

} // namespace cad::air
