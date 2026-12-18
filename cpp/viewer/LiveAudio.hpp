#pragma once
#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <span>

namespace viewer::audio {
constexpr size_t sampleRate=48000, msPerSecond=1000;
constexpr size_t prefillMs=50, capacityMs=200;
constexpr size_t prefill=sampleRate*prefillMs/msPerSecond;
constexpr size_t capacity=sampleRate*capacityMs/msPerSecond;

// One producer (the viewer) and one consumer (the audio render callback).
// Each owns its cursor. Only publish a chunk after writing all of its samples.
class Queue {
    static_assert(std::atomic<size_t>::is_always_lock_free);
    std::array<float,capacity> samples{};
    std::atomic<size_t> written{}, read{};
    bool ready=false;
public:
    bool push(std::span<const float> block) {
        if (block.empty()) return true;
        const auto end=written.load(std::memory_order_relaxed);
        const auto buffered=end-read.load(std::memory_order_acquire);
        if (block.size()>capacity-buffered) return false;
        for (auto v:block) if (!std::isfinite(v) || std::abs(v)>1) return false;
        const auto offset=end%capacity, first=std::min(capacity-offset,block.size());
        std::copy_n(block.data(),first,samples.data()+offset);
        std::copy_n(block.data()+first,block.size()-first,samples.data());
        written.store(end+block.size(),std::memory_order_release);
        return true;
    }

    // A late solver frame must never block the output device or repeat the
    // last pulse. Drain any available samples and re-prime after an underrun.
    size_t pull(float *output,size_t count) noexcept {
        if (!count) return 0;
        const auto begin=read.load(std::memory_order_relaxed);
        const auto buffered=written.load(std::memory_order_acquire)-begin;
        if (buffered>=prefill) ready=true;
        const auto n=ready ? std::min(buffered,count) : 0;
        const auto offset=begin%capacity, first=std::min(capacity-offset,n);
        std::copy_n(samples.data()+offset,first,output);
        std::copy_n(samples.data(),n-first,output+first);
        std::fill_n(output+n,count-n,0.f);
        read.store(begin+n,std::memory_order_release);
        ready=n==count;
        return n;
    }
};
}
