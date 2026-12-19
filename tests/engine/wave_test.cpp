#include "cad/wave.hpp"

#include <cmath>
#include <iostream>
#include <numbers>
#include <source_location>
#include <stdexcept>

namespace {
using namespace cad::wave;
constexpr unsigned resolutions[]={200,400,800};
constexpr unsigned firstLateFrame=(frameCount-1)/2;
constexpr double x0=-2, unitSpeed=1, reference=x0+tEnd*unitSpeed;
constexpr double idealPeak=1+1.4/std::numbers::sqrt3;
constexpr double coldPressure=1-1.4/std::numbers::sqrt3;
constexpr double roundoff=1e-11, maxFineFrontError=0.015;
constexpr double maxSpeedError=0.01, maxRelativePeakError=0.07;
constexpr auto mismatch="Unexpected reactive Euler benchmark result";
constexpr auto badInput="Accepted unsupported wave resolution";
constexpr auto frontLabel="Wave front x at t=2.2, cells=";
constexpr auto reactiveLabel="  reactive=";
constexpr auto inertLabel="  inert=";
constexpr auto peakLabel="  mean late peak p=";
constexpr auto passed="Wave passed: incremental and baked profiles, positivity, boundary flux balance, reaction switch and grid convergence";

void check(bool test,std::source_location where=std::source_location::current()) {
    if (test) return;
    std::cerr<<where.function_name()<<" line "<<where.line()<<'\n';
    throw std::runtime_error(mismatch);
}

void source() {
    using namespace cad::wave::detail;
    const auto cold=initial(xMax).conserved();
    const auto hot=initial(x0).conserved();
    std::vector<State> q{cold,hot};
    react(q,tau);
    // For one dimensionless reaction time, the hot reagent density falls
    // by a factor of e. Its energy stays in the gas as thermal energy.
    check(q[0].reagent==cold.reagent);
    check(std::abs(q[1].reagent-hot.reagent/std::numbers::e)<roundoff);
    check(q[1].rho==hot.rho && q[1].momentum==hot.momentum && q[1].energy==hot.energy);
    const double rise=primitive(q[1]).pressure-primitive(hot).pressure;
    check(std::abs(rise-0.4*(hot.reagent-q[1].reagent))<roundoff);
}

void validate(const Solution& result,unsigned cells) {
    check(result.frames.size()==frameCount);
    for (auto budget:{result.mass,result.energy}) {
        check(budget.initial>0 && budget.final>0);
        check(std::abs(budget.final-budget.initial-budget.netInflow)<roundoff);
    }
    check(std::abs(result.frames.front().front-x0)<roundoff);
    for (unsigned k=0;k<frameCount;++k) {
        const auto& frame=result.frames[k];
        check(std::abs(frame.time-tEnd*k/(frameCount-1))<roundoff);
        check(frame.pressure.size()==cells && frame.reacted.size()==cells);
        check(frame.front>xMin && frame.front<xMax);
        if (k) check(frame.front>result.frames[k-1].front);
        for (unsigned i=0;i<cells;++i) {
            check(frame.pressure[i]>0 && std::isfinite(frame.pressure[i]));
            check(frame.reacted[i]>=0 && frame.reacted[i]<=1);
        }
        check(std::abs(frame.pressure.back()-coldPressure)<roundoff);
        check(frame.reacted.back()<roundoff);
        // Verify that the reported front actually straddles the measured
        // pressure jump, independently of the nominal wave speed.
        const auto& p=frame.pressure;
        const double level=(*std::max_element(p.begin(),p.end())+coldPressure)/2;
        const double cell=(frame.front-xMin)*cells/(xMax-xMin)-0.5;
        const auto left=static_cast<unsigned>(cell);
        check(left+1<cells);
        check(p[left]>=level && p[left+1]<=level);
        check(std::abs(std::lerp(p[left],p[left+1],cell-left)-level)<roundoff);
    }
}

void incremental(unsigned cells,bool reactive,const Solution& baked) {
    detail::Grid live(cells,reactive);
    check(!live.done() && live.produced()==0);
    for (unsigned k=0;k<frameCount;++k) {
        check(!live.done());
        const auto frame=live.next();
        const auto& reference=baked.frames[k];
        check(live.produced()==k+1);
        check(frame.time==reference.time && frame.front==reference.front);
        check(frame.pressure==reference.pressure && frame.reacted==reference.reacted);
    }
    check(live.done());
    try { (void)live.next(); }
    catch (const std::out_of_range&) { check(live.produced()==frameCount); return; }
    throw std::runtime_error(mismatch);
}

void grids() {
    double lastFrontError=xMax-xMin, lastPeakError=idealPeak;
    for (auto cells:resolutions) {
        const auto active=solve(cells,true), inert=solve(cells,false);
        validate(active,cells);
        validate(inert,cells);
        incremental(cells,true,active);
        incremental(cells,false,inert);
        check(active.frames.front().pressure==inert.frames.front().pressure);
        check(active.frames.front().reacted==inert.frames.front().reacted);
        const auto& end=active.frames.back();
        const auto& control=inert.frames.back();
        // The shock crosses the domain midpoint in both runs.
        check(control.front>(xMin+xMax)/2 && end.front>control.front);
        check(end.reacted[cells/2]>0.99 && control.reacted[cells/2]<roundoff);

        // Eq. (39) is an approximation to a travelling profile. Measure speed
        // and mean peak pressure after its initial transient, allowing for
        // finite-volume smearing of the pressure spike on these coarse grids.
        const auto& mid=active.frames[firstLateFrame];
        const double speed=(end.front-mid.front)/(end.time-mid.time);
        check(std::abs(speed-unitSpeed)<maxSpeedError);
        double peak=0;
        for (unsigned k=firstLateFrame;k<frameCount;++k) {
            const auto& p=active.frames[k].pressure;
            peak+=*std::max_element(p.begin(),p.end());
        }
        peak/=frameCount-firstLateFrame;
        const double frontError=std::abs(end.front-reference);
        const double peakError=std::abs(peak-idealPeak);
        check(frontError<lastFrontError && peakError<lastPeakError);
        lastFrontError=frontError;
        lastPeakError=peakError;
        std::cout<<frontLabel<<cells<<reactiveLabel<<end.front<<inertLabel<<control.front<<peakLabel<<peak<<'\n';
    }
    check(lastFrontError<maxFineFrontError && lastPeakError/idealPeak<maxRelativePeakError);
}
} // namespace

int main() {
    for (unsigned cells:{0,199,600,801}) {
        try { (void)cad::wave::solve(cells,true); }
        catch (const std::invalid_argument&) { continue; }
        throw std::runtime_error(badInput);
    }
    source();
    grids();
    std::cout<<passed<<'\n';
}
