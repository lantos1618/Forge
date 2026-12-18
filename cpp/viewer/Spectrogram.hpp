#pragma once
#include "Spectrum.hpp"

namespace viewer::audio {
constexpr size_t rows=150, stftLength=4096, stftBits=13, stftSize=1u<<stftBits;
constexpr size_t halfLength=stftLength/2, hop=sampleRate/100;
constexpr double historySeconds=double(columns*hop)/sampleRate;
constexpr size_t fastBits=11, fastSize=1u<<fastBits, fastLength=fastSize/2;
constexpr float quietDB=-90, loudDB=-15;

// Time runs left to right. Colour is absolute in the *digital* signal,
// referenced to a full-scale sinusoid. Never auto-normalise individual columns.
class Spectrogram {
    using Column=std::array<float,rows>;
    using Image=std::array<Column,columns>;
    Image detail,wide;
    FFTSetup setup=vDSP_create_fftsetup(stftBits,kFFTRadix2);
    std::array<float,stftSize> real{},imag{};
    std::array<float,stftLength> hann{},ring{},frame{};
    std::array<float,fastLength> shortHann{};
    size_t cursor=0, samples=0, filled=0;
    static double frequencyAt(double y,Band band) {
        return band==Band::Detail ? y*detailHz : lowHz*std::pow(highHz/lowHz,y);
    }
    // Use a shorter centred window above 600 Hz to resolve individual
    // exhaust pulses, keeping the longer window for low engine harmonics.
    template<size_t length> void transform(const std::array<float,length> &window,size_t bits) {
        const size_t size=1u<<bits;
        constexpr size_t offset=(stftLength-length)/2;
        for (size_t i=0;i<length;++i) real[i]=frame[offset+i]*window[i];
        std::fill(real.begin()+length,real.begin()+size,0);
        std::fill_n(imag.begin(),size,0);
        DSPSplitComplex split{real.data(),imag.data()};
        vDSP_fft_zip(setup,&split,1,bits,FFT_FORWARD);
        // The one-sided amplitude scale is 2/sum(Hann).
        constexpr double scale=4.0/length;
        for (size_t i=0;i<=size/2;++i)
            real[i]=(real[i]*real[i]+imag[i]*imag[i])*scale*scale;
    }
    void analyse() {
        if (!setup) return;
        auto paint=[&](Column &column,Band band,bool treble) {
            const double stftHz=double(sampleRate)/(treble ? fastSize : stftSize);
            for (size_t j=0;j<rows;++j) {
                if ((frequency(j,band)>detailHz)!=treble) continue;
                const double bin=frequency(j,band)/stftHz;
                const auto i=static_cast<size_t>(bin);
                double power=std::lerp(real[i],real[i+1],bin-i);
                // Keep narrow high-frequency peaks on the logarithmic scale.
                const auto first=std::ceil(frequencyAt(double(j)/rows,band)/stftHz);
                const auto end=frequencyAt(double(j+1)/rows,band)/stftHz;
                for (size_t k=first;k<end;++k) power=std::max<double>(power,real[k]);
                column[j]=power>silencePower ? powerDecibels*std::log10(power) : quietDB;
            }
        };
        transform(hann,stftBits);
        paint(detail[cursor],Band::Detail,false);
        paint(wide[cursor],Band::Wide,false);
        transform(shortHann,fastBits);
        paint(wide[cursor],Band::Wide,true);
        cursor=(cursor+1)%columns;
        filled=std::min(columns,filled+1);
    }
public:
    Spectrogram() {
        static_assert(stftSize>=stftLength && highHz<sampleRate/2);
        auto window=[](auto &w) {
            for (size_t i=0;i<w.size();++i) w[i]=0.5-0.5*std::cos(2*std::numbers::pi*i/w.size());
        };
        window(hann);
        window(shortHann);
    }
    Spectrogram(const Spectrogram&)=delete;
    Spectrogram &operator=(const Spectrogram&)=delete;
    ~Spectrogram() { if (setup) vDSP_destroy_fftsetup(setup); }
    void reset() {
        samples=filled=cursor=0;
        ring.fill(0);
    }
    static double frequency(size_t row,Band band) {return frequencyAt((row+0.5)/rows,band);}
    size_t size() const { return filled; }
    float at(size_t x,size_t y,Band band) const {
        if (x<columns-filled || x>=columns || y>=rows) return quietDB;
        return (band==Band::Detail ? detail : wide)[(cursor+x)%columns][y];
    }
    // Emit every hop even if several fall in the same display frame. Each
    // column is centred half a window behind the latest arriving sound.
    bool push(std::span<const float> pcm) {
        bool changed=false;
        for (auto sample:pcm) {
            ring[samples%stftLength]=std::isfinite(sample) ? sample : 0;
            ++samples;
            if (samples<halfLength || (samples-halfLength)%hop) continue;
            for (size_t i=0;i<stftLength;++i) frame[i]=ring[(samples+i)%stftLength];
            analyse();
            changed=true;
        }
        return changed;
    }
    // Baked playback has a known duration. Cover it all, padding only
    // outside the recorded clip, so scrub position maps directly to time.
    void bake(std::span<const float> pcm) {
        reset();
        if (pcm.empty()) return;
        for (size_t x=0;x<columns;++x) {
            const auto centre=x*(pcm.size()-1)/(columns-1);
            for (size_t i=0;i<stftLength;++i) {
                const auto index=centre+i;
                frame[i]=index>=halfLength && index-halfLength<pcm.size() ? pcm[index-halfLength] : 0;
            }
            analyse();
        }
    }
};
}
