#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <vector>

namespace viewer::audio {
constexpr double lowHz=15, highHz=20000;
constexpr size_t columns=480, rows=150;
constexpr double maxFrequencyZoom=64, maxTimeZoom=columns;
constexpr double decade=10, stepFactors[]={1,2,5,10};
constexpr double tickMantissas[]={1,2,3,5,7};
constexpr double tickTolerance=1.e-9;

// Store the visible interval in full-domain coordinates. The same frequency
// axis runs vertically on the spectrogram and horizontally on the spectrum.
struct Axis {
    double left=0, span=1;
    double at(double position) const { return left+position*span; }
    double position(double value) const { return (value-left)/span; }
    void zoom(double anchor,double factor,double limit) {
        if (!std::isfinite(factor) || factor<=0) return;
        anchor=std::clamp(anchor,0.,1.);
        const auto fixed=at(anchor);
        span=std::clamp(span/factor,1/limit,1.);
        left=std::clamp(fixed-anchor*span,0.,1-span);
    }
    void pan(double delta) {
        left=std::clamp(left-delta*span,0.,1-span);
    }
    // Selection endpoints are relative to the current window. On a log
    // frequency axis this preserves exactly the band between the two pixels.
    void select(double start,double end,double limit) {
        start=std::clamp(start,0.,1.);
        end=std::clamp(end,0.,1.);
        if (start==end || !std::isfinite(start+end)) return;
        const auto centre=at((start+end)/2);
        span=std::max(1/limit,std::abs(start-end)*span);
        left=std::clamp(centre-span/2,0.,1-span);
    }
};

struct FrequencyAxis:Axis {
    double minimum=lowHz,maximum=highHz;
    double extent() const { return std::log(maximum/minimum); }
    double hz(double unit) const { return minimum*std::exp(at(unit)*extent()); }
    double coordinate(double frequency) const { return position(std::log(frequency/minimum)/extent()); }

    // At wide scales prefer decade marks and simple multiples. As the visible
    // range narrows, use regular Hz intervals. Always reserve space for labels.
    std::vector<double> ticks(double spacing) const {
        const auto lo=hz(0),hi=hz(1);
        std::vector<double> values;
        auto add=[&](double f){
            if (f<lo-tickTolerance || f>hi+tickTolerance) return;
            if (values.empty() || coordinate(f)-coordinate(values.back())>=spacing)
                values.push_back(f);
        };
        if (hi/lo>decade) {
            for (double base=std::pow(decade,std::floor(std::log10(lo)));base<=hi+tickTolerance;base*=decade)
                for (double multiple:tickMantissas) add(base*multiple);
        } else {
            const double desired=(hi-lo)*spacing;
            const double base=std::pow(decade,std::floor(std::log10(desired)));
            for (double factor:stepFactors) {
                const double step=base*factor;
                if (step<desired) continue;
                for (double f=std::ceil((lo-tickTolerance)/step)*step;f<=hi+tickTolerance;f+=step) add(f);
                break;
            }
        }
        return values;
    }
};

struct AudioNavigation {
    FrequencyAxis frequency;
    Axis time;
    void zoom(double anchor,double factor,bool timeAxis) {
        if (timeAxis) time.zoom(anchor,factor,maxTimeZoom);
        else frequency.zoom(anchor,factor,maxFrequencyZoom);
    }
    void pan(double dx,double dy,bool waterfall) {
        frequency.pan(waterfall ? dy : dx);
        if (waterfall) time.pan(dx);
    }
    void select(double x1,double y1,double x2,double y2) {
        time.select(x1,x2,maxTimeZoom);
        frequency.select(y1,y2,maxFrequencyZoom);
    }
    void reset() { *this={}; }
};

// Select the loudest native FFT bin in each screen pixel. Where the display
// is finer than the data, interpolate adjacent levels without inventing peaks.
struct BinRange {
    size_t base, first, end;
    double fraction;
    BinRange(double lo,double centre,double hi,size_t count) {
        const double last=count-1;
        centre=std::clamp(centre,0.,last);
        base=std::min<size_t>(centre,count-2);
        fraction=centre-base;
        first=std::ceil(std::clamp(lo,0.,last));
        end=std::ceil(std::clamp(hi,0.,double(count)));
    }
    template<class Bins> float level(const Bins &db) const {
        float peak=std::lerp(double(db[base]),double(db[base+1]),fraction);
        for (size_t i=first;i<end;++i) peak=std::max(peak,float(db[i]));
        return peak;
    }
};

using Trace=std::array<float,columns>;
template<class Bins,class Index>
Trace projectTrace(const Bins &db,const FrequencyAxis &axis,Index index) {
    Trace result;
    for (size_t x=0;x<columns;++x) {
        auto bin=[&](double edge){return index(axis.hz((x+edge)/columns));};
        result[x]=BinRange(bin(0),bin(0.5),bin(1),db.size()).level(db);
    }
    return result;
}
}
