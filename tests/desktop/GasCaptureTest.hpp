#pragma once
#include "GasMicrophone.hpp"
#include <cassert>

inline void checkGasCapture() {
    using namespace viewer::audio;
    constexpr std::size_t batches=1703, cells=23*23*28;
    constexpr double start=0.25, tick=1./1024, ambient=1.e5, pulse=200;
    constexpr double pitch=0.003;
    constexpr simd_float3 eye{0,-150,0};
    constexpr std::size_t pilot=0, cylinder=1;
    auto state=std::make_shared<GasState>();
    auto& air=state->air.emplace();
    air.grid={1,1,pitch,{},{{{1,0,0},{0,1,0},{0,0,1}}}};
    air.ambient=ambient;
    air.field.resize(viewer::air::fieldsPerCell);
    air.field.front()=ambient;
    air.field[viewer::air::densityIndex]=1;
    auto large=std::make_shared<GasState>(*state);
    large->air->field.reserve(cells*viewer::air::fieldsPerCell);

    // Same two-joint trace and scene. Reserving a larger air buffer
    // forces several passes of frame thinning in the second tape.
    viewer::MechanismTape dense,thinned;
    double time=start;
    dense.append(time,state);
    thinned.append(time,large);
    for (std::size_t i=1;i<=batches;++i) {
        const double dt=tick*(1+i%2);
        const double peak=i==1 ? pulse : 0;
        const GasSample trace[]={{dt/2,pilot,ambient+peak,0,peak},{dt/2,cylinder,ambient},
                                 {dt,pilot,ambient,0,0},{dt,cylinder,ambient}};
        time+=dt;
        dense.append(time,state,trace);
        thinned.append(time,large,trace);
    }
    assert(dense.size()==batches+1 && thinned.size()<dense.size());
    assert(thinned.time(0)==start && thinned.time(thinned.size()-1)==time);
    std::size_t source=1;
    for (std::size_t i=1;i<thinned.size();++i) {
        auto retained=thinned.gas(i);
        while (source<dense.size() && dense.time(source)<=thinned.time(i)) {
            for (const auto& knot:dense.gas(source)) {
                assert(!retained.empty());
                const auto& sample=retained.front();
                assert(sample.seconds==dense.time(source-1)-thinned.time(i-1)+knot.seconds);
                assert(sample.joint==knot.joint && sample.pressure==knot.pressure);
                if (sample.joint==pilot) assert(sample.exteriorPa==knot.exteriorPa);
                retained=retained.subspan(1);
            }
            ++source;
        }
        assert(retained.empty());
    }
    assert(source==dense.size());

    // The only pulse falls inside the first discarded snapshot.
    Probe probe;
    probe.pilot=pilot;
    const auto baseline=renderGasRecording(dense,probe,eye,1);
    const auto replay=renderGasRecording(thinned,probe,eye,1);
    assert(baseline && replay && baseline->pcm==replay->pcm);
    assert(std::ranges::any_of(replay->pcm,[](float value){ return value!=0; }));
}
