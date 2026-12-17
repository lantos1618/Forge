# Forge C++20

Compute the mass of a cut profile, solve an assembly, drive a slide and feed its peak reaction into a static stress study. The [native example](examples/enclosure.hpp) connects these operations in one design. The [TypeScript API](../ts) uses the same library through Node-API.

## Build and test

Run these commands from this directory with a C++20 compiler and Make.

```sh
make -j4 test
make bench
```

CMake 3.20 or newer also builds the standalone library, tests and benchmark.

```sh
cmake -S . -B build/cmake -DCMAKE_BUILD_TYPE=Release
cmake --build build/cmake -j4
ctest --test-dir build/cmake --output-on-failure
```

The first build fetches and verifies [Jolt Physics 5.3.0](../THIRD_PARTY.md). Make needs `curl`, `tar` and either `shasum` or `sha256sum`. `make addon` also needs the development headers installed by `npm ci` in [ts](../ts). On macOS, `make viewer viewer-test` builds the optional Objective-C++ and Metal app and tests its camera and timeline. The viewer uses the Node executable found at build time.

## Cut a frame

Save as `frame.cpp` in this directory. After `make`, run `c++ -std=c++20 -Iinclude frame.cpp build/libcad.a build/libJolt.a -pthread -o build/frame && build/frame`. The default design weighs about 17.413 g.

```cpp
#include "cad/engine.hpp"
#include <iostream>

using namespace cad;
using namespace cad::literals;

int main() {
    Param<Millimeters> width{80_mm, 40_mm, 200_mm};
    constexpr Material aluminium{.density = 2700_kg_m3};
    const auto holes = b::circle(2_mm).grid(2, 2, width - 10_mm, 40_mm);
    const auto frame = b::rect(width, 50_mm)
        .cut(b::rect(width - 20_mm, 30_mm))
        .cut(holes)
        .extrude(3_mm)
        .material(aluminium);
    std::cout << frame.massProperties().mass * 1000 << " g\n";
}
```

## Public headers

| Header | Use |
| --- | --- |
| [engine.hpp](include/cad/engine.hpp) | Include the native C++ API. |
| [units.hpp](include/cad/units.hpp) | Dimensioned quantities, materials, bounded parameters and SI literals. |
| [geom.hpp](include/cad/geom.hpp) | [Planar booleans and uniform extrusion](docs/geometry.md), volume, centre of mass and inertia. |
| [assembly.hpp](include/cad/assembly.hpp) | Bodies, groups, geometric mates, fixed links and slide joints. |
| [resolver.hpp](include/cad/resolver.hpp) | Rigid poses and point, plane, concentric and distance constraints. The local Levenberg–Marquardt solver reports remaining degrees of freedom. It commits poses only on convergence. |
| [physics.hpp](include/cad/physics.hpp) | [Guided slide dynamics](docs/physics.md), gravity, friction, damping, springs and limit reactions. |
| [mechanism.hpp](include/cad/mechanism.hpp) | 3D rigid bodies with automatic contact, hinges, slides, fixed joints, damping and springs. The [motion guide](../docs/motion.md) describes the supported geometry. |
| [fea.hpp](include/cad/fea.hpp) | [Linear static elasticity](docs/fea.md) for structured bars or caller-supplied Tet4 meshes with tagged loads. |
| [optimize.hpp](include/cad/optimize.hpp) | Bounded Nelder–Mead with a caller-provided scalar objective and evaluation budget. |
| [ffi.h](include/cad/ffi.h) | C handle lifecycle, binary scene import, body poses, slide stepping and axial stress results. |

### Calling from another runtime

Create one `EngineHandle` per active scene and thread. Load a versioned binary scene using `cad_eval_ir`. The [encoder](../ts/src/IrEncoder.ts) and [decoder](src/scene_ir.cpp) share a little-endian format. Distances in the buffer are metres. Tags retain all 64 bits. Every mutating operation returns zero on success. Read `cad_error` immediately after failure. A failed import preserves the previous scene.

Call `cad_resolve_constraints` before inspecting poses. Use `cad_slide_begin`, `cad_slide_load`, `cad_physics_step` and `cad_slide_read` for a guided body. For an axial study use `cad_define_bar`, `cad_stress_solve` and `cad_stress_read`. The borrowed `cad_stress_field` pointer expires on redefinition, another solve of that study, scene reload or destruction. Call `cad_engine_destroy` when done.

Use `cad_mesh` after resolution to get world-space triangles and feature lines for one solid. Copy the borrowed arrays before requesting the next mesh, reloading the scene or destroying the handle. The [viewer](viewer) renders on the GPU. Meshing and simulation run on the CPU.

The [benchmark report](BENCHMARKS.md) covers native calls and the Node interface. The [ram replay](docs/physics.md#replaying-the-archived-ram) uses recorded forces. The native library has no compressible gas solver.
