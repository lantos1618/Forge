# Valve Lab

**Watch a piston shift, a ram extend and an exhaust jet form in ten milliseconds of simulated time.**

Build a mechanism in TypeScript, watch pressure move the parts, then scrub back to the moment a seal opens. Valve Lab puts the cutaway, the controls and the measurements on one timeline.

[Run on macOS](#run-on-macos) · [Explore the API](#build-a-mechanism-in-typescript) · [Read the guide](GUIDE.md) · [View benchmarks](https://github.com/lantos1618/ValveLab/blob/cpp/cpp/BENCHMARKS.md)

![Valve Lab recording showing pressure in the pilot and cylinder, the moving ram, and gas leaving the exhaust](docs/media/valve-lab.gif)

*The macOS solver recorded 92 frames over 10.38 ms of simulated time. The loop plays in 8.77 seconds and ends before the ram returns.*

## Why is the ram still moving?

At **3.38 ms** in the recording, the exhaust is already passing **114.55 g/s**. The ram has travelled just **55.45 mm** of its 150 mm stroke. The cylinder still holds 23.29 bar absolute. Scrub the timeline to see when the spring finally overcomes the gas load.

- **Follow the flow.** Switch from a 3D cutaway to the section view. Inspect the pressure field, turn on streamlines and probe the gas at the valve seat.
- **Change one thing.** Adjust the spring, gas mixture or exhaust opening. Replay the cycle and compare pressure, travel and force.
- **Read the design.** [QEV.ts](Examples/QEV.ts) defines the pneumatic assembly. [Car.ts](Examples/Car.ts) shows how one slider can resize both wheels and change their inertia.

[See the workspace during discharge](Handoff/section-0.19.0.png) · [Inspect the simulation model](PERFORMANCE.md) · [Mac app scripting reference](DSL.md)

## Run on macOS

Use a Metal-capable Mac with Xcode installed. The app builds locally from source.

```sh
git clone https://github.com/lantos1618/ValveLab.git
cd ValveLab
./build.command
open "Valve Lab.app"
```

Press **Space** to run, **S** to supply the pilot and **E** to vent it. Press **V** to follow the valve or **R** to frame the ram. Pause and drag the timeline to inspect an earlier state.

<details>
<summary>Record your own cycle or verify the build</summary>

```sh
"Valve Lab.app/Contents/MacOS/ValveLab" --record-cycle "$PWD/cycle.gif"
./verify.command
```

The recorder exports solver snapshots as a looping GIF. Verification checks the numerical references, gas flow, moving parts and editor.

</details>

## Build a mechanism in TypeScript

The experimental [`cpp` branch](https://github.com/lantos1618/ValveLab/tree/cpp) gives you a separate TypeScript API backed by C++20. Sketch a part, give it a material, constrain its motion and use the reaction load in a stress study.

```ts
const mounts = b.circle(2).grid(2, 2, 70, 40)

const frame = b.rect(80, 50)
  .cut(b.rect(60, 30))
  .cut(mounts)
  .extrude(3)
  .material(Aluminium6061)
  .expose({ mounts })
```

Try the [sliding cover example](https://github.com/lantos1618/ValveLab/blob/cpp/ts/examples/enclosure.ts) with Node 24, npm, Make and a C++20 compiler. From the repository root, run

```sh
git switch cpp
cd ts
npm ci
npm test
npm run example
```

The example computes the cover mass from its geometry, drives it to a stop and searches for a lighter rectangular test piece under the sampled load.

[TypeScript API](https://github.com/lantos1618/ValveLab/blob/cpp/ts/README.md) · [C++ API](https://github.com/lantos1618/ValveLab/tree/cpp/cpp) · [Measured performance](https://github.com/lantos1618/ValveLab/blob/cpp/cpp/BENCHMARKS.md)

## What the models cover

The Mac app uses Swift and Metal. Its gas solver couples an XY section to a local 3D volume around the valve seat. Detailed flow runs slower than real time. The C++ engine currently handles geometry, assembly constraints, a guided slide and linear static elasticity. The Mac app still runs its own solver.

These are numerical experiments. The models do not establish pressure ratings or predict hardware failure.
