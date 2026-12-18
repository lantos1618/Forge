#include "MechanismTape.hpp"
#include "GasMicrophone.hpp"
#include <cassert>
#include <cstdio>

namespace {
using cad::mechanism::State;
constexpr int duration=12000, middle=duration/2;
constexpr std::size_t gridCells=23*23*28, channels=5, airSamples=480;
constexpr double ambient=1.e5;
constexpr auto success="Mechanism playback passed for live rewind, pending air, capture, reset, stress, chamber and air replay, microphone routing";
constexpr double initialMM=28,radiusMM=12,charge=2.5e5,step=0.001,ventRate=0.003;
constexpr unsigned gridWidth=3;
constexpr viewer::audio::Solid aluminium{2700,69.e9,0.33};
constexpr viewer::audio::Housing housing{0.012,0.002,0.060,0.006,0.03,aluminium,aluminium};
constexpr simd_float3 eye{0,-150,0},farEye{0,-1200,0};
constexpr double longBatch=3*step, shortBatch=step/4;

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
    probe.point={100,0,0};
    assert(!probe.read(state,eye).connected());
    probe.point={99,1,1};
    assert(probe.read(state,eye).pressure==charge);
    probe.listener=Listener::Camera;
    auto camera=probe.read(state,eye);
    assert(camera.pressure==0 && camera.gain>probe.read(state,farEye).gain);
    state.quickExhaust.emplace().ventFlow=ventRate;
    assert(probe.read(state,eye).flow==ventRate);
    air.field[(cells-1)*channels]=charge;
    assert(probe.read(state,eye).pressure>0);
}
}
int main() {
    transport();
    microphone();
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
        assert(tape.gas(j).size()==1 && tape.gas(j).front().pressure==state.joints.front().pressure);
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
