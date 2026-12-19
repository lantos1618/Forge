#pragma once
#include "AirDisplay.hpp"
#include "ExteriorMicrophone.hpp"
#include "HousingRadiation.hpp"
#include "MechanismTape.hpp"
#include "PressureScale.hpp"
#include "cad/mechanism.hpp"
#include <limits>

namespace viewer::audio {
using GasState=cad::mechanism::State;
using GasSample=cad::mechanism::GasSample;
enum class Listener { Camera, Attached, Point };
enum class Medium { Sealed, Housing, Exterior, Chamber, Air, Solid, Unavailable };
constexpr auto noJoint=std::numeric_limits<std::size_t>::max();
constexpr auto outsideGrid=std::numeric_limits<std::size_t>::max();
constexpr double centreFraction=0.5;
constexpr double maxAudioSeconds=60, maxLiveChunk=0.1;
constexpr double recentSeconds=4,roundingTolerance=1e-9;
constexpr std::size_t recentLimit=128*1024;

struct Reading {
    Medium medium{};
    simd_float3 mm{};
    double pressure{}, flow{}, gain=1;
    std::size_t joint=noJoint;
    std::size_t cell=outsideGrid;
    double surfaceGain=1;
    bool connected() const { return medium!=Medium::Unavailable && medium!=Medium::Sealed && medium!=Medium::Solid; }
    bool sameSource(const Reading& other) const {
        return medium==other.medium && joint==other.joint && cell==other.cell;
    }
};

struct Bore {
    pressure::Cylinder cylinder;
    double initialMM;
    Housing housing{};
    Reading sample(const GasState& state,const simd_float3 *point=nullptr) const {
        const auto& b=state.bodies[cylinder.body];
        const auto& j=state.joints[cylinder.joint];
        const auto q=b.rotation;
        const auto rotation=simd_quaternion(float(q.x),float(q.y),float(q.z),float(q.w));
        const auto base=simd_act(rotation,cylinder.base)+air::vector(b.translation)*air::millimetres;
        const auto axis=simd_act(rotation,cylinder.axis);
        const auto length=initialMM+j.position*pressure::mmPerMetre;
        if (point) {
            const auto delta=*point-base;
            const float distance=simd_dot(delta,axis);
            if (distance<0 || distance>=length || simd_length(delta-axis*distance)>=cylinder.radius)
                return {Medium::Unavailable,*point};
        }
        const auto pos=point ? *point : base+axis*float(length*centreFraction);
        return {Medium::Chamber,pos,j.pressure,0,1,cylinder.joint};
    }
};

// A point has to actually be in fluid. Never move a probe across a wall
// to a nearby live cell. Use the same rotated cell basis as the renderer.
inline Reading pointInGrid(const cad::air::State& airState,simd_float3 mm) {
    const auto& g=airState.grid;
    if (!(g.spacing>0 && std::isfinite(g.spacing))) return {Medium::Unavailable,mm};
    const auto delta=mm/air::millimetres-air::vector(g.first);
    const unsigned shape[]={g.width,g.width,g.depth};
    std::size_t i=0,stride=1;
    for (std::size_t a=0;a<g.axes.size();++a) {
        const double n=std::floor(simd_dot(delta,air::vector(g.axes[a]))/g.spacing+centreFraction);
        if (!(n>=0 && n<shape[a])) return {Medium::Unavailable,mm};
        i+=std::size_t(n)*stride;
        stride*=shape[a];
    }
    const auto field=i*air::fieldsPerCell;
    // Retain the cell index even if a moving solid occupies it. Only an
    // out-of-bounds camera is eligible for the exterior listening estimate.
    if (field+air::densityIndex>=airState.field.size() || !std::isfinite(airState.field[field]))
        return {.medium=Medium::Unavailable,.mm=mm,.cell=i};
    if (!(airState.field[field+air::densityIndex]>0))
        return {.medium=Medium::Solid,.mm=mm,.cell=i};
    return {.medium=Medium::Air,.mm=mm,.pressure=airState.field[field],.cell=i};
}

// Mean gauge pressure on the open sides and top of the exterior solver.
// Omit the inlet plane. The receiver can be at high pressure while the
// external boundary stays silent. This is a near-field listening estimate.
inline double boundaryPressure(const cad::air::State& state) {
    const unsigned w=state.grid.width,d=state.grid.depth;
    if (!w || !d || state.field.size()!=std::size_t(w)*w*d*air::fieldsPerCell) return 0;
    double sum=0;
    unsigned count=0;
    auto face=[&](unsigned x,unsigned y,unsigned z) {
        const auto i=(x+w*(y+w*z))*air::fieldsPerCell;
        if (state.field[i+air::densityIndex]>0) {
            sum+=state.field[i]-state.ambient;
            ++count;
        }
    };
    for (unsigned j=0;j<w;++j) {
        for (unsigned i=0;i<w;++i) face(i,j,d-1);
        for (unsigned k=0;k<d;++k) {
            face(0,j,k); face(w-1,j,k); face(j,0,k); face(j,w-1,k);
        }
    }
    return count ? sum/count : 0;
}

struct Probe {
    std::vector<Bore> bores;
    Listener listener=Listener::Camera;
    std::size_t bore{};
    simd_float3 point{},outlet{};
    std::size_t pilot=noJoint;

