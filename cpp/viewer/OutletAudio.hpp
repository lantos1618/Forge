#pragma once
#include "TransientAudio.hpp"

namespace viewer::audio {
// The two pressure probes share a clock, but each outlet has its own
// position. Keep their histories apart until the two 3D impulse responses
// have arrived at the listener. A new eye position reuses the gas solve.
class OutletAudio {
public:
    static constexpr size_t count=2;
    using Point=CameraWave::Position;
    using Locations=std::array<Point,count>;
    using Tracks=std::array<Recording,count>;
    using Signals=std::array<std::span<const float>,count>;
private:
    static constexpr float mixGain=1.f/count;
    // Fixed listening gain across all positions and takes. Limit after
    // superposition so cancellation between the two arrivals is preserved.
    // The coupled V8 emits roughly 0.02 RMS per outlet before spatial
    // spreading. Leave ordinary arrivals below the limiter at a 1–2 m eye.
    static constexpr float monitorGain=96;
    static void monitor(std::span<float> pcm) {
        for (auto& x:pcm) x=std::tanh(monitorGain*x);
    }
    Locations mouths{};
    std::array<TransientAudio,count> paths;
    std::array<History,count> live;
    Tracks baked{};
    static void sum(std::vector<float>& target,std::span<const float> input) {
        if (target.size()<input.size()) target.resize(input.size());
        for (size_t i=0;i<input.size();++i) target[i]+=mixGain*input[i];
    }
    Point offset(size_t i,Point eye) const {
        for (size_t j=0;j<eye.size();++j) eye[j]-=mouths[i][j];
        return eye;
    }
public:
    explicit OutletAudio(Locations locations,Tracks takes={}):mouths(locations),baked(std::move(takes)) {}
    bool inRange(Point eye) const {
        for (size_t i=0;i<count;++i) {
            const auto d=offset(i,eye);
            if (!(std::hypot(d[0],d[1],d[2])<=CameraWave::maximumDistanceM)) return false;
        }
        return true;
    }
    const CameraWave *path(size_t i) const { return paths[i].wave(); }
    bool append(double start,Signals signals) {
        if (signals.front().empty()) return false;
        for (const auto ch:signals) {
            if (ch.size()!=signals.front().size()) return false;
            for (auto x:ch) if (!std::isfinite(x) || std::abs(x)>1) return false;
        }
        const auto end=start+signals.front().size()/framesPerMs;
        for (size_t i=0;i<count;++i) if (!live[i].append(start,end,signals[i])) return false;
        return true;
    }
    void clear() { live={}; }
    void truncate(double ms) { for (auto& h:live) h.truncate(ms+frameTolerance/framesPerMs); }
    void discardBefore(double ms) { for (auto& h:live) h.discardBefore(ms); }
    std::vector<float> stream(Point eye,bool done) {
        std::vector<float> mix;
        for (size_t i=0;i<count;++i) {
            const auto block=paths[i].stream(live[i],offset(i,eye),done);
            if (block.empty()) return {};
            sum(mix,block);
        }
        monitor(mix);
        return mix;
    }
    Recording listen(Point eye) {
        auto take=std::make_shared<Track>();
        size_t frames=0;
        for (size_t i=0;i<count;++i) {
            const auto dry=baked[i] ? baked[i] : live[i].snapshot();
            if (!dry || (i && dry->pcm.size()!=frames)) return {};
            if (!i) {
                frames=dry->pcm.size();
                take->intervals=dry->intervals;
            }
            const auto mic=paths[i].listen(dry,{},false,offset(i,eye),false);
            if (!mic) return {};
            sum(take->pcm,mic->pcm);
        }
        const auto tail=take->pcm.size()-frames;
        if (tail) {
            const auto end=take->endMs();
            take->intervals.push_back({end,end+tail/framesPerMs,frames,take->pcm.size()});
        }
        monitor(take->pcm);
        return take;
    }
};
} // namespace viewer::audio
