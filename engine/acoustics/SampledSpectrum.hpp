#pragma once
#include "Spectrogram.hpp"
#include <bit>
#include <limits>

namespace viewer::audio {
// Short recordings finish before the conventional live STFT even opens.
// Velocity traces also need their own sample rate and physical time axis.
constexpr size_t minAnalysisFrames=8, compactLimit=halfLength;
constexpr size_t velocityLimit=stftLength;
constexpr double sampleTolerance=1.e-9;
constexpr double resamplingRadius=6;
struct VelocitySeries {
    std::vector<float> values;
    double hz=0;
};
inline VelocitySeries sampleVelocity(std::span<const double> timesMs,std::span<const double> velocity) {
    if (timesMs.size()!=velocity.size() || timesMs.size()<minAnalysisFrames) return {};
    double longest=0;
    for (size_t i=0;i<timesMs.size();++i) {
        if (!std::isfinite(timesMs[i]) || !std::isfinite(velocity[i]) ||
            std::abs(velocity[i])>std::numeric_limits<float>::max()) return {};
        if (!i) continue;
        const auto dt=timesMs[i]-timesMs[i-1];
        if (!(dt>0)) return {};
        longest=std::max(longest,dt);
    }
    // Uniform resampling of delivered poses, never faster than the longest
    // gap permits. Use the measured duration, independent of render rate.
    const double duration=timesMs.back()-timesMs.front();
    if (!std::isfinite(duration)) return {};
    const size_t intervals=std::min(velocityLimit-1,size_t(duration/longest+sampleTolerance));
    if (intervals+1<minAnalysisFrames) return {};
    const double rate=msPerSecond*intervals/duration;
    if (!std::isfinite(rate) || rate<=tickTolerance*velocityLimit) return {};
    VelocitySeries result;
    result.hz=rate;
    result.values.reserve(intervals+1);
    if (intervals+1==timesMs.size()) {
        result.values.assign(velocity.begin(),velocity.end());
        return result;
    }
    // Reduce aliasing before thinning an uneven or long recording.
    // Quadrature weights account for the local time between observations.
    auto sinc=[](double x) {
        const auto theta=std::numbers::pi*x;
        return theta==0 ? 1. : std::sin(theta)/theta;
    };
    const double period=duration/intervals;
    size_t first=0;
    for (size_t i=0;i<=intervals;++i) {
        const double t=std::lerp(timesMs.front(),timesMs.back(),double(i)/intervals);
        while (first<timesMs.size() && t-timesMs[first]>resamplingRadius*period) ++first;
        double signal=0,weight=0;
        for (size_t j=first;j<timesMs.size();++j) {
            const auto x=(timesMs[j]-t)/period;
            if (x>resamplingRadius) break;
            const auto dt=timesMs[std::min(j+1,timesMs.size()-1)]-timesMs[j ? j-1 : 0];
            const auto w=dt/period*sinc(x)*sinc(x/resamplingRadius);
            signal+=w*velocity[j];
            weight+=w;
        }
        if (!(weight>sampleTolerance)) return {};
        result.values.push_back(signal/weight);
    }
    return result;
}

// One whole-record spectrum and an adaptive, shorter Hann window for the
// time plot. Keep only independent DFT bins even on a very wide display.
class SampledSpectrum {
    static constexpr size_t windowsPerTake=2, stepsPerWindow=8, minWindow=minAnalysisFrames;
    using Slice=std::vector<float>;
    FFTSetup setup=vDSP_create_fftsetup(fftBits,kFFTRadix2);
    std::array<float,fftSize> real{},imag{};
    Slice line;
    std::vector<Slice> slices;
    double rate=0,ceiling=0,gain=1;
    size_t window=0,count=0;

