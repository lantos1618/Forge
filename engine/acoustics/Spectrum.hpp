#pragma once
#include "LiveAudio.hpp"
#include "AudioNavigation.hpp"
#include <Accelerate/Accelerate.h>
#include <numbers>
#include <vector>

namespace viewer::audio {
constexpr size_t fftBits=16, fftSize=1u<<fftBits;
constexpr size_t windowSamples=sampleRate, updateSamples=sampleRate/12;
constexpr size_t stftLength=4096, halfLength=stftLength/2;
constexpr double binHz=double(sampleRate)/fftSize;
constexpr size_t firstBin=size_t(lowHz/binHz)+1,lastBin=size_t(highHz/binHz);
constexpr float floorDB=-60;
constexpr double powerDecibels=10, silencePower=1.e-16;

// Work on the UI producer's copy of the PCM. No FFT, locks or allocations
// in the audio device callback. Live keeps the last second regardless of FPS.
class Spectrum {
    static_assert(windowSamples<=fftSize);
    FFTSetup setup=vDSP_create_fftsetup(fftBits,kFFTRadix2);
    std::array<float,windowSamples> ring{};
    std::array<float,fftSize> real{},imag{};
    size_t next=0, fresh=0;
public:
    size_t count=0;
    double peakHz=0;
    // Retain every bin. Reprojection on zoom never reruns the FFT.
    std::array<float,lastBin-firstBin+1> db{};
    Trace trace(const FrequencyAxis &axis) const {
        return projectTrace(db,axis,[](double hz){ return hz/binHz-firstBin; });
    }
    Spectrum()=default;
    Spectrum(const Spectrum&)=delete;
    Spectrum& operator=(const Spectrum&)=delete;
    ~Spectrum() { if (setup) vDSP_destroy_fftsetup(setup); }
    void reset() { count=next=fresh=0; peakHz=0; }
    // Follow the playhead with the spectrogram's bass window. At the
    // boundaries use the available samples, never wrap into the other end.
    // Limit each side to half the take so even short takes can be scrubbed.
    void inspect(std::span<const float> pcm, size_t centre) {
        reset();
        if (pcm.empty()) return;
        centre=std::min(centre,pcm.size());
        const auto radius=std::min(halfLength,(pcm.size()+1)/2);
        const auto start=centre-std::min(centre,radius);
        const auto end=centre+std::min(pcm.size()-centre,radius);
        if (!push(pcm.subspan(start,end-start))) analyse();
    }
    bool push(std::span<const float> samples) {
        for (auto sample:samples) {
            ring[next]=std::isfinite(sample) ? sample : 0;
            next=(next+1)%windowSamples;
        }
        count=std::min(windowSamples,count+samples.size());
        fresh+=samples.size();
        if (fresh<updateSamples) return false;
        analyse();
        return true;
    }
    void analyse() {
        fresh=0;
        peakHz=0;
        if (!setup || count<2) return;
        double mean=0;
        const auto start=(next+windowSamples-count)%windowSamples;
        for (size_t i=0;i<count;++i) mean+=ring[(start+i)%windowSamples];
        mean/=count;
        // Periodic Hann, detrended and zero-padded to a power of two.
        const double step=2*std::numbers::pi/count;
        for (size_t i=0;i<count;++i)
            real[i]=(ring[(start+i)%windowSamples]-mean)*(0.5-0.5*std::cos(step*i));
        std::fill(real.begin()+count,real.end(),0);
        imag.fill(0);
        DSPSplitComplex split{real.data(),imag.data()};
        vDSP_fft_zip(setup,&split,1,fftBits,FFT_FORWARD);
        double total=0,peak=0;
        for (size_t i=firstBin;i<=lastBin;++i) {
            const double power=real[i]*real[i]+imag[i]*imag[i];
            real[i]=power;
            total+=power;
            if (power>peak) { peak=power; peakHz=i*binHz; }
        }
        if (!(total>silencePower)) { peakHz=0; return; }
        for (size_t i=firstBin;i<=lastBin;++i)
            db[i-firstBin]=std::max<double>(floorDB,powerDecibels*std::log10(real[i]/(total*binHz)));
    }
};
}
