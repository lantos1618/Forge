#pragma once
#include "Microphone.hpp"

namespace viewer::audio {
// A compact source outside the finite grid. The main signal is the signed
// pressure on its open faces. Only the separate pilot vents directly to
// atmosphere, with p' = (d massFlow / dt) / (4 pi r) at the reference mic.
class ExteriorMicrophone {
    static constexpr double pi=std::numbers::pi;
    static constexpr double pilotBandwidthHz=3500, rumbleHz=48;
    // Fixed monitor gain across the regulator range, including low-pressure
    // trials. Never normalize a quiet or blocked release to full scale.
    static constexpr double kneePa=300, fullScalePa=6000, headroom=0.85;
    static inline const double pilotBlend=-std::expm1(-2*pi*pilotBandwidthHz/sampleRate);
    static inline const double scale=headroom/std::asinh(fullScalePa/kneePa);
    // Two-pole Butterworth high-pass after gain compression. An asymmetric
    // positive pressure pulse would otherwise leave a large subsonic offset.
    static inline const double k=std::tan(pi*rumbleHz/sampleRate);
    static inline const double norm=1/(1+std::numbers::sqrt2*k+k*k);
    static inline const double a1=2*(k*k-1)*norm, a2=(1-std::numbers::sqrt2*k+k*k)*norm;
    double lastFlow{},jet{},first{},second{};
    static double compress(double pa) { return scale*std::asinh(pa/kneePa); }
public:
    void reset(double pressurePa,double flow) {
        lastFlow=flow;
        jet=0;
        first=-norm*compress(pressurePa);
        second=-first;
    }
    float sample(double pressurePa,double flow) {
        const auto radiation=(flow-lastFlow)*sampleRate/(4*pi*referenceDistanceM);
        lastFlow=flow;
        jet+=pilotBlend*(radiation-jet);
        const double input=compress(pressurePa+jet)*norm;
        const double out=input+first;
        first=second-2*input-a1*out;
        second=input-a2*out;
        return float(std::clamp(out,-headroom,headroom));
    }
};
}