    // Only the short window needs padding at the edges. Detrend first so
    // a stationary body (including constant velocity) has zero spectrum.
    void analyse(std::span<const float> input,size_t centre,size_t n,Slice &db) {
        const auto offset=centre<n/2 ? n/2-centre : 0;
        const auto start=centre+offset-n/2;
        auto span=input.subspan(start,std::min(n-offset,input.size()-start));
        double mean=0;
        for (auto value:span) mean+=value;
        mean/=span.size();
        const size_t bits=std::has_single_bit(n) ? std::countr_zero(n) : fftBits;
        const size_t size=size_t(1)<<bits;
        std::fill_n(real.begin(),size,0);
        std::fill_n(imag.begin(),size,0);
        for (size_t i=0;i<span.size();++i) {
            const auto j=i+offset;
            const double weight=0.5-0.5*std::cos(2*std::numbers::pi*j/n);
            real[j]=(span[i]-mean)*weight*gain;
        }
        DSPSplitComplex split{real.data(),imag.data()};
        vDSP_fft_zip(setup,&split,1,bits,FFT_FORWARD);
        db.resize(n/2);
        // Periodic Hann coherent gain = 1/2. For a non-radix-2 length
        // read the nearest zero-padded FFT sample to each native bin.
        for (size_t k=1;k<=db.size();++k) {
            const auto bin=(k*size+n/2)/n;
            const double scale=(k*2==n ? 2. : 4.)/n;
            const double power=(double(real[bin])*real[bin]+double(imag[bin])*imag[bin])*scale*scale;
            db[k-1]=power>silencePower ? powerDecibels*std::log10(power) : quietDB;
        }
    }
    static void normalize(std::span<float> values,float top) {
        for (auto &v:values) v=v<=quietDB ? floorDB : std::clamp(v-top,floorDB,0.f);
    }
public:
    double peakHz=0;
    SampledSpectrum()=default;
    SampledSpectrum(const SampledSpectrum&)=delete;
    SampledSpectrum &operator=(const SampledSpectrum&)=delete;
    ~SampledSpectrum() { if (setup) vDSP_destroy_fftsetup(setup); }
    void reset() { count=0; peakHz=0; }
    bool ready() const { return count>=minAnalysisFrames; }
    double resolution(bool timePlot) const { return rate/(timePlot ? window : count); }
    double maxHz() const { return ceiling; }
    size_t frames() const { return count; }
    size_t times() const { return slices.size(); }
    void compute(std::span<const float> pcm,double hz=sampleRate,bool motion=false) {
        reset();
        if (!setup || pcm.size()<minAnalysisFrames || pcm.size()>(motion ? velocityLimit : compactLimit) ||
            !(hz>0) || !std::isfinite(hz) || (!motion && hz!=sampleRate)) return;
        float magnitude=0;
        for (auto v:pcm) {
            if (!std::isfinite(v)) return;
            magnitude=std::max(magnitude,std::abs(v));
        }
        // There is no dBFS threshold in m/s. Preserve motion that is
        // physically small by scaling the whole record before the FFT.
        gain=motion && magnitude>0 ? 1./magnitude : 1;
        count=pcm.size();
        rate=hz;
        ceiling=motion ? rate/2 : highHz;
        analyse(pcm,count/2,count,line);
        const auto limit=std::min(line.size(),size_t(ceiling/resolution(false)+sampleTolerance));
        const auto largest=std::max_element(line.begin(),line.begin()+limit);
        if (*largest>quietDB) peakHz=(largest-line.begin()+1)*resolution(false);
        normalize(line,*largest);
        window=std::max(minWindow,std::bit_floor(count/windowsPerTake));
        const auto stride=window/stepsPerWindow;
        slices.resize((count-1)/stride+1);
        float maximum=quietDB;
        for (size_t i=0;i<slices.size();++i) {
            const auto centre=i*(count-1)/(slices.size()-1);
            analyse(pcm,centre,window,slices[i]);
            maximum=std::max(maximum,*std::max_element(slices[i].begin(),slices[i].end()));
        }
        // A mechanical signal has no digital full scale. Use a single
        // reference over the complete time plot, never per-column gain.
        if (motion)
            for (auto &slice:slices) normalize(slice,maximum);
    }
    Trace trace(const FrequencyAxis &axis) const {
        return projectTrace(line,axis,[&](double hz){return hz/resolution(false)-1;});
    }
    BinRange row(const FrequencyAxis &axis,size_t y) const {
        const auto index=[&](double edge){return axis.hz((y+edge)/rows)/resolution(true)-1;};
        return {index(0),index(0.5),index(1),window/2};
    }
    float at(size_t x,const BinRange &bins) const {
        const auto i=(x*(slices.size()-1)+(columns-1)/2)/(columns-1);
        return bins.level(slices[i]);
    }
};
}
