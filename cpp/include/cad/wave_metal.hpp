#pragma once

#include <memory>
#include <span>
#include "cad/wave_beam.hpp"

namespace cad::wave {

// GPU-resident version of WaveVolume. Fields have two components per
// voxel, pressure and reacted fraction. Both checkpoint formats have
// the same ordering as WaveVolume, including the boundary flux totals.
class MetalVolume {
    struct Impl;
    std::unique_ptr<Impl> impl;
public:
    static bool available();
    MetalVolume(unsigned width,bool reactive,bool corrugated,BeamSpec beam={});
    ~MetalVolume();
    void step();
    size_t fieldSize() const;
    void fields(std::span<float>) const;
    size_t checkpointSize() const;
    void checkpoint(std::span<float>) const;
    void checkpoint(std::span<double>) const;
    void restore(std::span<const float>);
    void restore(std::span<const double>);
    double lastGpuMs() const;
    BeamState beamState() const;
};
} // namespace cad::wave
