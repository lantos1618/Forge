# Forge C++20

The [native enclosure example](../examples/native/enclosure.hpp) computes the mass of a cut profile, solves an assembly, drives a slide and feeds its peak reaction into a static stress study. Interactive mechanisms can also use compression coils and bending hinges. The [TypeScript API](../sdk) uses the same library through Node-API.

## Build and test

Run these commands from the repository root with a C++20 compiler and Make.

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

The first build fetches and verifies [Jolt Physics 5.3.0](../THIRD_PARTY.md). Make needs `curl`, `tar` and either `shasum` or `sha256sum`. `make addon` also needs the development headers installed by `npm ci` at the repository root. On macOS, `make viewer viewer-test` builds the optional Objective-C++ and Metal app and tests its camera and timeline. The viewer uses the Node executable found at build time.

On macOS the build compiles the Metal backends for [free air](metal/air_metal.mm), [wave volumes](metal/wave_metal.mm) and [exhaust manifolds](metal/manifold_metal.mm) with Objective-C++ and links Foundation and Metal. When linking a program that uses the mechanism solver directly against the static archives, append `-framework Foundation -framework Metal` on macOS. Other platforms use the CPU implementation. See the [air benchmark](../benchmarks/README.md#3d-air-at-300-bar) and [V8 benchmark](../docs/v8.md#two-rate-benchmark) to compare solvers.

### CPU build for the TypeScript SDK

The standalone CMake build above requires no Node installation. To build the SDK bridge too, start at the repository root in a clean checkout. The SDK loads `build/cad.node`, so use `build` as the CMake binary directory for these commands.

```sh
npm ci
cmake -S . -B build -DFORGE_PORTABLE_CPU=ON -DFORGE_NODE_ADDON=ON -DCMAKE_BUILD_TYPE=Release
cmake --build build --config Release --parallel 4
ctest --test-dir build -C Release --output-on-failure
npm run check
npm run example
```

`FORGE_PORTABLE_CPU` disables Metal, Apple Dispatch and the ARM NEON exhaust path. `FORGE_NODE_ADDON` builds the same Node-API interface that Make provides. The MSVC configuration uses the export list in the pinned Node-API headers for its import library. Windows execution is unverified. Use the commands above to test this path, as `npm test` invokes Make and rebuilds the addon with platform defaults.

Run `npm run web` after building the addon to use the [WebGPU browser viewer](../docs/webgpu.md). The browser draws all ten examples. The Node worker can run the uniform V8 compute kernels through Dawn even when the C++ addon was built without Metal. The macOS desktop still depends on AppKit, MetalKit, AVFAudio and Accelerate FFTs.

## Cut a frame

Save as `frame.cpp` in the repository root. After `make`, run `c++ -std=c++20 -Iengine/include frame.cpp build/libcad.a build/libJolt.a -pthread -o build/frame && build/frame`. The default design weighs about 17.413 g.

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

## Calculate spring rate and wire stress

The [coil solver](include/cad/coil.hpp) is header-only. It accepts SI values. Save the following as `spring.cpp` and run `c++ -std=c++20 -Iengine/include spring.cpp -o build/spring && build/spring` after creating the build directory.

```cpp
#include "cad/coil.hpp"
#include <iostream>

int main() {
    constexpr cad::coil::Spec wire{
        .method = cad::coil::Method::Beam,
        .wireDiameter = 0.0007,
        .meanDiameter = 0.010,
        .turns = 10,
        .freeLength = 0.058,
        .youngsModulus = 200e9,
        .poissonsRatio = 0.3,
        .density = 7850
    };
    constexpr double compression = 0.010;
    const auto response = cad::coil::solve(wire);
    std::cout << response.rate << " N/m, "
              << response.rate * compression << " N, "
              << response.peakStressPerMetre * compression << " Pa\n";
}
```

This gives approximately **229.4 N/m**, **2.29 N** and **353 MPa**. `Method::Beam` integrates bending, torsion, axial stretch and transverse shear along the helix, with lateral motion and end rotations constrained. Use `Method::Quick` for a close-coiled approximation. It uses `G d⁴ / (8 D³ N)` with shear modulus `G`, wire diameter `d`, mean diameter `D` and turn count `N`.

Both methods return wire mass in kg and sample the inner and outer fibres at 24 intervals per turn. Multiply an entry of `inner` or `outer` by compression in metres to get the estimated von Mises stress in Pa. `peakStressPerMetre` is the largest sampled value per metre of compression. Use only the elastic range. Yield, plastic flow, fatigue, buckling and individual turn collisions are outside this calculation.

### Couple elasticity to motion

- Add a `cad::mechanism::CompressionSpring` to `Config::coils` with body indices, two world seat positions in metres and the wire specification. The initial gap must be at least `solidHeight = (N + 1) d`. Each seat follows its body and carries half the wire mass. The spring pushes along the line between them and unloads at free length. A distance constraint limits compression at solid height. `System::coilProperties(i)` exposes the geometry-derived properties. `System::state().coils[i]` reports the current span, compression, elastic force, stress, peak stress and bind flag. The force excludes the stop reaction.
- To use a prescribed bidirectional slide spring, set `Link::stiffness` in N/m and `Link::rest` in metres. A slide spring and a mounted coil act in parallel if both are present. The [guided enclosure](../examples/native/enclosure.hpp) uses the separate recorded slide API. Edit `.spring={80_N_m,30_mm}` there to change its rate or unloaded coordinate.
- Set `Link::flexure` on a hinge to a rectangular section with width, thickness, represented length and Young's modulus. Its elastic rotational stiffness is `E I / length`, where `I = width × thickness³ / 12`. `Link::damping` uses N·m·s/rad. Joint state reports elastic torque in N·m and estimated outer fibre stress in Pa. The [cantilever](../examples/03-flexure.ts) distributes the bend over several rigid sections with a half interval at the clamp. These estimates describe the modelled bending axis only.

The [native coil tests](../tests/engine/coil_test.cpp) check dimensional scaling, clamped end reactions, quadrature refinement and invalid inputs. Run `npm test` from the repository root after `npm ci` for the [mounted coil](../tests/sdk/mechanism.test.ts), [posed mesh exports](../tests/sdk/coil_mesh.test.ts) and [cantilever](../tests/sdk/flexure.test.ts) checks.

## Public headers

| Header | Use |
| --- | --- |
| [engine.hpp](include/cad/engine.hpp) | Include the native C++ API. |
| [units.hpp](include/cad/units.hpp) | Dimensioned quantities, materials, bounded parameters and SI literals. |
| [geom.hpp](include/cad/geom.hpp) | [Planar booleans and uniform extrusion](../docs/geometry.md), volume, centre of mass and inertia. |
| [assembly.hpp](include/cad/assembly.hpp) | Bodies, groups, geometric mates, fixed links and slide joints. |
| [resolver.hpp](include/cad/resolver.hpp) | Rigid poses and point, plane, concentric and distance constraints. The local Levenberg–Marquardt solver reports remaining degrees of freedom. It commits poses only on convergence. |
| [physics.hpp](include/cad/physics.hpp) | [Guided slide dynamics](../docs/physics.md), gravity, friction, damping, springs and limit reactions. |
| [coil.hpp](include/cad/coil.hpp) | Helical compression spring stiffness, mass, solid height and wire stress estimates. |
| [chamber.hpp](include/cad/chamber.hpp) | Uniform sealed ideal gas, volume work, back pressure and optional heat. Mount `cad::chamber::Spec` on a live slide through `Link::chamber`. |
| [wave.hpp](include/cad/wave.hpp) | `cad::wave::solve(cells, reactive)` returns an independent dimensionless 1D history, including mass and energy balances. |
| [wave_volume.hpp](include/cad/wave_volume.hpp) | 3D wave volume and moving beam boundary. See the [coupled study](../docs/motion.md#detonation-wave). |
| [manifold.hpp](include/cad/manifold.hpp) | Exhaust connections, adaptive volumes and [local time stepping](../docs/v8.md#local-time-stepping). |
| [mechanism.hpp](include/cad/mechanism.hpp) | 3D rigid bodies with automatic contact, hinges, slides, fixed joints, damping, compression coils, flexures and gas chambers. The [motion guide](../docs/motion.md) describes the supported geometry. |
| [fea.hpp](include/cad/fea.hpp) | [Linear static elasticity](../docs/fea.md) for structured bars or caller-supplied Tet4 meshes with tagged loads. |
| [optimize.hpp](include/cad/optimize.hpp) | Bounded Nelder–Mead with a caller-provided scalar objective and evaluation budget. |
| [ffi.h](include/cad/ffi.h) | C handle lifecycle, binary scene import, body poses, slide stepping and axial stress results. |

### Calling from another runtime

Create one `EngineHandle` per active scene and thread. Load a versioned binary scene using `cad_eval_ir`. The [encoder](../sdk/IrEncoder.ts) and [decoder](bindings/scene_ir.cpp) share a little-endian format. Distances in the buffer are metres. Tags retain all 64 bits. Every mutating operation returns zero on success. Read `cad_error` immediately after failure. A failed import preserves the previous scene.

Call `cad_resolve_constraints` before inspecting poses. Use `cad_slide_begin`, `cad_slide_load`, `cad_physics_step` and `cad_slide_read` for a guided body. For an axial study use `cad_define_bar`, `cad_stress_solve` and `cad_stress_read`. The borrowed `cad_stress_field` pointer expires on redefinition, another solve of that study, scene reload or destruction. Call `cad_engine_destroy` when done.

Use `cad_mesh` after resolution to get world-space triangles and feature lines for one solid. Copy the borrowed arrays before requesting the next mesh, reloading the scene or destroying the handle. The [viewer](../desktop) renders with Metal. Geometry and meshing run on the CPU. Some 3D solvers also support [Metal acceleration](../docs/runtime.md).

The [benchmark report](../benchmarks/README.md) covers native calls and the Node interface. The [ram replay](../docs/physics.md#replaying-the-archived-ram) applies a recorded force history.
