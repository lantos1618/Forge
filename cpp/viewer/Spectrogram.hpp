#pragma once
#include "Spectrum.hpp"

namespace viewer::audio {
constexpr size_t stftBits=13, stftSize=1u<<stftBits, hop=sampleRate/100;
constexpr double historySeconds=double(columns*hop)/sampleRate;
constexpr size_t fastBits=11, fastSize=1u<<fastBits, fastLength=fastSize/2;
constexpr float quietDB=-90, loudDB=-15;
constexpr double crossoverHz=600;
constexpr double bassStep=double(sampleRate)/stftSize, trebleStep=double(sampleRate)/fastSize;
constexpr size_t bassBins=size_t(crossoverHz/bassStep)+2, trebleBins=size_t(highHz/trebleStep)+2;

// Compute one vertical lookup per visible row and reuse it across history.
// The join frequency belongs to the analysis windows, independent of zoom.
struct FrequencyRow {
    bool treble;
    BinRange bins;
    FrequencyRow(const FrequencyAxis &axis, size_t y):
        treble(axis.hz((y+0.5)/rows)>crossoverHz),
        bins(axis.hz(double(y)/rows)/(treble ? trebleStep : bassStep),
             axis.hz((y+0.5)/rows)/(treble ? trebleStep : bassStep),
             axis.hz(double(y+1)/rows)/(treble ? trebleStep : bassStep),
             treble ? trebleBins : bassBins) {}
};

// Time runs left to right. Colour is absolute in the *digital* signal,
// referenced to a full-scale sinusoid. Never auto-normalise individual columns.
class Spectrogram {
    struct Column {
        std::array<float,bassBins> bass;
        std::array<float,trebleBins> treble;
    };
    std::array<Column,columns> history;
    FFTSetup setup=vDSP_create_fftsetup(stftBits,kFFTRadix2);
    std::array<float,stftSize> real{},imag{};
    std::array<float,stftLength> hann{},ring{},frame{};
    std::array<float,fastLength> shortHann{};
    size_t cursor=0, samples=0, filled=0;
    // Use a shorter centred window above 600 Hz to resolve individual
    // exhaust pulses, keeping the longer window for low engine harmonics.
    template<size_t length,size_t bins>
    void transform(const std::array<float,length> &window,size_t bits,std::array<float,bins> &db) {
        const size_t size=1u<<bits;
        constexpr size_t offset=(stftLength-length)/2;
        for (size_t i=0;i<length;++i) real[i]=frame[offset+i]*window[i];
        std::fill(real.begin()+length,real.begin()+size,0);
        std::fill_n(imag.begin(),size,0);
        DSPSplitComplex split{real.data(),imag.data()};
        vDSP_fft_zip(setup,&split,1,bits,FFT_FORWARD);
        // The one-sided amplitude scale is 2/sum(Hann).
        constexpr double scale=4.0/length;
        for (size_t i=0;i<bins;++i) {
            const double power=(real[i]*real[i]+imag[i]*imag[i])*scale*scale;
            db[i]=power>silencePower ? powerDecibels*std::log10(power) : quietDB;
        }
    }
    void analyse() {
        if (!setup) return;
        transform(hann,stftBits,history[cursor].bass);
        transform(shortHann,fastBits,history[cursor].treble);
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
    size_t size() const { return filled; }
    float at(size_t x,const FrequencyRow &row) const {
        if (x<columns-filled || x>=columns) return quietDB;
        const auto &column=history[(cursor+x)%columns];
        return row.treble ? row.bins.level(column.treble) : row.bins.level(column.bass);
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
