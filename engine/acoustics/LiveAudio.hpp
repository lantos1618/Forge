#pragma once
#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <memory>
#include <span>
#include <vector>

namespace viewer::audio {
constexpr size_t sampleRate=48000, msPerSecond=1000;
constexpr size_t prefillMs=50, capacityMs=200;
constexpr size_t prefill=sampleRate*prefillMs/msPerSecond;
constexpr size_t capacity=sampleRate*capacityMs/msPerSecond;
constexpr double framesPerMs=double(sampleRate)/msPerSecond;
constexpr double frameTolerance=1.e-8;

// Some live steps advance less than one physical sample. Batch them
// without forcing a short transient to wait for a full streaming prefill.
inline constexpr double minPacketMs=1, maxWaitMs=250;
inline size_t physicalBatch(double scale) {
    return size_t(std::clamp(scale*maxWaitMs,minPacketMs,double(prefillMs))*framesPerMs);
}

// Intervals are in simulation time. A timed live request can produce PCM
// without advancing a single solver step, and speed can change between blocks.
struct Track {
    struct Interval {
        double start, end;
        size_t first, limit;
    };
    std::vector<float> pcm;
    std::vector<Interval> intervals;
    double endMs() const { return intervals.back().end; }
    double frameAt(double ms) const noexcept {
        const auto it=std::upper_bound(intervals.begin(),intervals.end(),ms,
            [](double t,const Interval& v){return t<v.end;});
        if (it==intervals.end()) return pcm.size();
        if (ms<it->start) return -1;
        return it->first+(ms-it->start)*(it->limit-it->first)/(it->end-it->start);
    }
    double timeAt(double frame) const {
        const auto it=std::upper_bound(intervals.begin(),intervals.end(),frame,
            [](double i,const Interval& v){return i<v.limit;});
        if (it==intervals.end()) return endMs();
        return std::lerp(it->start,it->end,(frame-it->first)/(it->limit-it->first));
    }
};
using Recording=std::shared_ptr<const Track>;
inline Recording recorded(std::vector<float> pcm,double scale=1) {
    if (pcm.empty() || !(scale>0 && std::isfinite(scale))) return {};
    const auto n=pcm.size();
    return std::make_shared<const Track>(Track{std::move(pcm),{{0,n*scale/framesPerMs,0,n}}});
}

// Only the UI mutates the rolling capture. Freeze once when entering review
// and share the immutable PCM between the analysis panel and output device.
class History {
    static constexpr size_t maxSamples=60*sampleRate, maxBlocks=8192;
    struct Block {
        double start,end;
        std::vector<float> samples;
    };
    std::deque<Block> blocks;
    size_t count=0;
    Recording cached;
    void popFront() {
        count-=blocks.front().samples.size();
        blocks.pop_front();
        cached.reset();
    }
public:
    bool empty() const { return !count; }
    std::span<const float> lastBlock() const {
        if (blocks.empty()) return {};
        return blocks.back().samples;
    }
    // Read just enough contiguous input for the current FIR convolution.
    // A jump in worker time breaks the acoustic history. Restores already
    // truncate this tape, so an abandoned future cannot bleed into a run.
    std::vector<float> lastWithPrefix(size_t prefix) const {
        if (blocks.empty()) return {};
        const size_t last=blocks.back().samples.size();
        std::vector<float> window(std::min(count,last+prefix));
        auto cursor=window.size();
        double end=blocks.back().end;
        for (auto it=blocks.rbegin();it!=blocks.rend() && cursor;++it) {
            if (std::abs(end-it->end)>frameTolerance/framesPerMs) break;
            const auto n=std::min(cursor,it->samples.size());
            cursor-=n;
            std::copy_n(it->samples.end()-n,n,window.begin()+cursor);
            end=it->start;
        }
        return window;
    }
    void discardBefore(double ms) {
        while (!blocks.empty() && blocks.front().end<=ms) popFront();
    }
    void truncate(double end) {
        // Checkpoint targets always fall at whole PCM block boundaries.
        while (!blocks.empty() && blocks.back().end>end) {
            count-=blocks.back().samples.size();
            blocks.pop_back();
            cached.reset();
        }
    }
    bool append(double start,double end,std::span<const float> pcm) {
        // Adjacent blocks may express the same endpoint as elapsed time
        // or accumulated frames. Roundoff must not truncate a whole block.
        if (!blocks.empty() && std::abs(start-blocks.back().end)<frameTolerance/framesPerMs)
            start=blocks.back().end;
        if (!(start>=0 && end>start && std::isfinite(end)) || pcm.size()>maxSamples) return false;
        for (auto v:pcm) if (!std::isfinite(v) || std::abs(v)>1) return false;
        truncate(start);
        if (pcm.empty()) return true;
        cached.reset();
        blocks.push_back({start,end,{pcm.begin(),pcm.end()}});
        count+=pcm.size();
        while (count>maxSamples || blocks.size()>maxBlocks) popFront();
        return true;
    }
    Recording snapshot() {
        if (cached || !count) return cached;
        auto result=std::make_shared<Track>();
        result->pcm.reserve(count);
        result->intervals.reserve(blocks.size());
        for (const auto &b:blocks) {
            const auto start=result->pcm.size();
            result->pcm.insert(result->pcm.end(),b.samples.begin(),b.samples.end());
            result->intervals.push_back({b.start,b.end,start,result->pcm.size()});
        }
        return cached=result;
    }
};

// The timestamp is the scheduled presentation time of the first frame.
class Clip {
    static_assert(std::atomic<uint64_t>::is_always_lock_free);
    const Recording samples;
    const double firstMs, scale;
    std::atomic<uint64_t> start{};
    size_t rendered=0;
public:
    Clip(Recording pcm,double ms,double rate) : samples(std::move(pcm)),firstMs(ms),scale(rate) {}
    uint64_t hostStart() const noexcept { return start.load(std::memory_order_acquire); }
    double timeMs(double elapsedMs) const noexcept { return firstMs+std::max(0.,elapsedMs)*scale; }
    size_t pull(float *out,size_t count,uint64_t hostTime) noexcept {
        if (!rendered && count) start.store(hostTime,std::memory_order_release);
        const auto &pcm=samples->pcm;
        size_t n=0;
        for (;n<count;++n) {
            const double pos=samples->frameAt(timeMs((rendered+n)/framesPerMs));
            if (pos<0) { out[n]=0; continue; } // A gap from silent single-stepping.
            if (pos>=pcm.size()) break;
            const auto i=static_cast<size_t>(pos);
            const float b=i+1<pcm.size() ? pcm[i+1] : 0.f;
            out[n]=std::lerp(pcm[i],b,static_cast<float>(pos-i));
        }
        std::fill_n(out+n,count-n,0.f);
        rendered+=count;
        return n;
    }
};

// One producer (the viewer) and one consumer (the audio render callback).
// Each owns its cursor. Only publish a chunk after writing all of its samples.
class Queue {
    static_assert(std::atomic<size_t>::is_always_lock_free);
    std::array<float,capacity> samples{};
    std::atomic<size_t> written{}, read{}, flushThrough{};
    const size_t threshold;
    size_t pendingFrames=0; // Producer only
    bool ready=false;
public:
    explicit Queue(size_t startFrames=prefill):threshold(std::clamp<size_t>(startFrames,1,capacity)) {}
    // Producer-side snapshot. The device may consume more after this read.
    size_t buffered() const noexcept {
        return written.load(std::memory_order_relaxed)-read.load(std::memory_order_acquire);
    }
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

    // A complete physical-time burst can be much shorter than the normal
    // streaming prefill. A watermark avoids latching the next batch open.
    void flush() noexcept {
        flushThrough.store(written.load(std::memory_order_relaxed),std::memory_order_release);
        pendingFrames=0;
    }
    // The solver can advance less than the requested interval. Use the
    // delivered rate to release short 1× batches before a full prefill.
    bool pushPhysical(std::span<const float> block,double scale) {
        if (!push(block)) return false;
        pendingFrames+=block.size();
        if (pendingFrames>=physicalBatch(scale)) flush();
        return true;
    }
    // A late solver frame must never block the output device or repeat the
    // last pulse. Drain any available samples and re-prime after an underrun.
    size_t pull(float *output,size_t count) noexcept {
        if (!count) return 0;
        const auto begin=read.load(std::memory_order_relaxed);
        const auto buffered=written.load(std::memory_order_acquire)-begin;
        if (buffered>=threshold || begin<flushThrough.load(std::memory_order_acquire)) ready=true;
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
