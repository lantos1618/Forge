#pragma once
#include "LiveAudio.hpp"
#include <optional>

namespace viewer::audio {
// The device can consume a vent much faster than the solver can produce
// it. Start a new packet at the applied selector edge, even if the first
// solve advances by less than one sample. Keep the onset together across
// irregular GPU completion times.
class ValveAudio {
    static constexpr size_t packetMs=26, previewMs=500;
    static constexpr size_t packetFrames=packetMs*sampleRate/msPerSecond;
    static constexpr size_t previewFrames=previewMs*sampleRate/msPerSecond;
    static_assert(packetFrames+prefill<capacity);
    std::optional<bool> supplying;
    std::vector<float> pending,vent;
public:
    bool flush(Queue& output) {
        if (pending.empty()) return true;
        if (!output.push(pending)) return false;
        output.flush();
        pending.clear();
        return true;
    }
    void pause() { pending.clear(); }
    bool observe(bool supply,std::span<const float> physical,Queue* output) {
        const bool changed=supply!=supplying;
        if (changed) {
            if (output) flush(*output);
            pending.clear();
            if (!supply) vent.clear();
            supplying=supply;
        }
        if (!supply && vent.size()<previewFrames) {
            const auto n=std::min(previewFrames-vent.size(),physical.size());
            vent.insert(vent.end(),physical.begin(),physical.begin()+n);
        }
        return changed && !supply;
    }
    bool send(Queue& output,std::span<const float> pcm) {
        pending.insert(pending.end(),pcm.begin(),pcm.end());
        return pending.size()<packetFrames || flush(output);
    }
    std::span<const float> release() const { return vent; }
};
}
