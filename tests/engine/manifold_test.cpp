#include "cad/manifold.hpp"
#include <iostream>
#include <source_location>

namespace {
using cad::Vec3;
using cad::air::Manifold;
using Tube=Manifold::Tube;
using Port=Manifold::Port;
using Charge=Manifold::Charge;
constexpr auto failed="Unexpected exhaust manifold measurement";
constexpr auto passed="Manifolds passed wave travel, branch feedback, isolation, conservation, replay and WebGPU handoff";
constexpr double mm=1e-3, bar=1e5, spacing=12*mm, runner=1.4*spacing, collector=2.1*spacing;
constexpr double volume=500e-6, liftArea=250*mm*mm, gammaAir=1.4, inletK=298.15;
constexpr double high=3*bar, hot=700, ambient=bar;
constexpr double shortStep=1e-4, travel=1.3e-3, tolerance=2e-12, sampleHz=48000;
constexpr double nearSignal=20, farSignal=1;
constexpr Vec3 vertical{0,0,1}, longitudinal{0,1,0}, lateral{1,0,0};
constexpr Vec3 first{}, second=longitudinal*(10*spacing), isolated=lateral*(15*spacing);
constexpr Vec3 elbow=vertical*(6*spacing), branch=elbow+lateral*(6*spacing);
constexpr Vec3 upstream=branch-longitudinal*(3*spacing), downstream=branch+longitudinal*(27*spacing);
constexpr Vec3 exit2=isolated+vertical*(15*spacing);
const std::vector<Tube> tubes{{first,elbow,runner},{second,second+elbow,runner},
    {elbow,branch,runner},{second+elbow,second+branch,runner},
    {upstream,downstream,collector},{isolated,exit2,collector}};
const std::vector<Port> inlets{{first,vertical,runner},{second,vertical,runner},{isolated,vertical,collector}};
const std::vector<Port> outlets{{downstream,longitudinal,collector},{exit2,vertical,collector}};

void check(bool ok,std::source_location where=std::source_location::current()) {
    if (ok) return;
    std::cerr<<where.function_name()<<" line "<<where.line()<<'\n';
    throw std::runtime_error(failed);
}
void near(double a,double b,std::source_location where=std::source_location::current()) {
    check(std::abs(a-b)<=tolerance*std::max(std::abs(a),std::abs(b)),where);
}
template<class F> void rejects(F run) {
    try { run(); }
    catch (const std::exception&) { return; }
    check(false);
}
Charge cylinder(double pressure=ambient,double temperature=inletK,double area=0) {
    return {pressure*volume/(cad::air::gasConstant*temperature),pressure*volume/(gammaAir-1),volume,area};
}
double sum(const std::vector<double>& values) {
    double result=0;
    for (double v:values) result+=v;
    return result;
}

// The closest voxels of two separate pipes share a grid face. Neither
// grouping quiet cells nor responding to a pulse may bridge the wall.
void adjacentPipes(bool adaptive) {
    const auto other=lateral*((adaptive ? 5 : 3)*spacing);
    const auto length=vertical*((adaptive ? 24 : 9)*spacing);
    const auto radius=adaptive ? collector : 1.1*spacing;
    Manifold grid(spacing,{{first,length,radius},{other,other+length,radius}},
        {{first,vertical,radius},{other,vertical,radius}},
        {{length,vertical,radius},{other+length,vertical,radius}},Manifold::Backend::cpu,adaptive ? 1 : 4,0,adaptive);
    const auto result=grid.step(travel,{cylinder(high,hot,liftArea),cylinder()});
    check(result.outletPa.front()>ambient+nearSignal);
    check(*std::max_element(result.probes.front().begin(),result.probes.front().end())>farSignal);
    near(result.outletPa.back(),ambient);
    for (double gauge:result.probes.back()) near(gauge+ambient,ambient);
}

void adaptivePulse() {
    const auto end=vertical*(32*spacing);
    Manifold m(spacing,{{first,end,collector}},{{first,vertical,collector}},
        {{end,vertical,collector}},Manifold::Backend::cpu,1,0,true);
    const auto quiet=m.cells();
    const auto saved=m.checkpoint();
    // At rest each patch owns one volume. The phase and split flags precede
    // the two export totals and five conserved quantities per base cell.
    const auto phase=saved.size()-5*m.profile().baseCells-2-quiet-1;
    auto corrupt=[&](size_t index,double value) {
        auto invalid=saved;
        invalid.at(index)=value;
        rejects([&]{m.restore(invalid);});
        check(m.checkpoint()==saved);
    };
    corrupt(phase,-1);
    corrupt(phase,0.5);
    corrupt(phase+1,0); // Pinned port cells cannot merge.
    corrupt(phase+quiet,2);

    // Inject once, then close the valve and let the pulse leave the pipe.
    const auto pulse=m.step(shortStep,{cylinder(high,hot,liftArea)});
    const auto closed=Charge{pulse.mass.front(),pulse.energy.front(),volume,0};
    m.step(4*shortStep,{closed});
    check(m.cells()>quiet && m.cells()<=m.profile().maxCells);
    const auto decay=m.step(3*travel,{closed});
    const auto& gauge=decay.probes.front();
    check(*std::max_element(gauge.begin(),gauge.end())>nearSignal);
    check(m.cells()==quiet);
}

void twoRatePulse() {
    // A weak pulse leaves the mesh unchanged, so the only possible source
    // of a different internal pressure trace is coarse time integration.
    const auto end=vertical*(32*spacing);
    const std::vector<Tube> pipe{{first,end,collector}};
    const std::vector<Port> inlet{{first,vertical,collector}},outlet{{end,vertical,collector}};
    Manifold shared(spacing,pipe,inlet,outlet,Manifold::Backend::cpu,1,0,true);
    Manifold local(spacing,pipe,inlet,outlet,Manifold::Backend::cpu,1,0,true,true);
    constexpr double drive=0.001*bar;
    const auto source=cylinder(ambient+drive,inletK,liftArea);
    // Less than one CFL interval. Both solvers must reach the request
    // boundary with precisely one complete update and no pending flux.
    const auto firstShared=shared.step(1.e-6,{source});
    const auto firstLocal=local.step(1.e-6,{source});
    check(local.profile().substeps==1 && !local.profile().pairedSteps && !local.profile().skippedCoarseSteps);
    check(firstShared.mass==firstLocal.mass && firstShared.energy==firstLocal.energy);
    check(shared.adaptiveField()==local.adaptiveField());
    const auto charge=Charge{firstLocal.mass.front(),firstLocal.energy.front(),volume,liftArea};
    shared.step(4*shortStep,{charge});
    local.step(4*shortStep,{charge});
    check(!shared.profile().meshChanges && !local.profile().meshChanges);
    check(local.profile().skippedCoarseSteps>0);
    const auto a=shared.adaptiveField(),b=local.adaptiveField();
    check(a.size()==b.size());
    // This straight tube has no internal barriers. Only intact 2x2x2
    // volumes may advance at half rate. Clipped wall volumes stay fast.
    size_t eligible=0;
    for (size_t i=0;i<b.size();i+=7)
        if (b[i+3]==i/7 && b[i+4]==8) ++eligible;
    const auto p=local.profile();
    check(eligible>0 && eligible<p.activeCells-p.fineCells);
    check(p.skippedCoarseSteps==eligible*p.pairedSteps);
    check(p.substeps==shared.profile().substeps);
    double pressureDifference=0;
    for (size_t i=5;i<a.size();i+=7)
        pressureDifference=std::max(pressureDifference,std::abs(a[i]-b[i]));
    check(pressureDifference>1.e-6 && pressureDifference<drive);
}

void webgpuHandoff() {
    // The collectors' outermost voxels are adjacent but belong to separate
    // banks. Each bank fills half of the x-sorted CPU checkpoint.
    std::vector<Tube> pipes;
    std::vector<Port> valves,exits;
    for (int bank=0;bank<2;++bank) {
        const auto base=lateral*(5*bank*spacing);
        for (int i=0;i<4;++i) {
            const auto start=base+longitudinal*(8*i*spacing);
            pipes.push_back({start,start+elbow,runner});
            valves.push_back({start,vertical,runner});
        }
        const auto a=base+elbow-longitudinal*(3*spacing),b=base+elbow+longitudinal*(27*spacing);
        pipes.push_back({a,b,collector});
        exits.push_back({bank ? a : b,bank ? -longitudinal : longitudinal,collector});
    }
    Manifold m(spacing,pipes,valves,exits);
    auto grid=m.webgpuGrid();
    near(grid.dx,spacing);
    near(grid.volume,spacing*spacing*spacing);
    check(grid.links.size()==7*m.cells() && grid.cells.size()==8*m.cells() && grid.ports.size()==60);
    size_t start=0;
    for (size_t k=0;k<10;++k) {
        const auto p=&grid.ports[6*k];
        const auto r=k<8 ? runner : collector;
        check(p[0]==0 && p[1]==(k<8 ? 0 : k==8 ? 1 : -1) && p[2]==(k<8 ? 1 : 0));
        check(p[3]==float(std::numbers::pi*r*r) && p[4]==start && p[5]>0);
        for (size_t j=0;j<size_t(p[5]);++j) {
            const auto i=grid.indices.at(start++);
            check(i<m.cells());
            if (k<8) check(grid.links[7*i+6]==int(k));
            else check(grid.links[7*i+(k==8 ? 3 : 2)]==-1);
        }
    }
    check(start==grid.indices.size());
    for (size_t i=0;i<m.cells();++i) {
        const auto q=&grid.cells[8*i];
        check(q[0]==0 && q[1]==0 && q[2]==0 && q[3]==float(grid.density));
        check(std::abs(q[4])+std::abs(q[5])<1.e-6 && q[6]>300 && q[7]==1.f/q[3]);
        for (int f=0;f<6;++f) {
            const auto j=grid.links[7*i+f];
            check(j>=-2 && j<int(m.cells()));
            if (j<0) continue;
            check((i<m.cells()/2)==(size_t(j)<m.cells()/2));
            check(grid.links[7*j+(f^1)]==int(i));
        }
    }
    const auto rest=m.checkpoint();
    std::vector<Charge> charges(8,cylinder());
    charges.front()=cylinder(high,hot,liftArea);
    m.step(shortStep,charges);
    const auto pulse=m.webgpuGrid();
    check(pulse.cells[8*pulse.indices.front()+5]>nearSignal);
    m.restore(rest);
    m.loadWebgpu(pulse.cells,1.e-6,0.25);
    const auto mass=m.accountedMass(),energy=m.accountedEnergy();
    m.loadWebgpu(pulse.cells,-2.e-6,0.5);
    near(m.accountedMass(),mass-2.e-6);
    near(m.accountedEnergy(),energy+0.5);
    check(m.webgpuGrid().cells==pulse.cells);
    const auto saved=m.checkpoint();
    rejects([&]{m.loadWebgpu({},0,0);});
    rejects([&]{m.loadWebgpu(grid.cells,0,std::numeric_limits<double>::infinity());});
    grid.cells[grid.cells.size()-4]=-300000;
    rejects([&]{m.loadWebgpu(grid.cells,1,1);});
    grid.cells[grid.cells.size()-4]=0;
    grid.cells.back()=std::numeric_limits<float>::quiet_NaN();
    rejects([&]{m.loadWebgpu(grid.cells,0,0);});
    check(m.checkpoint()==saved);
    const auto continued=m.step(travel,charges);
    m.restore(saved);
    check(m.step(travel,charges).probes==continued.probes);
    rejects([&]{Manifold(spacing,tubes,inlets,outlets).webgpuGrid();});
    rejects([&]{Manifold(spacing,pipes,valves,exits,Manifold::Backend::cpu,4).webgpuGrid();});
}

void physics(unsigned width,bool adaptive=false,bool local=false) {
    const auto backend=adaptive ? Manifold::Backend::cpu : Manifold::Backend::automatic;
    Manifold m(spacing,tubes,inlets,outlets,backend,width,0,adaptive,local);
    check(m.backend()==Manifold::Backend::cpu);
    if (width>1 || adaptive) {
        Manifold full(spacing,tubes,inlets,outlets);
        if (width>1) check(m.cells()<full.cells());
        near(m.accountedMass(),full.accountedMass());
        near(m.accountedEnergy(),full.accountedEnergy());
        rejects([&]{m.restore(full.checkpoint());});
        rejects([&]{full.restore(m.checkpoint());});
    }
    std::vector<Charge> input{cylinder(high,hot),cylinder(),cylinder()};
    const auto rest=m.step(shortStep,input);
    near(rest.mass.front(),input.front().mass);
    near(rest.outletPa.front(),ambient);
    check(rest.probes.size()==outlets.size() && rest.probes[0].size()==std::ceil(shortStep*sampleHz)+1);
    for (const auto& mouth:rest.probes) for (double gauge:mouth) near(gauge+ambient,ambient);
    const auto mass=m.accountedMass()+sum(rest.mass),energy=m.accountedEnergy()+sum(rest.energy);
    auto pulse=[&](double dt) {
        auto r=m.step(dt,input);
        near(m.accountedMass()+sum(r.mass),mass);
        near(m.accountedEnergy()+sum(r.energy),energy);
        for (size_t k=0;k<input.size();++k) {
            input[k].mass=r.mass[k];
            input[k].energy=r.energy[k];
        }
        for (auto gauge:r.probes.back()) near(gauge+ambient,ambient);
        return r;
    };
    // Near the valve pressure rises first. No instantaneous propagation
    // through the elbow and collector to the open mouth.
    input.front().area=liftArea;
    const auto start=pulse(shortStep/width);
    check(start.mass.front()<rest.mass.front() && start.jetJ.front()>0);
    check(start.outletPa.front()>ambient+nearSignal);
    for (auto gauge:start.probes.front()) near(gauge+ambient,ambient);
    const auto saved=m.checkpoint();
    if (local) {
        // Mesh topology is identical but the stepping schedule belongs to
        // the saved run. Reject cross-restores without changing either run.
        Manifold shared(spacing,tubes,inlets,outlets,backend,1,0,true);
        const auto other=shared.checkpoint();
        rejects([&]{m.restore(other);});
        rejects([&]{shared.restore(saved);});
        check(m.checkpoint()==saved && shared.checkpoint()==other);
    }
    const auto before=input;
    const auto end=pulse(travel);
    const auto after=m.checkpoint();
    const auto steps=m.profile();
    if (local) {
        check(steps.pairedSteps>0 && 2*steps.pairedSteps<=steps.substeps);
        check(steps.skippedCoarseSteps>0 && 2*steps.skippedCoarseSteps<=steps.coarseCellSteps);
        check(steps.coarseCellSteps<steps.activeCellSteps);
    } else check(!steps.pairedSteps && !steps.skippedCoarseSteps);
    check(end.outletPa[1]>ambient+nearSignal);
    check(*std::max_element(end.probes.front().begin(),end.probes.front().end())>farSignal);
    near(rest.mass[1],end.mass[1]);
    // Open a second valve into the same header. The arriving wave now
    // pushes hot gas back into a previously quiescent charge.
    input[1].area=liftArea;
    const auto returning=pulse(shortStep);
    check(returning.mass[1]>end.mass[1] && returning.energy[1]>end.energy[1] && !returning.jetJ[1]);
    m.restore(saved);
    check(m.checkpoint()==saved);
    input=before;
    const auto again=pulse(travel);
    check(again.probes==end.probes && again.outletPa==end.outletPa && again.mass==end.mass && again.energy==end.energy);
    check(again.volumeRates==end.volumeRates && again.jetJ==end.jetJ);
    check(m.checkpoint()==after);
    Manifold sealed(spacing,tubes,inlets,{},Manifold::Backend::cpu,width,0,adaptive,local);
    rejects([&]{sealed.restore(saved);});
    // Same voxel count and order but different port indexing.
    auto swapped=inlets;
    std::swap(swapped[0],swapped[1]);
    Manifold changed(spacing,tubes,swapped,outlets,Manifold::Backend::cpu,width,0,adaptive,local);
    rejects([&]{changed.restore(saved);});
    rejects([&]{m.step(shortStep,{});});
    rejects([&]{m.step(0,input);});
    auto invalid=saved;
    invalid.back()=-1;
    rejects([&]{m.restore(invalid);});
    check(m.checkpoint()!=saved);
    auto missing=outlets;
    missing.front().center+=longitudinal*spacing;
    rejects([&]{Manifold malformed(spacing,tubes,inlets,missing);});
}
}
int main() {
    physics(1);
    physics(4);
    physics(1,true);
    physics(1,true,true);
    adjacentPipes(false);
    adjacentPipes(true);
    adaptivePulse();
    twoRatePulse();
    webgpuHandoff();
    rejects([]{Manifold m(spacing,tubes,inlets,outlets,Manifold::Backend::cpu,0);});
    rejects([]{Manifold m(spacing,tubes,inlets,outlets,Manifold::Backend::metal,4);});
    rejects([]{Manifold m(spacing,tubes,inlets,outlets,Manifold::Backend::cpu,1,0,false,true);});
    std::cout<<passed<<'\n';
}
