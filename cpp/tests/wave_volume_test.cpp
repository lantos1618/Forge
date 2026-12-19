#include "cad/wave_volume.hpp"

#include <iostream>
#include <limits>
#include <source_location>

namespace {
using namespace cad::wave;
constexpr unsigned nx=64, transverse=nx/4, finer=96, referenceCells=400;
constexpr unsigned steps=frameCount-1, midpoint=steps/2, compareFrame=steps/4;
constexpr double dx=(xMax-xMin)/nx, balanceTolerance=1.e-10;
constexpr double measurableMotion=0.01, minContrast=0.1;
constexpr auto mismatch="Unexpected 3D wave solution";
constexpr auto passed="Wave volume passed for reaction, transverse flow, conservation, 1D comparison and replay";
enum Component : unsigned { Pressure,Reacted,Channels };
using Fields=std::vector<float>;

void check(bool valid,std::source_location at=std::source_location::current()) {
    if (valid) return;
    std::cerr<<at.function_name()<<" line "<<at.line()<<'\n';
    throw std::runtime_error(mismatch);
}
template<class F>
void rejects(F f) {
    try { f(); }
    catch (const std::exception&) { return; }
    throw std::runtime_error(mismatch);
}
double front(const Fields& row,unsigned n) {
    double peak=0;
    for (unsigned x=0;x<n;++x) peak=std::max(peak,double(row[x*Channels+Pressure]));
    const double level=(peak+detail::freshPressure)/2;
    for (unsigned x=n-1;x>0;--x) {
        const double l=row[(x-1)*Channels+Pressure],r=row[x*Channels+Pressure];
        if (l>=level && r<level) return xMin+(x-0.5+(l-level)/(l-r))*(xMax-xMin)/n;
    }
    throw std::runtime_error(mismatch);
}
double planar(unsigned n,bool reactive) {
    WaveVolume gas(n,reactive,false);
    Fields data(gas.fieldSize());
    for (unsigned i=0;i<steps;++i) gas.step();
    gas.fields(data);
    const auto totals=gas.totals();
    check(totals.lateralY==0 && totals.lateralZ==0);
    for (size_t i=Channels*n;i<data.size();++i) check(data[i]==data[i%(Channels*n)]);
    return front(data,n);
}
void comparePlanar() {
    // The 1D reference uses a different reconstruction in time and a
    // finer grid. Compare the observed front in cell-width units.
    const auto hot=solve(referenceCells,true).frames.back();
    const auto cold=solve(referenceCells,false).frames.back();
    const auto coarseError=std::abs(planar(nx,true)-hot.front);
    check(coarseError<dx);
    check(std::abs(planar(finer,true)-hot.front)<coarseError);
    check(std::abs(planar(nx,false)-cold.front)<dx);
}
double contrast(const Fields& v,unsigned offset,Component field) {
    double delta=0;
    for (unsigned i=0;i<nx;++i) {
        const auto from=i*Channels+field;
        delta=std::max(delta,std::abs(double(v[from])-v[from+offset*Channels]));
    }
    return delta;
}
std::vector<double> save(const WaveVolume& gas) {
    std::vector<double> out(gas.checkpointSize());
    gas.checkpoint(out);
    return out;
}
void run(bool reactive) {
    WaveVolume gas(nx,reactive,true);
    Fields v(gas.fieldSize());
    check(v.size()==nx*transverse*transverse*Channels);
    const auto initial=gas.totals();
    check(initial.lateralY==0 && initial.lateralZ==0);
    std::vector<double> saved;
    for (unsigned i=1;i<=steps;++i) {
        gas.step();
        gas.fields(v);
        for (size_t j=0;j<v.size();j+=Channels) {
            check(v[j+Pressure]>0 && std::isfinite(v[j+Pressure]));
            check(v[j+Reacted]>=0 && v[j+Reacted]<=1);
        }
        if (i==compareFrame) {
            // An extrusion or independent 1D solves cannot produce
            // transverse momentum from this longitudinal initial state.
            const auto now=gas.totals();
            check(now.lateralY>measurableMotion && now.lateralZ>measurableMotion);
            for (auto c:{Pressure,Reacted}) {
                check(contrast(v,(transverse-1)*nx,c)>minContrast);
                check(contrast(v,(transverse-1)*nx*transverse,c)>minContrast);
            }
        }
        if (i==midpoint) saved=save(gas);
    }
    const auto final=gas.totals();
    check(std::abs(final.mass-initial.mass)<balanceTolerance);
    check(std::abs(final.energy-initial.energy)<balanceTolerance);
    const auto centre=nx/2+nx*(transverse/2+transverse*(transverse/2));
    check(reactive ? v[centre*Channels+Reacted]>1-minContrast : v[centre*Channels+Reacted]<minContrast);
    rejects([&]{ gas.step(); });
    WaveVolume replay(nx,reactive,true);
    replay.restore(saved);
    for (unsigned i=midpoint;i<steps;++i) replay.step();
    check(save(gas)==save(replay));
    rejects([&]{ WaveVolume(nx,!reactive,true).restore(saved); });
    rejects([&]{ WaveVolume(nx,reactive,false).restore(saved); });
    rejects([&]{ WaveVolume(finer,reactive,true).restore(saved); });
    saved.back()=std::numeric_limits<double>::quiet_NaN();
    rejects([&]{ replay.restore(saved); });
    check(save(gas)==save(replay));
}
void immersed() {
    BeamSpec spec{2,.5,.7f,.4f,.1f,.0726f,.291545f,.12f,0};
    WaveVolume moving(nx,true,false,spec);
    auto fixed=spec;
    fixed.rigid=1;
    WaveVolume rigid(nx,true,false,fixed);
    const auto initial=moving.totals();
    std::vector<double> checkpoint;
    for (unsigned i=1;i<=steps;++i) {
        moving.step();
        rigid.step();
        const auto totals=moving.totals();
        check(std::abs(totals.mass-initial.mass)<balanceTolerance);
        check(std::abs(totals.energy-initial.energy)<balanceTolerance);
        if (i==midpoint) {
            checkpoint=save(moving);
            check(moving.beamState().tip<0);
            // With an initially planar front, the obstacle alone creates
            // transverse flow around its sides and above the tip.
            check(totals.lateralY>measurableMotion && totals.lateralZ>measurableMotion);
        }
    }
    check(moving.beamState().tip>0 && moving.beamState().loss>0);
    check(rigid.beamState().tip==0 && rigid.beamState().force!=0);
    rejects([&]{ rigid.restore(checkpoint); });
    const auto final=save(moving);
    moving.restore(checkpoint);
    for (unsigned i=midpoint;i<steps;++i) moving.step();
    check(save(moving)==final);
    spec.thickness=dx/2;
    rejects([&]{ WaveVolume bad(nx,true,false,spec); });
}
}
int main() {
    rejects([]{WaveVolume bad(nx+1,true,true);});
    rejects([]{WaveVolume bad(0,true,true);});
    comparePlanar();
    run(true);
    run(false);
    immersed();
    std::cout<<passed<<'\n';
}