    Reading read(const GasState& state,simd_float3 eye) const {
        if (listener==Listener::Attached) return bores.at(bore).sample(state);
        if (listener==Listener::Point) {
            for (const auto& b:bores) {
                const auto r=b.sample(state,&point);
                if (r.connected()) return r;
            }
            return state.air ? pointInGrid(*state.air,point) : Reading{Medium::Unavailable,point};
        }
        if (state.air) {
            const auto local=pointInGrid(*state.air,eye);
            if (local.cell!=outsideGrid) return local;
        }
        if (!state.quickExhaust && !state.air) {
            for (const auto& b:bores) if (b.housing.valid()) {
                const auto distance=simd_distance(eye,b.sample(state).mm)/air::millimetres;
                return {Medium::Housing,eye,0,0,cameraGain(distance)};
            }
            return {Medium::Sealed,eye};
        }
        // The pilot exhaust is an independent port to atmosphere. It
        // bypasses the exterior mesh even when the main receiver is shut.
        double vent=state.quickExhaust ? state.quickExhaust->ventFlow : 0;
        if (!state.air && state.quickExhaust) vent+=state.quickExhaust->exhaustFlow;
        const double gain=cameraGain(simd_distance(eye,outlet)/air::millimetres);
        Reading r{Medium::Exterior,eye,state.air ? boundaryPressure(*state.air) : 0,vent,gain,state.air ? pilot : noJoint};
        if (state.air) {
            // Approximate the open surface by the lateral radius of the
            // outlet grid and spread its pressure to the reference mic.
            const auto& g=state.air->grid;
            r.surfaceGain=std::min(1.,g.width*g.spacing*centreFraction/referenceDistanceM);
        }
        return r;
    }
};

// Simulation seconds are distinct from listening seconds. Keep fractional
// frames across short batches, and never turn a source change into an impulse.
class GasSignal {
    Reading last;
    PressureFilter pressure;
    ExteriorMicrophone exterior;
    struct Wall { std::size_t joint; WallSignal voice; };
    std::vector<Wall> walls;
    double carry{};
    void prime(Reading r) {
        last=r;
        pressure.reset(r.pressure);
        exterior.reset(r.pressure*r.surfaceGain,r.flow);
    }
public:
    void reset(Reading r) {
        walls.clear();
        prime(r);
        carry=0;
    }
    void reset(Reading r,const Probe& probe,const GasState& state) {
        reset(r);
        if (probe.listener!=Listener::Camera) return;
        for (const auto& b:probe.bores) if (b.housing.valid()) {
            const auto joint=b.cylinder.joint;
            walls.push_back({joint,{}});
            walls.back().voice.reset(b.housing,state.joints.at(joint).pressure);
        }
    }
    void append(std::vector<float>& pcm,Reading next,double wallSeconds) {
        if (!(wallSeconds>0 && wallSeconds<=maxAudioSeconds)) return;
        // A camera crossing a cell boundary must not turn a static spatial
        // gradient into a pressure pulse, or lose its partial sample clock.
        if (!next.sameSource(last)) prime(next);
        const double span=wallSeconds*sampleRate, end=carry+span;
        const auto count=std::size_t(end+roundingTolerance);
        for (std::size_t i=0;i<count;++i) {
            const double t=std::min(1.,(i+1-carry)/span);
            const auto p=std::lerp(last.pressure,next.pressure,t);
            float sample=0;
            if (next.medium==Medium::Exterior) {
                const double flow=std::lerp(last.flow,next.flow,t);
                sample=float(exterior.sample(p*next.surfaceGain,flow)*std::lerp(last.gain,next.gain,t));
            } else if (next.connected()) sample=pressure.sample(p);
            pcm.push_back(sample);
        }
        carry=std::max(0.,end-count);
        last=next;
    }
    void interval(std::vector<float>& pcm,Reading end,std::span<const GasSample> trace,
                  double seconds,double wallSeconds,const GasState *state=nullptr) {
        const auto start=pcm.size();
        const double phase=carry;
        double previous=0;
        const auto initial=last;
        if (!trace.empty() && end.joint!=noJoint && initial.sameSource(end)) {
            // When a capture thins out older frames, keep the surviving
            // substeps next to their actual endpoint.
            const auto gap=seconds-trace.back().seconds;
            for (const auto& s:trace) {
                const auto at=std::min(seconds,gap+s.seconds);
                if (s.joint!=end.joint || !(at>previous)) continue;
                auto r=end;
                if (end.medium==Medium::Chamber) r.pressure=s.pressure;
                else {
                    r.flow=s.ventFlow;
                    r.pressure=std::isfinite(s.exteriorPa) ? s.exteriorPa :
                        std::lerp(initial.pressure,end.pressure,at/seconds);
                    r.gain=std::lerp(initial.gain,end.gain,at/seconds);
                }
                append(pcm,r,wallSeconds*((at-previous)/seconds));
                previous=at;
            }
        }
        if (seconds>previous) append(pcm,end,wallSeconds*((seconds-previous)/seconds));
        if (!state || !(seconds>0 && wallSeconds>0 && wallSeconds<=maxAudioSeconds)) return;
        // Keep the shell integrator current for a return to the exterior,
        // but never mix it into a local air pressure reading or a solid.
        const double shellGain=end.medium==Medium::Housing || end.medium==Medium::Exterior ? end.gain : 0;
        for (auto& wall:walls) {
            const auto audio=std::span(pcm).subspan(start);
            const double frames=wallSeconds*sampleRate;
            double elapsed=0;
            size_t index=0;
            auto segment=[&](double time,double pa) {
                if (!(time>elapsed)) return;
                const auto limit=time>=seconds ? audio.size() :
                    std::min(audio.size(),size_t(phase+frames*(time/seconds)+roundingTolerance));
                wall.voice.mix(audio.subspan(index,limit-index),phase+frames*(elapsed/seconds)-index,
                               frames*((time-elapsed)/seconds),time-elapsed,pa,shellGain,
                               end.medium==Medium::Housing ? WallSignal::isolatedPa : WallSignal::mixedPa);
                index=limit;
                elapsed=time;
            };
            for (const auto& s:trace) if (s.joint==wall.joint)
                segment(std::min(seconds,(seconds-trace.back().seconds)+s.seconds),s.pressure);
            segment(seconds,state->joints.at(wall.joint).pressure);
        }
    }
};

// Re-probe retained air snapshots at one world position. Camera moves
// rebuild only when the chosen grid cell changes.
inline Recording renderGasRecording(const MechanismTape& tape,const Probe& probe,simd_float3 eye,double scale) {
    if (tape.size()<2) return {};
    const double start=tape.time(0),end=tape.time(tape.size()-1);
    if (!(end>start)) return {};
    // Keep playback memory bounded even for a long capture at 0.0001×.
    const double rate=std::max(scale,(end-start)/maxAudioSeconds);
    GasSignal signal;
    auto result=std::make_shared<Track>();
    result->pcm.reserve(std::size_t((end-start)*sampleRate/rate));
    auto first=probe.read(tape.state(0),eye);
    first.gain=1;
    signal.reset(first,probe,tape.state(0));
    for (std::size_t i=1;i<tape.size();++i) {
        const auto dt=tape.time(i)-tape.time(i-1);
        auto next=probe.read(tape.state(i),eye);
        // Baked camera motion is applied at the output mixer on each tick.
        next.gain=1;
        signal.interval(result->pcm,next,tape.gas(i),dt,dt/rate,&tape.state(i));
    }
    if (result->pcm.empty()) return {};
    result->intervals.push_back({start*msPerSecond,end*msPerSecond,0,result->pcm.size()});
    return result;
}

// Keep the filter, fractional sample phase and timestamps together for each
// listening speed. A slow live tick may advance by less than one PCM sample.
struct GasTrack {
    GasSignal signal;
    History history;
    double startMs{};

