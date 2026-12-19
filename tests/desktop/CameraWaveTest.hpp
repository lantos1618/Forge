#pragma once
#include "CameraWave.hpp"
#include <cassert>
#include <limits>
#include <numeric>

inline void checkCameraWave() {
    using namespace viewer::audio;
    using Position=CameraWave::Position;
    constexpr std::array distances{0.1,0.2,0.5,1.0};
    constexpr std::array impulse{1.f};
    constexpr double nearDelayTolerance=1.5, rangeDelayTolerance=0.025;
    constexpr double maximumEarlyFraction=0.002, earlyTimeFraction=0.8;
    constexpr double farRatioMin=0.48, farRatioMax=0.62;
    constexpr double minLevelRatio=0.78, maxLevelRatio=1.1;
    constexpr float tolerance=2.e-6f, signal=0.4f, tooLoud=1.1f;
    constexpr size_t maxCells=250000, maxFrames=sampleRate/20, separation=129;
    constexpr size_t blockFrames=17, toneFrames=sampleRate/100;
    constexpr double toneHz=1000;
    constexpr double nan=std::numeric_limits<double>::quiet_NaN();
    const auto finite=[](float v) { return std::isfinite(v) && std::abs(v)<=1; };

    const CameraWave local({0,0,0});
    assert(local.delayMs()==0 && local.spacingMetres()>0 && local.cells()>0);
    assert(local.render({}).empty() && local.render(std::array{tooLoud}).empty());
    assert(local.render(std::array{float(nan)}).empty());
    const auto near=local.render(impulse);
    assert(near.size()==local.tailFrames()+1);
    assert(near.front()>0 && std::ranges::all_of(near,finite));
    const auto silence=local.render(std::array{0.f});
    assert(silence.size()==near.size() && std::ranges::all_of(silence,[](float x){return x==0;}));
    for (const auto invalid:{nan,CameraWave::maximumDistanceM+1,std::numeric_limits<double>::max()}) {
        const CameraWave absent({0,invalid,0});
        assert(absent.cells()==0 && absent.tailFrames()==0 && absent.render(impulse).empty());
    }
    const CameraWave distant({0,0,CameraWave::maximumDistanceM});
    assert(distant.cells()>0 && distant.cells()<=maxCells);
    const auto far=distant.render(impulse);
    assert(!far.empty() && far.size()<maxFrames && std::ranges::all_of(far,finite));

    double previous=1;
    for (double distance:distances) {
        const CameraWave speaker({distance,0,0});
        assert(speaker.cells()>0 && speaker.cells()<=maxCells);
        const auto response=speaker.render(impulse);
        const double expected=sampleRate*distance/CameraWave::speed;
        assert(std::abs(expected-speaker.delayMs()*framesPerMs)<tolerance);
        assert(response.size()>expected && response.size()<maxFrames && std::ranges::all_of(response,finite));
        // Check the propagated PCM itself, independent of delay metadata.
        const double peak=std::ranges::max_element(response)-response.begin();
        assert(std::abs(peak-expected)<nearDelayTolerance+rangeDelayTolerance*expected);
        double energy=0,early=0;
        for (size_t i=0;i<response.size();++i) {
            const double power=response[i]*response[i];
            energy+=power;
            if (i<expected*earlyTimeFraction) early+=power;
        }
        assert(energy>0 && early/energy<maximumEarlyFraction);
        // The low-frequency gain approaches inverse distance in the far field.
        const auto gain=std::accumulate(response.begin(),response.end(),0.);
        assert(gain<previous && gain>minLevelRatio*cameraGain(distance) && gain<maxLevelRatio*cameraGain(distance));
        if (distance==distances.back()) assert(gain/previous>farRatioMin && gain/previous<farRatioMax);
        previous=gain;
    }

    // An oblique sub-cell position exercises all eight interpolation weights.
    constexpr Position offset{0.123,0.157,0.201};
    const CameraWave a(offset),b({-offset[1],offset[2],-offset[0]});
    const auto pulse=a.render(impulse),rotated=b.render(impulse);
    assert(!pulse.empty() && pulse.size()==rotated.size());
    for (size_t i=0;i<pulse.size();++i) assert(std::abs(pulse[i]-rotated[i])<tolerance);
    std::vector<float> music(separation+1);
    music.front()=signal;
    music.back()=-signal;
    const auto original=music;
    const auto pcm=a.render(music);
    assert(original==music && pcm.size()==pulse.size()+separation && a.render(music)==pcm);
    for (size_t i=0;i<pcm.size();++i) {
        const float one=i<pulse.size() ? signal*pulse[i] : 0;
        const float two=i>=separation ? signal*pulse[i-separation] : 0;
        assert(std::abs(pcm[i]-(one-two))<tolerance);
    }
    // An overlap-save stream must match the same full recording, including
    // the last tail. The block duration here is shorter than its propagation delay.
    std::vector<float> tone(toneFrames);
    for (size_t i=0;i<tone.size();++i) tone[i]=float(std::cos(2*std::numbers::pi*toneHz*i/sampleRate));
    const auto all=a.render(tone);
    assert(std::ranges::all_of(all,finite));
    const auto keep=a.tailFrames();
    // Live processing skips already heard output and emits the FIR tail
    // exactly once. Exercise partial history and a short final packet.
    for (size_t i=0;i<tone.size();i+=blockFrames) {
        const auto n=std::min(blockFrames,tone.size()-i), prefix=std::min(keep,i);
        const bool finish=i+n==tone.size();
        const auto heard=a.render(std::span(tone).subspan(i-prefix,prefix+n),prefix,finish);
        assert(heard.size()==n+(finish ? keep : 0));
        assert(std::equal(heard.begin(),heard.end(),all.begin()+i));
    }
    std::vector<float> padded(keep+all.size());
    std::copy(tone.begin(),tone.end(),padded.begin()+keep);
    for (size_t i=0;i<all.size();i+=blockFrames) {
        const auto n=std::min(blockFrames,all.size()-i);
        const auto part=a.render(std::span(padded).subspan(i,keep+n));
        for (size_t j=0;j<n;++j) assert(std::abs(part[keep+j]-all[i+j])<tolerance);
    }
}
