#include "cad/wave_metal.hpp"
#include "cad/wave_volume.hpp"

#include <iostream>
#include <limits>
#include <source_location>

namespace {
using namespace cad::wave;
constexpr unsigned width=64,finalFrame=frameCount-1,midpoint=finalFrame/2;
constexpr double initialTolerance=1.e-6,fieldTolerance=0.005,balanceTolerance=2.e-5;
constexpr double measurableMotion=0.01;
constexpr auto mismatch="Unexpected Metal wave result";
using Field=std::vector<float>;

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
template<class T,class Volume>
std::vector<T> save(const Volume& gas) {
    std::vector<T> out(gas.checkpointSize());
    gas.checkpoint(out);
    return out;
}
double difference(const Field& reference,const Field& field) {
    double sum=0;
    for (size_t i=0;i<field.size();++i) {
        check(std::isfinite(field[i]));
        check(i%2 ? field[i]>=0 && field[i]<=1 : field[i]>0 ||
              (field[i]==0 && field[i+1]==0 && reference[i]==0));
        const double error=double(field[i])-reference[i];
        sum+=error*error;
    }
    return std::sqrt(sum/field.size());
}
void compare(bool reactive,bool ripple,BeamSpec beam={}) {
    MetalVolume gpu(width,reactive,ripple,beam);
    WaveVolume cpu(width,reactive,ripple,beam);
    check(gpu.fieldSize()==cpu.fieldSize() && gpu.checkpointSize()==cpu.checkpointSize());
    Field actual(gpu.fieldSize()),expected(actual.size());
    const auto initial=cpu.totals();
    cpu.fields(expected);
    gpu.fields(actual);
    check(difference(expected,actual)<initialTolerance);
    Field compact;
    std::vector<double> full;
    double worst=0,milliseconds=0;
    for (unsigned i=1;i<=finalFrame;++i) {
        cpu.step();
        gpu.step();
        gpu.fields(actual);
        cpu.fields(expected);
        milliseconds+=gpu.lastGpuMs();
        worst=std::max(worst,difference(expected,actual));
        if (beam) {
            check(std::abs(cpu.beamState().tip-gpu.beamState().tip)<initialTolerance);
            if (i==midpoint) check(gpu.beamState().tip<0);
        }
        if (i==midpoint) {
            compact=save<float>(gpu);
            full=save<double>(gpu);
            check(std::equal(compact.begin(),compact.end(),full.begin()));
        }
    }
    const auto final=save<double>(gpu);
    cpu.restore(final);
    const auto totals=cpu.totals();
    std::cout<<"Metal reactive="<<reactive<<" ripple="<<ripple<<" beam="<<bool(beam)<<" worst field RMS="<<worst
             <<" mass residual="<<totals.mass-initial.mass<<" energy residual="<<totals.energy-initial.energy
             <<" GPU ms/frame="<<milliseconds/finalFrame<<std::endl;
    check(worst<fieldTolerance);
    check(std::abs(totals.mass-initial.mass)<balanceTolerance);
    check(std::abs(totals.energy-initial.energy)<balanceTolerance);
    if (beam) check(gpu.beamState().tip>0 && gpu.beamState().loss>0);
    if (ripple || beam) check(totals.lateralY>measurableMotion && totals.lateralZ>measurableMotion);
    else check(totals.lateralY==0 && totals.lateralZ==0);
    rejects([&]{ gpu.step(); });
    gpu.restore(compact);
    for (unsigned i=midpoint;i<finalFrame;++i) gpu.step();
    check(save<double>(gpu)==final);
    gpu.restore(full);
    check(save<float>(gpu)==compact);
    full.back()=std::numeric_limits<double>::quiet_NaN();
    rejects([&]{ gpu.restore(full); });
    check(save<float>(gpu)==compact);
    compact[1]=0;
    rejects([&]{ gpu.restore(compact); });
    WaveVolume fresh(width,reactive,ripple,beam);
    fresh.step();
    gpu.restore(save<double>(fresh));
    fresh.fields(expected);
    gpu.fields(actual);
    check(difference(expected,actual)<initialTolerance);
}
}
int main() {
    if (!cad::wave::MetalVolume::available()) {
        std::cout<<"Metal wave skipped, no compatible GPU\n";
        return 0;
    }
    compare(true,true);
    compare(true,false);
    compare(false,true);
    compare(true,true,BeamSpec{2,.5,.7f,.4f,.1f,.0726f,.291545f,.12f,0});
    std::cout<<"Metal wave passed for CPU agreement, boundary flux, transverse motion and replay\n";
}