    void prime(Reading r,const Probe& probe,const GasState& state,double seconds) {
        signal.reset(r,probe,state);
        startMs=seconds*msPerSecond;
    }
    std::span<const float> advance(Reading end,const GasState& state,std::span<const GasSample> trace,
                                   double seconds,double dt,double listeningSeconds) {
        std::vector<float> pcm;
        signal.interval(pcm,end,trace,dt,listeningSeconds,&state);
        if (pcm.empty()) return {};
        const double endMs=seconds*msPerSecond;
        const bool added=history.append(startMs,endMs,pcm);
        startMs=endMs;
        history.discardBefore((seconds-recentSeconds)*msPerSecond);
        return added ? history.lastBlock() : std::span<const float>{};
    }
};

// A brief pressure log allows a true-speed listen after a slow or already
// completed stroke, even when the camera was selected during the run.
class ChamberLog {
    std::deque<GasSample> log;
public:
    void clear() { log.clear(); }
    void add(double start,std::span<const GasSample> trace) {
        for (auto sample:trace) {
            sample.seconds+=start;
            log.push_back(sample);
        }
        while (log.size()>recentLimit || (!log.empty() && log.front().seconds<log.back().seconds-recentSeconds))
            log.pop_front();
    }
    bool ready() const { return !log.empty() && log.back().seconds>log.front().seconds; }
    Recording listen(std::size_t joint,const Housing& housing={}) const {
        GasSignal signal;
        WallSignal wall;
        std::vector<float> pcm;
        double first=0,previous=-1;
        for (const auto& sample:log) {
            if (sample.joint!=joint) continue;
            Reading r{Medium::Chamber,{},sample.pressure,0,1,joint};
            if (previous<0) {
                first=sample.seconds;
                signal.reset(r);
                wall.reset(housing,sample.pressure);
            } else if (wall.solver.enabled()) {
                const double dt=sample.seconds-previous;
                const double phase=(previous-first)*sampleRate-pcm.size();
                const auto start=pcm.size();
                pcm.resize(size_t((sample.seconds-first)*sampleRate+roundingTolerance));
                wall.mix(std::span(pcm).subspan(start),phase,dt*sampleRate,dt,sample.pressure,1,WallSignal::isolatedPa);
            } else signal.append(pcm,r,sample.seconds-previous);
            previous=sample.seconds;
        }
        return recorded(std::move(pcm));
    }
};
} // namespace viewer::audio
