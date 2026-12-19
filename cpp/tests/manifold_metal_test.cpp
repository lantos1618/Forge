#include "cad/manifold.hpp"
#include <iostream>
#include <limits>
#include <source_location>
#include <string_view>

namespace {
using cad::Vec3;
using cad::air::Manifold;
using Backend=Manifold::Backend;
using Charges=std::vector<Manifold::Charge>;
constexpr double dx=0.012, runner=1.4*dx, collector=2.1*dx;
constexpr double bar=1.e5, volume=500.e-6, valve=250.e-6;
constexpr double dt=50.e-6, sampleHz=48000, balanceTolerance=2.e-5, signalTolerance=0.005;
constexpr size_t steps=48;
constexpr Vec3 x{1,0,0},y{0,1,0},z{0,0,1};

void check(bool ok,std::source_location at=std::source_location::current()) {
    if (ok) return;
    std::cerr<<at.function_name()<<" line "<<at.line()<<'\n';
    throw std::runtime_error("Unexpected Metal manifold result");
}

// Two independent four-cylinder banks. Different orientations exercise
// all three momentum axes and both signs of the atmospheric boundary.
struct Header {
    std::vector<Manifold::Tube> pipes;
    std::vector<Manifold::Port> valves,mouths;
    void bank(Vec3 start,Vec3 axis,Vec3 turn,Vec3 tail) {
        const Vec3 stem=axis*(5*dx),arm=turn*(6*dx);
        for (int i=0;i<4;++i) {
            const Vec3 base=start+tail*(8*i*dx);
            valves.push_back({base,axis,runner});
            pipes.push_back({base,base+stem,runner});
            pipes.push_back({base+stem,base+stem+arm,runner});
        }
        const Vec3 joint=start+stem+arm,exit=joint+tail*(41*dx);
        pipes.push_back({joint-tail*(3*dx),exit,collector});
        mouths.push_back({exit,tail,collector});
    }
};

Manifold::Charge cylinder(double pressure=bar,double temperature=298.15,double area=0) {
    return {pressure*volume/(cad::air::gasConstant*temperature),pressure*volume/0.4,volume,area};
}
Manifold::Result advance(Manifold& grid,Charges& cylinders) {
    auto r=grid.step(dt,cylinders);
    const auto n=cylinders.size();
    check(r.mass.size()==n && r.energy.size()==n && r.jetJ.size()==n && r.outletPa.size()==n);
    for (size_t k=0;k<n;++k) {
        cylinders[k].mass=r.mass[k];
        cylinders[k].energy=r.energy[k];
    }
    return r;
}

// Evaluate errors against the signal itself. A 1 bar DC pressure offset
// would mask a missing acoustic pulse or a sign error at an outlet.
struct Error {
    double squared{},reference{};
    void add(double a,double b) {
        check(std::isfinite(a) && std::isfinite(b));
        squared+=(a-b)*(a-b);
        reference+=a*a;
    }
    double relative() const {
        check(reference>0);
        return std::sqrt(squared/reference);
    }
};

void compare(bool adaptive,bool local=false) {
    Header h;
    h.bank({},z,x,y);
    h.bank(x*(20*dx),x,z,-y);
    Manifold gpu(dx,h.pipes,h.valves,h.mouths,Backend::metal,1,0,adaptive,local);
    Manifold cpu(dx,h.pipes,h.valves,h.mouths,Backend::cpu,1,0,adaptive,local);
    check(gpu.backend()==Backend::metal && cpu.backend()==Backend::cpu && cpu.cells()==gpu.cells());
    const auto rest=cpu.checkpoint();
    Charges initial(h.valves.size(),cylinder());
    initial[0]=cylinder(3*bar,700,valve);
    initial[2]=cylinder(0.75*bar);
    initial[7]=cylinder(2*bar,600,valve/2);
    auto actual=initial,expected=initial;
    auto totalMass=cpu.accountedMass(),totalEnergy=cpu.accountedEnergy();
    for (auto q:initial) { totalMass+=q.mass; totalEnergy+=q.energy; }
    Error port,mass,energy,jet;
    std::array<Error,2> pressure,flow;
    double massResidual=0,energyResidual=0;
    const auto samples=size_t(std::ceil(dt*sampleHz))+1;
    for (size_t n=0;n<steps;++n) {
        if (n==steps/2) actual[2].area=expected[2].area=valve;
        const auto a=advance(cpu,expected),b=advance(gpu,actual);
        if (n+1==steps/2) check(b.outletPa[2]>bar+1);
        if (n==steps/2) check(b.mass[2]>initial[2].mass && b.energy[2]>initial[2].energy && b.jetJ[2]==0);
        auto m=gpu.accountedMass(),e=gpu.accountedEnergy();
        for (size_t k=0;k<actual.size();++k) {
            port.add(a.outletPa[k]-bar,b.outletPa[k]-bar);
            mass.add(a.mass[k]-initial[k].mass,b.mass[k]-initial[k].mass);
            energy.add(a.energy[k]-initial[k].energy,b.energy[k]-initial[k].energy);
            jet.add(a.jetJ[k],b.jetJ[k]);
            m+=b.mass[k]; e+=b.energy[k];
        }
        massResidual=std::max(massResidual,std::abs(m/totalMass-1));
        energyResidual=std::max(energyResidual,std::abs(e/totalEnergy-1));
        check(std::isfinite(m+e));
        check(b.probes.size()==h.mouths.size() && b.volumeRates.size()==h.mouths.size());
        for (size_t k=0;k<h.mouths.size();++k) {
            check(b.probes[k].size()==samples && b.volumeRates[k].size()==samples);
            for (size_t s=0;s<samples;++s) {
                if (!n) check(std::abs(b.probes[k][s])<0.1 && std::abs(b.volumeRates[k][s])<1.e-6);
                pressure[k].add(a.probes[k][s],b.probes[k][s]);
                flow[k].add(a.volumeRates[k][s],b.volumeRates[k][s]);
            }
        }
    }
    // Adaptive meshes can change independently near a refinement threshold.
    // Compare observables over the same time intervals in both cases. Only
    // a fixed uniform grid guarantees one-to-one fields at the same indices.
    const auto reference=cpu.checkpoint(),saved=gpu.checkpoint();
    double worst=0;
    if (!adaptive) {
        check(reference.size()==saved.size() && reference.size()==rest.size());
        std::array<Error,5> field;
        const auto start=saved.size()-field.size()*cpu.cells();
        for (size_t i=start-2;i<start;++i)
            check(reference[i]>0 && std::abs(saved[i]/reference[i]-1)<signalTolerance);
        for (size_t i=start;i<saved.size();++i)
            field[(i-start)%field.size()].add(reference[i]-rest[i],saved[i]-rest[i]);
        for (const auto& group:field) worst=std::max(worst,group.relative());
    }

    const auto profile=gpu.profile();
    check(profile.submissions>0 && profile.substeps>=steps*(samples-1));
    check(profile.wallMs>0 && profile.gpuMs>=0 && profile.waitMs>=0);
    for (const auto& stats:{profile,cpu.profile()}) {
        if (local) {
            check(stats.pairedSteps>0 && 2*stats.pairedSteps<=stats.substeps);
            check(stats.skippedCoarseSteps>0 && 2*stats.skippedCoarseSteps<=stats.coarseCellSteps);
            check(stats.coarseCellSteps<stats.activeCellSteps);
        } else check(!stats.pairedSteps && !stats.skippedCoarseSteps);
    }
    for (const auto& group:{port,mass,energy,jet}) worst=std::max(worst,group.relative());
    for (const auto& group:pressure) worst=std::max(worst,group.relative());
    for (const auto& group:flow) worst=std::max(worst,group.relative());
    std::cout<<(local ? "Two-rate" : adaptive ? "Adaptive" : "Uniform")
             <<" Metal manifold cells="<<gpu.cells()<<" substeps="<<profile.substeps
             <<" pairs="<<profile.pairedSteps<<" coarse updates saved="<<profile.skippedCoarseSteps
             <<" submissions="<<profile.submissions<<" worst relative RMS="<<worst
             <<" mass residual="<<massResidual<<" energy residual="<<energyResidual<<std::endl;
    check(worst<signalTolerance && massResidual<balanceTolerance && energyResidual<balanceTolerance);

    // Restore in both directions. The CPU validates every Metal cell's
    // density and internal energy. Replaying the GPU step must be exact.
    cpu.restore(saved);
    check(cpu.checkpoint()==saved);
    const auto next=gpu.step(dt,actual);
    const auto final=gpu.checkpoint();
    auto invalid=saved;
    invalid.back()=std::numeric_limits<double>::quiet_NaN();
    try { gpu.restore(invalid); check(false); }
    catch (const std::invalid_argument&) {}
    check(gpu.checkpoint()==final);
    gpu.restore(reference);
    const auto uploaded=gpu.checkpoint();
    check(uploaded.size()==reference.size());
    for (size_t i=0;i<reference.size();++i)
        check(std::abs(uploaded[i]-reference[i])<=1.e-6*std::max(1.,std::abs(reference[i])));
    gpu.restore(saved);
    const auto replay=gpu.step(dt,actual);
    check(replay.mass==next.mass && replay.energy==next.energy && replay.jetJ==next.jetJ &&
          replay.outletPa==next.outletPa && replay.probes==next.probes &&
          replay.volumeRates==next.volumeRates && gpu.checkpoint()==final);

    // Longer API requests span several command buffers. The shared
    // endpoint must occur only once, including after an odd pass count.
    gpu.restore(rest);
    cpu.restore(rest);
    constexpr double duration=0.00425;
    const auto before=gpu.profile();
    const auto a=cpu.step(duration,initial), b=gpu.step(duration,initial);
    check(gpu.profile().submissions>before.submissions+1);
    for (size_t k=0;k<h.mouths.size();++k) {
        check(b.probes[k].size()==std::ceil(duration*sampleHz)+1 && a.probes[k].size()==b.probes[k].size());
        Error trace;
        for (size_t j=0;j<a.probes[k].size();++j) trace.add(a.probes[k][j],b.probes[k][j]);
        check(trace.relative()<signalTolerance);
    }
    Manifold sealed(dx,h.pipes,h.valves,{},Backend::metal,1,0,adaptive,local);
    Charges closed(h.valves.size(),cylinder());
    const auto quiet=sealed.step(dt,closed);
    check(quiet.probes.empty() && quiet.volumeRates.empty());
    for (size_t k=0;k<closed.size();++k)
        check(quiet.mass[k]==closed[k].mass && quiet.energy[k]==closed[k].energy && quiet.outletPa[k]==bar);
}
}

int main() {
    try {
        compare(false);
        compare(true);
        compare(true,true);
    }
    catch (const std::runtime_error& error) {
        if (std::string_view(error.what()).find("Metal unavailable")==std::string_view::npos) throw;
        std::cout<<"Metal manifold skipped, no compatible GPU\n";
        return 0;
    }
    std::cout<<"Uniform, adaptive and two-rate Metal manifolds passed for two banks, backflow, acoustic outputs, conservation and replay\n";
}
