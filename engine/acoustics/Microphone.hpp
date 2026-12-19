#pragma once
#include "LiveAudio.hpp"
#include <numbers>

namespace viewer::audio {
// Listening gain, not calibrated SPL. Use the same bounded free-field
// spreading approximation for all sources in the orthographic viewer.
constexpr double referenceDistanceM=0.15;
inline double cameraGain(double distanceMetres) {
    if (!std::isfinite(distanceMetres) || distanceMetres<0) return 0;
    return referenceDistanceM/std::hypot(referenceDistanceM,distanceMetres);
}

// Convert a pressure trace (Pa) to a bounded mono monitor. Prime with the
// initial pressure so a stationary charge is silent, even at high pressure.
class PressureFilter {
    static constexpr double dcHz=12, headroom=0.30, compression=8;
    static inline const double blend=-std::expm1(-2*std::numbers::pi*dcHz/sampleRate);
    double mean{};
    bool primed{};
public:
    static constexpr double referencePa=3000;
    void reset(double pressurePa) {
        primed=std::isfinite(pressurePa);
        mean=primed ? pressurePa : 0;
    }
    float sample(double pressurePa,double gain=1) {
        if (!primed || !std::isfinite(pressurePa)) {
            reset(pressurePa);
            return 0;
        }
        mean+=blend*(pressurePa-mean);
        // Preserve small fluctuations and distinguish large pressure swings
        // over several decades, without changing gain from frame to frame.
        const double x=(pressurePa-mean)*gain/referencePa;
        return float(headroom*std::tanh(std::asinh(compression*x)/compression));
    }
};
} // namespace viewer::audio
