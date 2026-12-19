#pragma once
#include <algorithm>
#include <deque>

namespace viewer::transport {
// The worker accepts at most one request. Use the round trip of that
// request, including IPC, to estimate how much fits in one display tick.
// All durations here are in ms. Integration steps stay solver-owned.
struct LiveBatch {
    double limit{}, sent{}, started{};
    double request(double desired) const {
        return limit>0 ? std::min(limit,desired) : desired;
    }
    void submit(double duration,double now) {
        if (limit>0) { sent=duration; started=now; }
    }
    void complete(double now,double budget) {
        if (sent<=0) return;
        const double cost=now-started;
        // A short request in slow motion doesn't measure full capacity.
        if (cost>0 && (sent>=limit || sent>=budget || cost>budget)) {
            const double estimate=std::clamp(sent*budget/cost,limit/2,limit*2);
            // A late display tick can ask for more than a frame of simulated
            // time. Allow that when the solver can fit it into one wall tick.
            // request() still caps every advance by the actual elapsed time.
            limit=std::min(2*budget,(limit+estimate)/2);
        }
        sent=0;
    }
};

// Compare solved time against wall time over the most recent second.
// Rate changes, seeks and pauses must never count as solver work.
struct LiveRate {
    struct Stamp { double wall,sim; };
    std::deque<Stamp> samples;
    void start(double wall,double sim) { samples={{wall,sim}}; }
    double observe(double wall,double sim) {
        constexpr double windowMs=1000;
        if (samples.empty() || sim<samples.back().sim) start(wall,sim);
        if (wall>samples.back().wall) samples.push_back({wall,sim});
        const double cutoff=wall-windowMs;
        while (samples.size()>2 && samples[1].wall<=cutoff) samples.pop_front();
        auto first=samples.front();
        if (samples.size()>1 && first.wall<cutoff) {
            const auto next=samples[1];
            first.sim+=(next.sim-first.sim)*(cutoff-first.wall)/(next.wall-first.wall);
            first.wall=cutoff;
        }
        return wall>first.wall ? (sim-first.sim)/(wall-first.wall) : 0;
    }
};
}
