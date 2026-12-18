#pragma once
#include "LiveAudio.hpp"
#include <Accelerate/Accelerate.h>
#include <numbers>
#include <vector>

namespace viewer::audio {
constexpr size_t columns=480, fftBits=16, fftSize=1u<<fftBits;
constexpr size_t windowSamples=sampleRate, updateSamples=sampleRate/12;
constexpr double binHz=double(sampleRate)/fftSize, lowHz=15, highHz=20000, detailHz=600;
constexpr float floorDB=-60, missingDB=1;
constexpr double powerDecibels=10, silencePower=1.e-16;
enum class Band { Detail, Wide };

inline double position(double hz,Band band) {
    return band==Band::Detail ? hz/detailHz : std::log(hz/lowHz)/std::log(highHz/lowHz);
}

// Work on the UI producer's copy of the PCM. No FFT, locks or allocations
// in the audio device callback. Keep one second of samples regardless of FPS.
class Spectrum {
    static_assert(windowSamples<=fftSize);
    FFTSetup setup=vDSP_create_fftsetup(fftBits,kFFTRadix2);
    std::array<float,windowSamples> ring{};
    std::array<float,fftSize> real{},imag{};
    size_t next=0, fresh=0;
public:
    size_t count=0;
    double peakHz=0;
    std::array<float,columns> detail{},wide{};
    Spectrum()=default;
    Spectrum(const Spectrum&)=delete;
    Spectrum& operator=(const Spectrum&)=delete;
    ~Spectrum() { if (setup) vDSP_destroy_fftsetup(setup); }
    void reset() { count=next=fresh=0; peakHz=0; }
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
        constexpr size_t first=size_t(lowHz/binHz)+1,last=size_t(highHz/binHz);
        double total=0,peak=0;
        for (size_t i=first;i<=last;++i) {
            const double power=real[i]*real[i]+imag[i]*imag[i];
            real[i]=power;
            total+=power;
            if (power>peak) { peak=power; peakHz=i*binHz; }
        }
        if (!(total>silencePower)) { peakHz=0; return; }
        detail.fill(missingDB);
        wide.fill(missingDB);
        for (size_t i=first;i<=last;++i) {
            const double hz=i*binHz;
            const float db=std::max<double>(floorDB,powerDecibels*std::log10(real[i]/(total*binHz)));
            auto add=[&](auto &values,Band band) {
                auto &slot=values[std::lround(position(hz,band)*(columns-1))];
                if (slot==missingDB || db>slot) slot=db;
            };
            add(wide,Band::Wide);
            if (hz<=detailHz) add(detail,Band::Detail);
        }
    }
};
}
