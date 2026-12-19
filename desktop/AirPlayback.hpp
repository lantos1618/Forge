#pragma once
#include <algorithm>

namespace viewer::air {
// All values in seconds. A batch is a request to the mechanical system,
// which still chooses its own stable mechanical and acoustic substeps.
class Playback {
    static constexpr double workBudget=0.008, sampleWindow=0.25;
    static constexpr double firstBatch=50.e-6, minEstimate=1.e-6;
    static constexpr double maxGrowth=2, maxJitterShare=0.25;
    double estimate{}, deadline{}, previous{}, sampleTime{}, sampleAdvance{};

public:
    struct Batch { double advance, displayAt; };
    bool running{};
    double elapsed{}, liveRate{}, lastWork{}, lastAdvance{};

    void start(double now) {
        running=true;
        previous=deadline=now;
        estimate=firstBatch;
        sampleTime=sampleAdvance=liveRate=0;
    }

    // Learn throughput from completed work. Start small on a change of
    // valve state since a previously idle exterior may suddenly be active.
    Batch request(double now,double scale,bool switching) {
        if (switching) estimate=std::min(estimate,firstBatch);
        const double advance=std::min(estimate,scale*workBudget);
        const double interval=advance/scale;
        // Allow for small dispatch jitter without building a backlog of
        // wall time to simulate after a stall.
        deadline=std::max(deadline,now-maxJitterShare*interval)+interval;
        return {advance,deadline};
    }

    void complete(Batch batch,double work,double now) {
        lastAdvance=batch.advance;
        lastWork=work;
        const double growth=work>0 ? std::min(workBudget/work,maxGrowth) : maxGrowth;
        estimate=std::max(minEstimate,batch.advance*growth);
        if (work>workBudget) deadline=now;
        elapsed+=now-previous;
        sampleTime+=now-previous;
        previous=now;
        sampleAdvance+=batch.advance;
        if (sampleTime>=sampleWindow || (liveRate==0 && sampleTime>0)) {
            liveRate=sampleAdvance/sampleTime;
            sampleTime=sampleAdvance=0;
        }
    }
};
} // namespace viewer::air
