#pragma once
#include "LiveAudio.hpp"

namespace viewer::audio {

// Monitor-only waveform-similarity overlap-add. The solver, spectrogram
// and replay retain the original PCM and its original time coordinates.
// All searching and mixing runs on the producer, never the audio thread.
class LiveMonitor {
    static constexpr size_t perMs=sampleRate/msPerSecond;
    static constexpr size_t hop=8*perMs, grain=2*hop;
    static constexpr size_t search=32*perMs, historySize=grain+search;
    static constexpr size_t startup=24*perMs, target=64*perMs;
    static constexpr size_t coarse=4;
    static_assert(target>=prefill && target+hop<=capacity);
    std::array<float,historySize> input{};
    std::array<float,hop> tail{};
    size_t available=0;
    bool primed=false;

    // Align incoming samples with the second half of the previous grain.
    // Coarse correlation plus sample-accurate refinement keeps this cheap
    // at 48 kHz. A small recency bias favours new cycles during acceleration.
    size_t align() const {
        const size_t last=available-grain;
        if (!primed) return 0;
        size_t best=last;
        double score=-2;
        auto test=[&](size_t start,size_t step) {
            double dot=0,power=1.e-12;
            for (size_t i=0;i<hop;i+=step) {
                const double a=tail[i],b=input[start+i];
                dot+=a*b;
                power+=a*a+b*b;
            }
            const double value=2*dot/power-0.035*double(last-start)/search;
            if (value>score) { score=value; best=start; }
        };
        for (size_t i=0;i<=last;i+=coarse) test(i,coarse);
        test(last,coarse);
        const size_t low=best>coarse ? best-coarse : 0, high=std::min(best+coarse,last);
        score=-2;
        for (size_t i=low;i<=high;++i) test(i,1);
        return best;
    }
public:
    void reset() { available=0; primed=false; }
    bool push(Queue& device,std::span<const float> block,bool done=false) {
        if (block.empty()) return true;
        if (block.size()>historySize) block=block.last(historySize);
        const size_t keep=std::min(available,historySize-block.size());
        if (keep<available) std::move(input.begin()+available-keep,input.begin()+available,input.begin());
        std::copy(block.begin(),block.end(),input.begin()+keep);
        available=keep+block.size();
        if (available<startup) {
            if (!done) return true;
            const bool ok=device.push(std::span(input).first(available));
            device.flush();
            return ok;
        }
        // Refill against actual device consumption. Missed display ticks,
        // capped advances and varying callback sizes need no wall-time guess.
        // A stopped solver supplies no more blocks and the queue drains.
        const auto buffered=device.buffered();
        for (size_t n=buffered;n<target;n+=hop) {
            const size_t start=align();
            std::array<float,hop> output;
            for (size_t i=0;i<hop;++i) {
                const float t=float(i)/float(hop-1);
                const float weight=t*t*(3.f-2.f*t);
                output[i]=std::lerp(primed ? tail[i] : 0.f,input[start+i],weight);
                tail[i]=input[start+i+hop];
            }
            primed=true;
            if (!device.push(output)) return false;
        }
        if (done) device.flush();
        return true;
    }
};
} // namespace viewer::audio
