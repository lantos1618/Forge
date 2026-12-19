#pragma once
#include "Spectrogram.hpp"
#include <cassert>
#include <memory>

namespace {
constexpr double toneHz=192,highToneHz=3400, toneLevel=0.1;
constexpr auto testWindow=viewer::audio::windowSamples;

std::vector<float> tone(double hz) {
    std::vector<float> pcm(testWindow);
    for (size_t i=0;i<pcm.size();++i)
        pcm[i]=toneLevel*std::sin(2*std::numbers::pi*hz*i/viewer::audio::sampleRate);
    return pcm;
}

void checkAudioNavigation() {
    using namespace viewer::audio;
    constexpr double peakThreshold=-4, epsilon=1.e-9, timeAnchor=0.77, pan=0.1, magnification=4;
    constexpr double first=0.25, last=0.75, middle=0.5, tiny=1/(2*maxTimeZoom);
    AudioNavigation nav;
    const auto target=nav.frequency.coordinate(toneHz);
    // Reverse drag, then select a subregion that extends past the plot edges.
    nav.select(last,nav.frequency.coordinate(highToneHz),first,target);
    assert(nav.time.left==first && nav.time.at(1)==last);
    assert(std::abs(nav.frequency.hz(0)-toneHz)<epsilon && std::abs(nav.frequency.hz(1)-highToneHz)<epsilon);
    nav.select(-first,middle,middle,1+first);
    assert(nav.time.left==first && nav.time.at(1)==middle);
    assert(std::abs(nav.frequency.hz(0)-std::sqrt(toneHz*highToneHz))<epsilon);
    assert(std::abs(nav.frequency.hz(1)-highToneHz)<epsilon);
    nav.reset();
    nav.select(0,0,tiny,tiny);
    assert(nav.time.span==1/maxTimeZoom && nav.frequency.span==1/maxFrequencyZoom);
    assert(nav.time.left==0 && nav.frequency.left==0);
    nav.reset();
    nav.zoom(target,magnification,false);
    nav.zoom(timeAnchor,magnification,true);
    assert(std::abs(nav.frequency.hz(target)-toneHz)<epsilon);
    assert(std::abs(nav.time.at(timeAnchor)-timeAnchor)<epsilon);
    nav.pan(pan,-pan,true);
    assert(std::abs(nav.frequency.hz(target-pan)-toneHz)<epsilon);
    assert(std::abs(nav.time.at(timeAnchor+pan)-timeAnchor)<epsilon);
    nav.pan(pan,0,false);
    assert(std::abs(nav.frequency.hz(target)-toneHz)<epsilon);
    nav.pan(-maxFrequencyZoom,maxTimeZoom,true);
    assert(nav.frequency.left==0 && nav.time.at(1)==1);
    nav.reset();
    assert(nav.time.span==1 && nav.frequency.span==1);
    assert(std::abs(nav.frequency.hz(0)-lowHz)<epsilon && std::abs(nav.frequency.hz(1)-highHz)<epsilon);
    for (double factor:{1.,magnification,maxFrequencyZoom,maxFrequencyZoom*2}) {
        for (double anchor:{0.,target,1.}) {
            nav.reset();
            nav.zoom(anchor,factor,false);
            assert(nav.frequency.span>=1/maxFrequencyZoom);
            constexpr double gap=0.12;
            double previous=-1;
            const auto ticks=nav.frequency.ticks(gap);
            assert(!ticks.empty());
            for (double hz:ticks) {
                const double unit=nav.frequency.coordinate(hz);
                assert(unit>=-epsilon && unit<=1+epsilon && unit-previous>=gap-epsilon);
                previous=unit;
            }
        }
    }
    nav.reset();
    auto fft=std::make_unique<Spectrum>();
    auto low=tone(toneHz);
    const auto fragment=std::span(low).first(updateSamples-1);
    assert(!fft->push(fragment));
    assert(fft->push(std::span(low).subspan(fragment.size())));
    assert(std::abs(fft->peakHz-toneHz)<binHz);
    const auto column=size_t(target*columns);
    auto peak=[&]{return fft->trace(nav.frequency)[column];};
    assert(peak()>peakThreshold && peak()<0);
    nav.zoom(target,magnification,false);
    assert(peak()>peakThreshold && peak()<0);
    // A full window of new audio replaces all old peaks, even at wrap.
    fft->push(fragment);
    fft->push(tone(highToneHz));
    assert(std::abs(fft->peakHz-highToneHz)<binHz);
    assert(peak()==floorDB);
    fft->push(std::vector<float>(testWindow));
    assert(fft->peakHz==0);
    fft->reset();
    assert(!fft->count);

    // Inspect levels, time order and the rolling window after wraparound.
    constexpr double referenceDB=-20, dbTolerance=1, upperHz=416;
    auto history=std::make_unique<Spectrogram>();
    const auto high=tone(upperHz);
    auto level=[&](size_t x,double hz) {
        FrequencyAxis axis;
        const double pos=axis.coordinate(hz);
        axis.zoom(pos,magnification,maxFrequencyZoom);
        return history->at(x,FrequencyRow(axis,size_t(pos*rows)));
    };
    auto strong=[&](size_t x,double hz){return std::abs(level(x,hz)-referenceDB)<dbTolerance;};
    assert(!history->push(std::span(low).first(halfLength-1)));
    history->reset();
    for (size_t n=0;n<=columns*hop/testWindow;++n) history->push(low);
    assert(history->size()==columns && strong(0,toneHz) && strong(columns-1,toneHz));
    history->push(high);
    assert(strong(0,toneHz) && strong(columns-1,upperHz));
    assert(level(columns-1,toneHz)<floorDB);
    auto clip=low;
    clip.insert(clip.end(),high.begin(),high.end());
    history->bake(clip);
    assert(strong(columns/4,toneHz) && strong(3*columns/4,upperHz));
    assert(level(columns/4,upperHz)<floorDB && level(3*columns/4,toneHz)<floorDB);

    // Baked seeks must replace the line spectrum, including when seeking
    // backwards or when the whole take fits in the live FFT ring.
    auto inspect=[&](const auto &pcm,size_t sample,double expectedHz) {
        fft->inspect(pcm,sample);
        assert(std::abs(fft->peakHz-expectedHz)<binHz);
    };
    inspect(clip,clip.size(),upperHz);
    inspect(clip,0,toneHz);
    assert(fft->count==halfLength);
    nav.zoom(timeAnchor,magnification,true);
    nav.pan(pan,0,true);
    const auto sample=size_t(nav.time.at(timeAnchor+pan)*clip.size());
    inspect(clip,sample,upperHz);
    assert(fft->count==stftLength);
    const auto shortTake=std::span(clip).subspan(low.size()-halfLength,stftLength);
    inspect(shortTake,0,toneHz);
    inspect(shortTake,shortTake.size(),upperHz);
    inspect(std::vector<float>(halfLength),0,0);
    inspect(std::span<const float>{},0,0);
    assert(!fft->count && fft->peakHz==0);

    history->push(tone(highToneHz));
    assert(strong(columns-1,highToneHz));
    history->reset();
    assert(!history->size() && level(columns-1,upperHz)==quietDB);
}
}
