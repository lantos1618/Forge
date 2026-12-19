#pragma once
#include <algorithm>
#include <cmath>
#include <deque>

namespace viewer {
// Measure the pointer in wall time, independently of speed presets, skipped
// display ticks, and the time the engine needs to solve one crank degree.
class CrankGesture {
    struct Point { double seconds, degrees; };
    std::deque<Point> path;
    static constexpr double window=0.065, minInterval=1./60;
    static constexpr double degreesPerSecondPerRpm=360./60;
    double origin{}, offset{}, direction{};
    bool anchor{};
public:
    struct Drive { double targetDeg, rpm; };
    bool held() const { return !path.empty(); }
    void begin(double time) {
        path={{time,0}};
        direction=offset=0;
        anchor=true;
    }
    void move(double degrees,double time) {
        if (!held() || time<path.back().seconds) return;
        const auto last=path.back();
        const double change=degrees-last.degrees;
        if (change==0) return;
        // If a slow solve fell behind, reverse from the solved position
        // instead of continuing forward until the mouse catches up.
        if (time-last.seconds>window || change*direction<0) {
            offset=last.degrees;
            anchor=true;
            path={{std::max(last.seconds,time-window),last.degrees}};
        }
        direction=change;
        path.push_back({time,degrees});
        while (path.size()>2 && path[1].seconds<=time-window) path.pop_front();
    }
    Drive command(double shaftDeg,double now) const {
        const auto first=path.front(),last=path.back();
        if (now-last.seconds>window) return {shaftDeg,0};
        const double duration=std::max(minInterval,last.seconds-first.seconds);
        const double rpm=(last.degrees-first.degrees)/(duration*degreesPerSecondPerRpm);
        return {(anchor ? shaftDeg-offset : origin)+last.degrees,rpm};
    }
    void accepted(double shaftDeg) {
        if (anchor) origin=shaftDeg-offset;
        anchor=false;
    }
    void release() { path.clear(); }
};
}
