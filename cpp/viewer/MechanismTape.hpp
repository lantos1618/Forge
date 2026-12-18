#pragma once
#include "cad/mechanism.hpp"
#include <algorithm>
#include <deque>
#include <memory>
#include <optional>
#include <span>
#include <vector>

namespace viewer {
// Immutable solver frames in simulation seconds. The world stays at the
// live head during review. No matter how often the viewer seeks, it cannot
// modify a saved pose, its stress field or the corresponding pressure trace.
class MechanismTape {
    using State=cad::mechanism::State;
    using GasSample=cad::mechanism::GasSample;
    static constexpr std::size_t maxFrames=4096, payloadBudget=96*1024*1024, endpoints=2;
    static constexpr std::size_t recentFrames=600, recentBudget=48*1024*1024;
    struct Frame {
        double time;
        std::shared_ptr<const State> state;
        std::vector<GasSample> gas;
        std::size_t payload() const {
            auto bytes=[](const auto& v){ return v.capacity()*sizeof(v.front()); };
            return sizeof(State)+sizeof(Frame)+bytes(state->bodies)+bytes(state->joints)+bytes(state->contacts)
                 +bytes(state->coils)+(state->air ? bytes(state->air->field) : 0)+bytes(gas);
        }
    };
    std::deque<Frame> frames;
    std::size_t stride=1, count=0, limit=maxFrames, recentBytes=0;
public:
    void clear() {
        frames.clear();
        count=recentBytes=0;
        stride=1;
        limit=maxFrames;
    }
    std::size_t size() const { return frames.size(); }
    const State& state(std::size_t index) const { return *frames.at(index).state; }
    double time(std::size_t index) const { return frames.at(index).time; }
    std::span<const GasSample> gas(std::size_t index) const { return frames.at(index).gas; }
    std::size_t indexAt(double seconds) const {
        const auto end=std::upper_bound(frames.begin(),frames.end(),seconds,
            [](double t,const Frame& frame){ return t<frame.time; });
        return end==frames.begin() ? 0 : std::size_t(end-frames.begin()-1);
    }
    std::size_t nearest(double seconds) const {
        const auto i=indexAt(seconds);
        return i+1<size() && seconds-time(i)>time(i+1)-seconds ? i+1 : i;
    }
    void append(double seconds,std::shared_ptr<const State> state,std::span<const GasSample> gas={}) {
        // An explicit capture keeps both endpoints, thinning the interior.
        Frame frame{seconds,std::move(state),{gas.begin(),gas.end()}};
        limit=std::min(limit,std::max(endpoints,payloadBudget/frame.payload()));
        if (count && (count-1)%stride) frames.pop_back();
        while (frames.size()>=limit) {
            for (std::size_t i=2;i<frames.size();i+=2) frames[i/2]=std::move(frames[i]);
            frames.resize((frames.size()+1)/2);
            stride*=2;
        }
        frames.push_back(std::move(frame));
        ++count;
    }
    void appendRecent(double seconds,std::shared_ptr<const State> state,std::span<const GasSample> gas={}) {
        // Live rewind keeps adjacent samples and never decimates audio.
        frames.push_back({seconds,std::move(state),{gas.begin(),gas.end()}});
        recentBytes+=frames.back().payload();
        while (size()>endpoints && (size()>recentFrames || recentBytes>recentBudget)) {
            recentBytes-=frames.front().payload();
            frames.pop_front();
        }
    }
};

class MechanismTimeline {
    using State=cad::mechanism::State;
    using GasSample=cad::mechanism::GasSample;
    MechanismTape history, capture;
    bool recording=false, baked=false;
    std::optional<std::size_t> cursor;
    // There is at most one outstanding air batch. Keep the ruler, sample
    // indices and replay audio frozen until the viewer leaves live history.
    struct Deferred {
        double time;
        std::shared_ptr<const State> state;
        std::vector<GasSample> gas;
    };
    std::optional<Deferred> deferred;
public:
    bool isBaked() const { return baked; }
    bool isLive() const { return !cursor; }
    bool capturing() const { return recording; }
    std::size_t captured() const { return capture.size(); }
    const MechanismTape& tape() const { return baked ? capture : history; }
    std::size_t index() const { return cursor.value_or(history.size() ? history.size()-1 : 0); }
    enum class Reset { Restart, Replace };
    void reset(Reset mode) {
        history.clear();
        deferred.reset();
        cursor.reset();
        baked=false;
        if (mode==Reset::Replace || recording) capture.clear();
        if (mode==Reset::Replace) recording=false;
    }
    void append(double seconds,std::shared_ptr<const State> state,std::span<const GasSample> gas={}) {
        if (recording) capture.append(seconds,state,gas);
        if (!baked && cursor) deferred.emplace(Deferred{seconds,std::move(state),{gas.begin(),gas.end()}});
        else history.appendRecent(seconds,std::move(state),gas);
    }
    void startCapture(std::shared_ptr<const State> live) {
        if (!isLive()) return;
        capture.clear();
        recording=true;
        if (history.size()) capture.append(history.time(index()),std::move(live));
    }
    void latest() {
        cursor.reset();
        baked=false;
        if (deferred) {
            history.appendRecent(deferred->time,std::move(deferred->state),deferred->gas);
            deferred.reset();
        }
    }
    void reviewCapture() {
        if (!capture.size()) return;
        latest();
        recording=false;
        baked=true;
        cursor=0;
    }
    void seek(std::size_t i) {
        if (!tape().size()) return;
        const auto last=tape().size()-1;
        if (!baked && i>=last) latest();
        else cursor=std::min(i,last);
    }
};
}
