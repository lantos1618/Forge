#pragma once
#import "SpectrumView.h"
#include "SampledSpectrum.hpp"
#include <cassert>

namespace {
void checkSpectrumAnalysis() {
    using namespace viewer::audio;
    // 1.6 ms at 48 kHz rounds to 77 samples. The plotted resolution must
    // be derived from those samples, even with a large zero-padded FFT.
    constexpr size_t frames=77, toneBin=9, spanMs=1000, velocitySamples=101;
    constexpr double amplitude=0.1, speedHz=7, smallSpeed=1.e-7, jitter=0.5, nearPeak=-1, pitchTolerance=1.e-6;
    constexpr double maxGap=spanMs/double(velocitySamples-1)+jitter;
    constexpr auto spacing=double(sampleRate)/frames, pitch=toneBin*spacing;
    std::vector<float> pcm(frames);
    for (size_t i=0;i<frames;++i)
        pcm[i]=amplitude*std::sin(2*std::numbers::pi*toneBin*i/frames);
    auto plot=std::make_unique<SampledSpectrum>();
    plot->compute(pcm);
    assert(plot->ready() && std::abs(plot->peakHz-pitch)<pitchTolerance);
    assert(plot->resolution(false)==spacing && plot->resolution(true)>spacing);
    assert(plot->times()>1 && plot->times()<=frames);
    FrequencyAxis axis;
    axis.minimum=spacing;
    auto trace=plot->trace(axis);
    assert(*std::max_element(trace.begin(),trace.end())>nearPeak);
    axis.minimum=plot->resolution(true);
    const auto row=plot->row(axis,size_t(axis.coordinate(pitch)*rows));
    assert(plot->at(columns/2,row)>floorDB);

    std::vector<double> times,velocity;
    for (size_t i=0;i<velocitySamples;++i) {
        const auto t=i*spanMs/double(velocitySamples-1)+(i%2 ? jitter : 0);
        times.push_back(t);
        velocity.push_back(std::sin(2*std::numbers::pi*speedHz*t/msPerSecond));
    }
    const auto sampled=sampleVelocity(times,velocity);
    assert(!sampled.values.empty() && sampled.hz<=msPerSecond/maxGap);
    plot->compute(sampled.values,sampled.hz,true);
    assert(plot->maxHz()==sampled.hz/2 && std::abs(plot->peakHz-speedHz)<plot->resolution(false));
    // A decimated long capture must not fold an out-of-band peak onto
    // the visible velocity trace and drown out a slower movement.
    constexpr size_t originalRate=(velocityLimit-1)*2;
    constexpr double fastHz=originalRate*0.4;
    std::vector<double> denseTimes,fast;
    for (size_t i=0;i<=originalRate;++i) {
        const auto phase=2*std::numbers::pi*i/originalRate;
        denseTimes.push_back(i*double(msPerSecond)/originalRate);
        fast.push_back(std::sin(fastHz*phase)+amplitude*std::sin(speedHz*phase));
    }
    const auto dense=sampleVelocity(denseTimes,fast);
    plot->compute(dense.values,dense.hz,true);
    assert(std::abs(plot->peakHz-speedHz)<plot->resolution(false));
    plot->compute(sampled.values,sampled.hz,true);
    assert(sampleVelocity(times,{}).values.empty());
    assert(sampleVelocity(std::span(times).first(minAnalysisFrames-1),
                          std::span(velocity).first(minAnalysisFrames-1)).values.empty());
    auto repeated=times;
    repeated.back()=repeated[repeated.size()-2];
    assert(sampleVelocity(repeated,velocity).values.empty());
    std::swap(times.front(),times.back());
    assert(sampleVelocity(times,velocity).values.empty());
    std::swap(times.front(),times.back());

    auto canvas=[[NSView alloc] initWithFrame:NSMakeRect(0,0,636,526)];
    auto view=[[SpectrumView alloc] initInCanvas:canvas];
    view.hidden=NO;
    const auto controls=NSMakeRect(16,16,604,242);
    [view positionAboveTransport:controls expanded:YES];
    assert(NSContainsRect(canvas.bounds,view.frame) && !NSIntersectsRect(controls,view.frame));
    [view resetLive:YES];
    for (const auto &v:pcm) [view appendPCM:{&v,1}];
    assert(std::abs(view.peakHz-pitch)<pitchTolerance);
    [view showRecording:recorded(pcm) history:NO];
    [view seekToMs:frames/framesPerMs];
    assert(std::abs(view.peakHz-pitch)<pitchTolerance);
    [view showVelocity:times values:velocity];
    assert(std::abs(view.peakHz-speedHz)<plot->resolution(false));
    for (auto &v:velocity) v*=smallSpeed;
    [view showVelocity:times values:velocity];
    assert(std::abs(view.peakHz-speedHz)<plot->resolution(false));
    std::fill(velocity.begin(),velocity.end(),amplitude);
    [view showVelocity:times values:velocity];
    assert(!view.peakHz);
    [view showUnavailable:@"Static equilibrium"];
    assert(!view.peakHz);
    [view showModes:@[@0,@(-1),@(NAN)] label:@"Invalid"];
    assert(!view.peakHz);
    [view showModes:@[@54000,@5100,@310] label:@"Beam modes"];
    assert(!view.peakHz);
    for (NSView *child in view.subviews)
        if ([child isKindOfClass:NSSegmentedControl.class]) assert(child.hidden);
    [view resetLive:YES];
    [view appendPCM:pcm];
    assert(std::abs(view.peakHz-pitch)<pitchTolerance);
    for (NSView *child in view.subviews)
        if ([child isKindOfClass:NSSegmentedControl.class]) assert(!child.hidden);
    for (size_t n=frames;n<=compactLimit;n+=frames) [view appendPCM:pcm];
    assert(std::abs(view.peakHz-pitch)<binHz);
}
}
