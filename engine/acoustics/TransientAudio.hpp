#pragma once
#include "ListeningRoom.hpp"
#include "CameraWave.hpp"
#include <algorithm>
#include <numbers>
#include <optional>

namespace viewer::audio {
// A solver can deliver less than one 48 kHz sample per display update.
// For one-shot sources collect one take instead of opening the output
// device for a string of disconnected sub-millisecond packets.
class TransientCapture {
    static constexpr float silence=1.e-5f, quietRatio=0.06f;
    static constexpr size_t quietFrames=sampleRate/2000, maximumFrames=sampleRate/100;
    size_t active{},quiet{};
    float peak{};
public:
    bool delivered=false;
    bool add(std::span<const float> samples,bool finished=false) {
        if (delivered) return false;
        for (float value:samples) {
            const float level=std::abs(value);
            peak=std::max(level,peak);
            if (peak<silence) continue;
            ++active;
            quiet=level<peak*quietRatio ? quiet+1 : 0;
        }
        delivered=active && (finished || quiet>=quietFrames || active>=maximumFrames);
        return delivered;
    }
};

// Work only on normalized listening samples. A reflection or filter tail
// does not add simulated frames, alter a checkpoint or extend a CAD run.
class TransientAudio {
    static constexpr size_t attackFrames=6, releaseFrames=24;
    Recording input,rendered;
    std::vector<float> previousDecay;
    std::optional<CameraWave::Position> listener;
    std::optional<CameraWave> propagation;
    bool reflected{},tapered{};
    void positionMic(std::optional<CameraWave::Position> position) {
        if (position==listener) return;
        listener=position;
        input.reset();
        rendered.reset();
        propagation.reset();
        if (position) propagation.emplace(*position);
    }
    static double ramp(size_t i,size_t n) {
        return (1-std::cos(std::numbers::pi*i/n))/2;
    }
public:
    TransientCapture capture;
    const CameraWave *wave() const { return propagation ? &*propagation : nullptr; }
    // Overlap-save. Retain the raw probe samples so moving the camera
    // changes the impulse response without restarting the solver.
    std::vector<float> stream(const History& history,CameraWave::Position position,bool finish) {
        if (history.empty()) return {};
        positionMic(position);
        const auto window=history.lastWithPrefix(propagation->tailFrames());
        const auto first=window.size()-history.lastBlock().size();
        return propagation->render(window,first,finish);
    }
    Recording listen(const Recording& dry,std::span<const float> decay,bool room,
                     std::optional<CameraWave::Position> position=std::nullopt,bool taper=true) {
        if (!dry || dry->pcm.empty()) return {};
        positionMic(position);
        if (input==dry && reflected==room && tapered==taper && std::ranges::equal(previousDecay,decay)) return rendered;
        auto take=std::make_shared<Track>(*dry);
        auto& pcm=take->pcm;
        pcm.insert(pcm.end(),decay.begin(),decay.end());
        // Taper only the outside edges of an audition. Fading every
        // worker block would erase samples at slow simulation speeds.
        const auto start=taper ? std::min(attackFrames,pcm.size()/2) : 0;
        const auto end=taper ? std::min(releaseFrames,pcm.size()/2) : 0;
        for (size_t i=0;i<start;++i) pcm[i]*=ramp(i,start);
        for (size_t i=0;i<end;++i) pcm[pcm.size()-1-i]*=ramp(i,end);
        if (propagation) {
            auto pressure=propagation->render(pcm);
            if (pressure.size()<pcm.size()) return {};
            pcm=std::move(pressure);
        } else if (room) {
            static const ListeningRoom studio;
            auto wet=studio.render(pcm);
            if (wet.size()>=pcm.size()) pcm=std::move(wet);
        }
        if (const auto extra=pcm.size()-dry->pcm.size()) {
            const auto last=dry->endMs();
            take->intervals.push_back({last,last+extra/framesPerMs,dry->pcm.size(),pcm.size()});
        }
        input=dry;
        previousDecay.assign(decay.begin(),decay.end());
        reflected=room;
        tapered=taper;
        return rendered=std::move(take);
    }
};
} // namespace viewer::audio
