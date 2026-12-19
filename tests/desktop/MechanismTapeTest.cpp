#include "MechanismTape.hpp"
#include "GasMicrophone.hpp"
#include "GasCaptureTest.hpp"
#include "ValveAudio.hpp"
#include "cad/air_solver.hpp"
#include <cassert>
#include <cstdio>

namespace {
using cad::mechanism::State;
constexpr int duration=12000, middle=duration/2;
constexpr std::size_t gridCells=23*23*28, channels=5, airSamples=480;
constexpr double ambient=1.e5;
constexpr auto success="Mechanism playback passed for live rewind, pending air, capture, reset, stress, chamber and air replay, 3D camera pressure and independent audio clocks";
constexpr double initialMM=28,radiusMM=12,charge=2.5e5,step=0.001,ventRate=0.003;
constexpr unsigned gridWidth=3;
constexpr viewer::audio::Solid aluminium{2700,69.e9,0.33};
constexpr viewer::audio::Housing housing{0.012,0.002,0.060,0.006,0.03,aluminium,aluminium};
constexpr simd_float3 eye{0,-150,0},farEye{0,-1200,0};
constexpr simd_float3 solidEye{100,0,0},centreEye{99,1,1},adjacentEye{99,2,1};
constexpr double longBatch=3*step, shortBatch=step/4;
constexpr double slowRate=0.01;
constexpr std::size_t subSampleTicks=4;
constexpr unsigned soundWidth=7,soundPlane=soundWidth*soundWidth,soundCells=soundPlane*soundWidth;
constexpr unsigned sourceCell=soundPlane/2,micCell=sourceCell+soundPlane*4,soundSteps=80;
constexpr double spacing=0.01,bore=2*spacing,airGamma=1.4,roomK=293.15,perturbationPa=5;
constexpr double perturbationJ=perturbationPa*spacing*spacing*spacing/(airGamma-1);
constexpr double pressureJumpPa=300, pilotDischarge=0.035, residualLimit=1.e-5;
constexpr double overloadPa=30000, overloadFlow=0.35;
constexpr std::size_t releaseFrames=960, onFrames=96, beforeEdge=19;
constexpr std::array<std::size_t,5> chunks{1,33,57,2,97};
constexpr cad::air::Outlet duct{{},{1,2,3},spacing,soundWidth,soundWidth};
constexpr cad::chamber::Spec quietAir{bore,spacing,ambient,ambient,airGamma,roomK};
constexpr cad::qev::Flux pulseInAir{0,perturbationJ,0};
bool quiet(const std::vector<float>& samples) {
    return !samples.empty() && std::all_of(samples.begin(),samples.end(),[](float v){return v==0;});
}

void transport() {
    using Timeline=viewer::MechanismTimeline;
    Timeline session;
    const auto& history=session.tape();
    auto publish=[&](double time) {
        auto sample=std::make_shared<State>();
        sample->joints.emplace_back().pressure=ambient+time;
        const cad::mechanism::GasSample trace{step,0,ambient+time};
        session.append(time,sample,{&trace,1});
        return sample;
    };
    publish(0);
    publish(step);
    auto head=publish(longBatch);
    assert(session.isLive() && !session.capturing() && !session.captured());
    assert(history.nearest(step+shortBatch)==1 && history.nearest(longBatch-shortBatch)==2);
    assert(history.indexAt(longBatch-shortBatch)==1);
    session.seek(0);
    assert(!session.isLive() && !session.isBaked());
    session.seek(1);
    assert(session.index()==1 && session.tape().gas(1).front().pressure==ambient+step);

    // One final asynchronous step can land after review starts. It cannot
    // shift the visible samples, or disappear when returning to live.
    auto completed=publish(longBatch+step);
    assert(session.index()==1 && history.size()==3 && &history.state(2)==head.get());
    session.seek(history.size()-1);
    assert(session.isLive() && history.size()==4 && &history.state(session.index())==completed.get());

    session.startCapture(completed);
    publish(longBatch+2*step);
    session.seek(0);
    session.reviewCapture();
    assert(!session.capturing() && session.isBaked() && !session.isLive());
    const auto& take=session.tape();
    assert(&take!=&history && session.captured()==2 && &take.state(0)==completed.get());
    session.seek(take.size()-1);
    assert(session.isBaked() && session.index()==1);
    session.latest();
    assert(session.isLive() && &session.tape()==&history);
    for (int i=1;i<=duration;++i) publish(i);
    assert(history.size()<duration && history.time(0)>0 && history.time(session.index())==duration);
    for (std::size_t i=1;i<history.size();++i) {
        assert(history.time(i)==history.time(i-1)+1);
        assert(history.gas(i).front().pressure==history.state(i).joints.front().pressure);
    }
    assert(session.captured()==2 && &take.state(0)==completed.get());

    // Restart keeps a finished take, but re-arms a capture that is in
    // progress. Replacing the model must discard both and all pending work.
    session.reset(Timeline::Reset::Restart);
    assert(!history.size() && session.captured()==2);
    session.startCapture(publish(0));
    publish(step);
    session.reset(Timeline::Reset::Restart);
    assert(session.capturing() && !session.captured() && !history.size());
    publish(0);
    publish(step);
    session.seek(0);
    publish(longBatch);
    session.reset(Timeline::Reset::Replace);
    session.latest();
    assert(!history.size() && !session.captured() && !session.capturing() && session.isLive());
}
void valveAudio() {
    using namespace viewer::audio;
    // A fixed pressure and a steady pilot flow cannot generate a tone.
    // Integrate a short pulse and check that no DC remains after decay.
    ExteriorMicrophone mic;
    mic.reset(pressureJumpPa,pilotDischarge);
    assert(mic.sample(pressureJumpPa,pilotDischarge)==0);
    mic.reset(0,0);
    std::vector<float> pcm;
    double sum=0,peak=0;
    for (size_t i=0;i<sampleRate;++i) {
        const double value=mic.sample(i<onFrames ? pressureJumpPa : 0,i<onFrames ? pilotDischarge : 0);
        assert(std::isfinite(value) && std::abs(value)<=1);
        if (i<releaseFrames) pcm.push_back(float(value));
        sum+=value;
        peak=std::max(peak,std::abs(value));
    }
    assert(peak>0 && std::abs(sum)<residualLimit);

    // Limiting can change the integral of an overloaded pulse. Check
    // headroom and recovery separately from the filter's DC response.
    mic.reset(0,0);
    double tail=0;
    for (size_t i=0;i<sampleRate;++i) {
        tail=mic.sample(i<onFrames ? overloadPa : 0,i<onFrames ? overloadFlow : 0);
        assert(std::isfinite(tail) && std::abs(tail)<1);
        if (!i) assert(std::abs(tail)>peak);
    }
    assert(std::abs(tail)<residualLimit);

    // An applied switch can coincide with a solver interval too short
    // to emit any PCM. Even if the device polls between every call, the
    // vent onset reaches it in one continuous, unwarped buffer.
    Queue output;
    ValveAudio valve;
    std::array<float,beforeEdge> supply{};
    assert(!valve.observe(true,supply,&output));
    assert(valve.send(output,supply));
    assert(valve.observe(false,{},&output));
    assert(output.pull(supply.data(),supply.size())==supply.size());
    std::vector<float> actual(releaseFrames);
    size_t at=0,index=0;
    while (at<pcm.size()) {
        const auto block=std::span(pcm).subspan(at,std::min(chunks[index++%chunks.size()],pcm.size()-at));
        assert(!valve.observe(false,block,&output));
        assert(valve.send(output,block));
        assert(output.pull(actual.data(),actual.size())==0);
        at+=block.size();
    }
    assert(valve.flush(output));
    assert(output.pull(actual.data(),actual.size())==pcm.size() && actual==pcm);
    assert(std::ranges::equal(valve.release(),pcm));
    valve.observe(true,{},&output);
    assert(std::ranges::equal(valve.release(),pcm));
    valve.observe(false,{},&output);
    assert(valve.release().empty());
}
void microphone() {
    using namespace viewer::audio;
    State state;
    state.bodies.emplace_back();
    state.joints.emplace_back().pressure=charge;
    Probe probe;
    probe.bores.push_back({{0,0,{},{0,0,1},{0,-1,0},radiusMM},initialMM});
    assert(probe.read(state,eye).medium==Medium::Sealed);
    probe.listener=Listener::Attached;
    auto inside=probe.read(state,eye);
    assert(inside.pressure==charge && inside.mm.z==initialMM/2);
    probe.listener=Listener::Point;
    probe.point=inside.mm;
    assert(probe.read(state,eye).pressure==charge);
    probe.point.x=radiusMM;
    assert(!probe.read(state,eye).connected());
    GasSignal signal;
    signal.reset(inside);
    std::vector<float> pcm;
    signal.append(pcm,inside,step);
    assert(!pcm.empty() && std::all_of(pcm.begin(),pcm.end(),[](float v){return v==0;}));
    // Equal frame endpoints can conceal a pressure pulse between them.
    const GasSample pulse[]={{0,0,charge},{step/2,0,ambient},{step,0,charge}};
    ChamberLog log;
    log.add(0,pulse);
    pcm.clear();
    signal.interval(pcm,inside,pulse,step,step);
    assert(log.listen(0)->pcm==pcm);
    assert(pcm.size()==step*sampleRate && *std::min_element(pcm.begin(),pcm.end())<0);

    GasTrack synced,physical;
    synced.prime(inside,probe,state,0);
    physical.prime(inside,probe,state,0);
    const auto slow=synced.advance(inside,state,pulse,step,step,step/slowRate);
    const auto natural=physical.advance(inside,state,pulse,step,step,step);
    assert(natural.size()==step*sampleRate && slow.size()==step*sampleRate/slowRate);
    assert(std::equal(natural.begin(),natural.end(),pcm.begin(),pcm.end()));
    assert(synced.history.snapshot()->endMs()==physical.history.snapshot()->endMs());

    // A playback-rate change must not drop the fractional physical phase
    // accumulated by a succession of short solver ticks.
    const double dt=1./(subSampleTicks*sampleRate);
    for (std::size_t i=1;i<=subSampleTicks;++i) {
        const auto block=physical.advance(inside,state,{},step+i*dt,dt,dt);
        assert(block.size()==(i==subSampleTicks));
    }
    const auto recording=physical.history.snapshot();
    assert(recording->pcm.size()==natural.size()+1 && recording->intervals.size()==2);
    assert(recording->intervals.front().end==recording->intervals.back().start);
    Queue queue;
    std::vector<float> output(recording->pcm.size());
    assert(queue.push(recording->pcm));
    assert(queue.pull(output.data(),output.size())==0);
    queue.flush();
    assert(queue.pull(output.data(),output.size())==output.size() && output==recording->pcm);
    assert(queue.pull(output.data(),output.size())==0);

    // Static charge is quiet. A pressure impulse entirely between visible
    // frames must reach the camera through a configured pressure shell.
    probe.listener=Listener::Camera;
    probe.bores.front().housing=housing;
    const auto shell=probe.read(state,eye);
    assert(shell.medium==Medium::Housing && shell.connected());
    assert(shell.gain>probe.read(state,farEye).gain);
    signal.reset(shell,probe,state);
    pcm.clear();
    signal.interval(pcm,shell,{},step,step,&state);
    assert(!pcm.empty() && std::all_of(pcm.begin(),pcm.end(),[](float v){return v==0;}));
    auto reference=shell;
    reference.gain=1;
    signal.reset(reference,probe,state);
    pcm.clear();
    signal.interval(pcm,reference,pulse,step,step,&state);
    assert(std::any_of(pcm.begin(),pcm.end(),[](float v){return v!=0;}));
    const auto preview=log.listen(0,housing);
    assert(preview && preview->pcm==pcm && preview->pcm!=log.listen(0)->pcm);
    signal.reset(shell,probe,state);
    pcm.clear();
    signal.interval(pcm,shell,pulse,step,step,&state);
    for (std::size_t i=0;i<pcm.size();++i)
        assert(std::abs(pcm[i]-preview->pcm[i]*shell.gain)<=std::numeric_limits<float>::epsilon());
    probe.listener=Listener::Point;
    // A rotated air domain, one charged interior cell and a blocked cell.
    auto& air=state.air.emplace();
    air.ambient=ambient;
    air.grid={gridWidth,gridWidth,step,{0.1,0,0},{{{0,1,0},{-1,0,0},{0,0,1}}}};
    const auto cells=gridWidth*gridWidth*gridWidth;
    air.field.resize(cells*channels,1);
    for (unsigned i=0;i<cells;++i) air.field[i*channels]=ambient;
    air.field[cells/2*channels]=charge;
    air.field[viewer::air::densityIndex]=0;
    probe.point=solidEye;
    assert(!probe.read(state,eye).connected());
    probe.point=centreEye;
    assert(probe.read(state,eye).pressure==charge);
    probe.listener=Listener::Camera;
    auto camera=probe.read(state,eye);
    assert(camera.pressure==0 && camera.gain>probe.read(state,farEye).gain);
    state.quickExhaust.emplace().ventFlow=ventRate;
    probe.pilot=0;
    assert(probe.read(state,eye).flow==ventRate);
    air.field[(cells-1)*channels]=charge;
    assert(probe.read(state,eye).pressure>0);

    // Both boundary and pilot are active. A camera inside the grid must
    // hear neither source, even with a shell excited between snapshots.
    const auto solid=probe.read(state,solidEye),centre=probe.read(state,centreEye),adjacent=probe.read(state,adjacentEye);
    assert(solid.medium==Medium::Solid && !solid.connected());
    assert(centre.medium==Medium::Air && centre.pressure==charge && centre.gain==1 && !centre.flow);
    assert(centre.cell==cells/2 && centre.joint==noJoint);
    assert(adjacent.pressure==ambient && !centre.sameSource(adjacent));
    assert(camera.medium==Medium::Exterior && camera.cell==outsideGrid);
    signal.reset(centre,probe,state);
    pcm.clear();
    signal.interval(pcm,centre,pulse,step,step,&state);
    signal.interval(pcm,solid,pulse,step,step,&state);
    signal.interval(pcm,adjacent,pulse,step,step,&state);
    assert(quiet(pcm));
    // Traversing a cell edge never drops a fractional microphone sample.
    pcm.clear();
    for (std::size_t i=0;i<subSampleTicks;++i) signal.append(pcm,i%2 ? centre : adjacent,dt);
    assert(pcm.size()==1 && quiet(pcm));
    signal.interval(pcm,probe.read(state,eye),pulse,step,step,&state);
    assert(!quiet(pcm));

    viewer::MechanismTape tape;
    tape.append(0,std::make_shared<State>(state));
    air.field[centre.cell*channels]=ambient;
    tape.append(step,std::make_shared<State>(state),pulse);
    const auto cameraTake=renderGasRecording(tape,probe,centreEye,1);
    assert(cameraTake && !quiet(cameraTake->pcm));
    assert(quiet(renderGasRecording(tape,probe,solidEye,1)->pcm));
    assert(quiet(renderGasRecording(tape,probe,adjacentEye,1)->pcm));
    probe.listener=Listener::Point;
    assert(cameraTake->pcm==renderGasRecording(tape,probe,eye,1)->pcm);
}

// Use an actual low-amplitude pressure disturbance in a rotated air grid.
// The mic must stay quiet until the propagated signal reaches its cell.
void resolvedCamera() {
    using namespace viewer::audio;
    cad::air::Domain domain{duct,bore,quietAir};
    const std::vector<cad::BodyId> fluid(soundCells,cad::air::fluid);
    const std::array<cad::BodyId,3> open{cad::air::fluid,cad::air::fluid,cad::air::fluid};
    domain.geometry(fluid,std::vector(soundCells,open));
    domain.begin();
    Probe probe;
    State state;
    const auto listener=viewer::air::vector(domain.center(micCell))*viewer::air::millimetres;
    viewer::MechanismTape tape;
    auto publish=[&](double time) {
        state.air=domain.snapshot();
        tape.append(time,std::make_shared<State>(state));
        const auto sample=probe.read(state,listener);
        assert(sample.medium==Medium::Air && sample.cell==micCell);
        assert(sample.pressure==float(domain.pressureAt(micCell)));
        return sample;
    };
    GasTrack live;
    live.prime(publish(0),probe,state,0);
    double time=0;
    for (unsigned i=0;i<soundSteps;++i) {
        const double dt=domain.stableStep();
        domain.advance(dt,i ? cad::qev::Flux{} : pulseInAir);
        time+=dt;
        const auto sample=publish(time);
        if (!i) assert(domain.pressureAt(sourceCell)>ambient && sample.pressure==ambient);
        live.advance(sample,state,{},time,dt,dt);
    }
    const auto replay=renderGasRecording(tape,probe,listener,1);
    assert(replay && !quiet(replay->pcm) && replay->pcm==live.history.snapshot()->pcm);
}
}
int main() {
    checkGasCapture();
    valveAudio();
    transport();
    microphone();
    resolvedCamera();
    viewer::MechanismTape tape;
    for (int i=0;i<=duration;++i) {
        auto sample=std::make_shared<State>();
        sample->bodies.emplace_back().translation.x=i;
        sample->joints.emplace_back().pressure=ambient+i;
        sample->coils.emplace_back().stress=i;
        const cad::mechanism::GasSample trace{1,0,ambient+i};
        tape.append(i,std::move(sample),{&trace,1});
    }
    const auto last=tape.size()-1;
    assert(last<duration && tape.time(0)==0 && tape.time(last)==duration);
    assert(tape.indexAt(-1)==0 && tape.indexAt(duration+1)==last);
    const auto i=tape.indexAt(middle);
    assert(tape.time(i)<=middle && tape.time(i+1)>middle);
    for (std::size_t j=0;j<=last;++j) {
        const auto& state=tape.state(j);
        assert(tape.indexAt(tape.time(j))==j);
        assert(state.bodies.front().translation.x==tape.time(j));
        assert(state.joints.front().pressure==ambient+tape.time(j));
        assert(!tape.gas(j).empty() && tape.gas(j).back().pressure==state.joints.front().pressure);
        assert(state.coils.front().stress==tape.time(j));
    }
    tape.clear();
    assert(!tape.size());
    auto first=std::make_shared<State>();
    first->air.emplace().field.resize(gridCells*channels);
    tape.append(0,first);
    viewer::MechanismTimeline air;
    air.append(0,first);
    for (std::size_t j=1;j<airSamples;++j) {
        auto sample=std::make_shared<State>(*first);
        sample->air->field.front()=float(j);
        air.append(j,sample);
        tape.append(j,std::move(sample));
    }
    assert(&tape.state(0)==first.get() && tape.size()<airSamples);
    assert(tape.state(tape.size()-1).air->field.front()==airSamples-1);
    assert(air.tape().size()<airSamples && air.tape().time(0)>0);
    assert(air.tape().state(air.index()-1).air->field.front()==airSamples-2);
    std::puts(success);
}
