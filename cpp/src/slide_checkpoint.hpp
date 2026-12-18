#pragma once
#include "cad/ffi.h"
#include "cad/physics.hpp"

namespace cad::physics {
// Only the running joint and its loads change during a guided study. Keep the
// complete integrator state, including contact and peak reactions, by value.
struct SlideCheckpoint {
    Slide slide;
    Force axial;
    Vec3 gravity;
};

SlideCheckpoint saveSlide(EngineHandle&);
CadSlide restoreSlide(EngineHandle&, const SlideCheckpoint&);
}
