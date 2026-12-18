#pragma once

#include "cad/air_solver.hpp"
#include <memory>

namespace cad::air {

// One rigid-body interval. Both backends evaluate the double precision
// valve at each acoustic step using the inlet state from the preceding pass.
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

class Accelerator {
public:
    virtual ~Accelerator()=default;
    virtual void upload(const Domain&)=0;
    virtual void download(Domain&) const=0;
    virtual void advance(Domain&,qev::Valve&,Interval&)=0;
};

#ifdef __APPLE__
std::unique_ptr<Accelerator> createMetal(Domain& domain);
#endif

} // namespace cad::air
