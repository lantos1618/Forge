# Valve Lab

**Draw a part in TypeScript. Use its mass to simulate motion, then use the reaction force to size the part that stops it.**

Valve Lab is a C++20 library with a typed TypeScript API for parametric CAD, guided motion and linear static finite element analysis. Change a dimension once and the engine recalculates the geometry, loads and stress when you next run the study.

[Run the example](#run-the-example) · [TypeScript API](ts/README.md) · [Builder reference](DSL.md) · [C++ API](cpp/README.md) · [Benchmarks](cpp/BENCHMARKS.md)

![An 80 by 50 mm aluminium frame with four mounting holes, alongside the stop specimen's mass before and after optimization](docs/media/enclosure.svg)

## How light can the stop be?

In the [sliding cover study](ts/examples/enclosure.ts), a 45 N drive pushes a 15.47 g cover along a guide. At the 20 mm limit the solver records a peak reaction of **807 N**.

The study applies that load to a separate rectangular specimen and searches for the lightest thickness that meets the stress and displacement limits. After 88 evaluations, the specimen weighs **0.474 g**, down from **2.074 g**. The frame stays the same.

The peak depends on the simulation timestep. This example demonstrates how to connect the solvers. It does not establish a hardware load rating.

## Run the example

Use Node 24, npm, Make and a C++20 compiler.

```sh
git clone https://github.com/lantos1618/ValveLab.git
cd ValveLab/ts
npm ci
npm test
npm run example
```

The test command builds the native addon and checks the TypeScript API. The example prints mass, travel, peak force and the optimized dimensions.

## Change the design

Save this as `ts/study.ts` and run `node study.ts` from the same directory. Each change in travel runs the slide again and passes its new peak load to the stress solver.

```ts
import { createEnclosure } from "./examples/enclosure.ts"

const engine = createEnclosure()

for (const travel of [10, 15, 20]) {
  engine.set({ travel })
  const motion = await engine.physics.run()
  const stop = await engine.stress.stop.solve()
  console.log({ travel, peakN: motion.peakReactionForce, safetyFactor: stop.safetyFactor })
}
```

To build your own model, start with the [TypeScript guide](ts/README.md). It covers profiles, material properties and a complete stress study.

## Use C++ directly

The native library and its test suite require only a C++20 toolchain and Make. From the repository root, run

```sh
make -C cpp -j4 test
make -C cpp bench
```

Explore [profile geometry](cpp/docs/geometry.md), [assembly constraints](cpp/include/cad/assembly.hpp), [slide dynamics](cpp/docs/physics.md) and [tetrahedral elasticity](cpp/docs/fea.md). The C++ interface also accepts custom tetrahedral meshes and tagged loads.

## Scope

The current release is a library. It supports extruded planar profiles, one guided slide per motion study and linear static elasticity. The [archived valve recording and measurements](reference/README.md) come from the retired desktop simulator. Live gas flow and the desktop editor are outside the current API.
