#pragma once
#include "cad/mechanism.hpp"
#include <algorithm>
#include <memory>
#include <vector>

namespace viewer {
// Completed solver frames only. The physics world itself stays at the live
// head while the viewer reads the tape. All times are simulation seconds.
class MechanismTape {
    using State=cad::mechanism::State;
    static constexpr std::size_t maxFrames=4096, payloadBudget=96*1024*1024, endpoints=2;
    struct Frame {
        double time;
        std::shared_ptr<const State> state;
    };
    std::vector<Frame> frames;
    std::size_t stride=1, count=0, limit=maxFrames;

    static std::size_t payload(const State& s) {
        auto bytes=[](const auto& v){ return v.capacity()*sizeof(v.front()); };
        return sizeof(State)+sizeof(Frame)+bytes(s.bodies)+bytes(s.joints)+bytes(s.contacts)
             +bytes(s.coils)+(s.air ? bytes(s.air->field) : 0);
    }
public:
    void clear() {
        frames.clear();
        count=0;
        stride=1;
        limit=maxFrames;
    }
    std::size_t size() const { return frames.size(); }
    const State& state(std::size_t index) const { return *frames.at(index).state; }
    double time(std::size_t index) const { return frames.at(index).time; }
    std::size_t indexAt(double seconds) const {
        const auto end=std::upper_bound(frames.begin(),frames.end(),seconds,
            [](double t,const Frame& frame){ return t<frame.time; });
        return end==frames.begin() ? 0 : std::size_t(end-frames.begin()-1);
    }
    void append(double seconds,std::shared_ptr<const State> state) {
        // Keep the first and newest sample, halving the intermediate sample
        // density as needed. Air frames already have an immutable owner.
        limit=std::min(limit,std::max(endpoints,payloadBudget/payload(*state)));
        if (count && (count-1)%stride) frames.pop_back();
        while (frames.size()>=limit) {
            for (std::size_t i=2;i<frames.size();i+=2) frames[i/2]=std::move(frames[i]);
            frames.resize((frames.size()+1)/2);
            stride*=2;
        }
        frames.push_back({seconds,std::move(state)});
        ++count;
    }
};
}
