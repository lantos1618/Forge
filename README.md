# Forge

**Design a mechanism in TypeScript. Inspect it in 3D. Let an agent test hundreds of variations while you work.**

Forge runs the same TypeScript models and C++20 solvers in the Metal viewer and the headless API. Change a dimension and the next study recalculates geometry, mass, guided motion and linear static stress. The same part names and coordinates carry through to manufacturing exports.

[Launch](#run-the-example) · [Agent API](ts/AGENTS_API.md) · [TypeScript](ts/README.md) · [Builder reference](DSL.md) · [Runtime and state](docs/runtime.md) · [C++](cpp/README.md) · [Benchmarks](cpp/BENCHMARKS.md)

![An 80 by 50 mm aluminium frame with four mounting holes, alongside the stop specimen's mass before and after optimization](docs/media/enclosure.svg)

## How light can the stop be?

In the [sliding cover study](ts/examples/02-enclosure.ts), a 45 N drive pushes a 15.47 g cover along a guide. At the 20 mm limit the solver records a peak reaction of **807 N**.

The study applies that load to a separate rectangular specimen and searches for the lightest thickness that meets the stress and displacement limits. After 88 evaluations, the specimen weighs **0.474 g**, down from **2.074 g**. The frame stays the same.

The peak depends on the simulation timestep. This example demonstrates how to connect the solvers. It does not establish a hardware load rating.

## Run the example

Use Node 24, npm, Make and a C++20 compiler. The first build fetches and verifies [Jolt Physics 5.3.0](THIRD_PARTY.md).

```sh
git clone https://github.com/lantos1618/Forge.git
cd Forge/ts
npm ci
npm test
npm run example
```

The test command builds the native addon and checks the TypeScript API. The example prints mass, travel, peak force and the optimized dimensions. The following commands also run from `ts/`.

### Inspect the model on macOS

Run `npm run view` with a Metal-capable Mac and the Xcode command line tools. This builds and opens **Forge.app** in the repository root. Keep it beside `ts/` and `cpp/`.

Use **File → Open Project…** (⇧⌘O) to browse a folder. Double-click a TypeScript model in **Project** to run it. **Assembly** shows the parts of the running model. See [working with projects](docs/projects.md) for editing helpers, navigating nested files and launching a project from Terminal.

By default Forge opens the [lever](ts/examples/04-lever.ts). Press **2** for the top view and drag the orange grip to the right. Forge detects contact between the pin under the blue arm and the teal carriage as you move. The carriage compresses the spring. Release the mouse or press **Esc** to let the spring push back. Press **R** to reset.

Try setting `leverLift` to **6 mm** and dragging again. The pin passes over the carriage. Press **1** to inspect it in 3D. You can also grab the carriage directly or orbit to drag in another plane. See [how contact works](docs/motion.md).

**Wire stress** toggles the estimated von Mises stress colours. **Spring Model** switches between a 3D beam calculation and a close-coiled formula. At 10 mm of compression the default beam model predicts 2.29 N and about 353 MPa. Change the wire diameter and repeat at the same travel to see what changed.

Press **⌘K** to [search commands and files](docs/projects.md#command-palette). Use **⌘E** to edit the current model in code.

Open **File → Playback template** and press **⌘E** to edit the [spring cart](ts/templates/playback.ts). Its `playbackUI` declaration chooses tools and puts the stiffness control, travel and velocity in a [custom sidebar panel](docs/runtime.md#file-defined-panels). Forge provides the shared player. Press **R** to reset or **Space** to play and pause.

Studies open in **Live**. Press **Space** to run or pause. Open **ⓘ** to see how changes in **Inputs** line up with the solved **State** over time.

To [try another input from the same starting state](docs/runtime.md#branch-from-a-live-checkpoint), scrub back in the engine, burst disk or sliding cover. Change a live input while paused, then press **Space**. **Run here** starts solving immediately from that frame with its original inputs. Both actions replace the later frames. **Play** alone reviews them.

Choose **Baked** to scrub a recording. In the engine, choose the cycle count and click **Bake**. For interactive mechanisms, choose **Capture**, move the parts, then **Finish** to [replay your own inputs](docs/motion.md#run-live-or-replay-a-capture).

| File menu | What to try |
| --- | --- |
| [Loaded arm](docs/loaded-arm.md) | Drag **Load** in **Live** to solve the aluminium arm at that force. Inspect a stress section or compare eleven load levels in **Baked**. |
| [Enclosure](docs/motion.md#guided-slide) | Step the sliding cover forward in **Live**. Choose **Baked** and use the chart button to find the peak stop reaction. |
| [Flexure](ts/examples/03-flexure.ts) | Press **2** and pull the orange tip. Turn on **Bend stress** to find the most loaded section. |
| [Lever](ts/examples/04-lever.ts) | Drag the grip until the pin contacts the carriage. Watch the return spring compress and inspect **Wire stress**. |
| [Air piston](ts/examples/05-pneumatic.ts) | Choose **3D** or **Slice** under **Pressure** and press **R** to watch a sealed charge expand against a steel coil. Compare 1 and 2.5 bar absolute. At 1 bar, try a 4 J heat pulse over 20 ms. |
| [Burst disk](docs/burst-disk.md) | Press **Space** in **Baked** to watch the cover deform at 0.001× while **3D mic** plays the housing sound at 1×. Zoom out and replay to hear the change in travel time and level. |
| [Quick exhaust valve](ts/examples/07-qev.ts) | **S** feeds the pilot. **V** vents it. [Slide the orange plate](docs/motion.md#vent-the-valve) across the outlet to trap air. Pull it clear to lift the loose sheet, or [fit an open or closed chamber](docs/exhaust.md) to compare back pressure. |
| [Four-stroke engine](docs/engine.md) | Drag the flywheel or adjust **Bore**, **Throttle** or **Load** while running. [Script a bake](docs/engine.md#define-a-bake-in-code), press **Space** to hear it and click the spectrogram to seek. Use **Compare runs…** to [compare with a recording](docs/media/engine-spectrogram.png). |
| [Cross-plane V8](docs/v8.md) | Run the crank, eight cylinders and 3D exhaust together on Metal or CPU. Change tailpipe diameter, watch backpressure affect shaft speed and hear both outlets from the camera. |
| [Detonation wave](ts/examples/10-detonation-wave.ts) | Press **Space**. Watch the beam bend and the wave travel around it. Compare **Flexible**, **Rigid** and **Off** in the [pressure and gas slices](docs/motion.md#detonation-wave). [Metal timings](cpp/BENCHMARKS.md#3d-wave-playback) |

The [motion guide](docs/motion.md) explains the assumptions. The coil model estimates elastic stresses. The valve couples uniform chambers to a local 3D air grid. Solid geometry redirects the flow, and pressure at the nozzle changes how quickly the cylinder empties. The four-stroke and burst disk studies use prescribed heat. Sheet failure is an uncalibrated approximation. The dimensionless wave and the beam exchange pressure forces and moving-wall work. The beam uses one bending mode and illustrative material scales.

On supported Macs, **Metal · QEV** means the GPU advances the chambers, slides and free-air grid together. Jolt resolves contact on the CPU between batches. Hover over the badge for step counts and live speed. See [which processor runs each calculation](docs/motion.md#where-forge-runs-the-physics) and the [300 bar benchmark](cpp/BENCHMARKS.md#3d-air-at-300-bar).

**⌘E** opens a resizable code pane beside the model. [Compatible edits preview in memory](docs/projects.md) while the simulation continues. **⌘S** saves the file. Use **⌘R** to rebuild from disk when changing the solver or the structure of a running mechanism. Models execute with Node permissions, so open only trusted projects.

- Drag the background to orbit, Shift-drag to pan and scroll to zoom. Use **F** to frame a selection, **⌘0** to fit visible parts and **1–4** for preset views.
- Choose **File → Enclosure** for the sliding cover study. Expand **cover** in the tree to inspect the plate and handle. Change a dimension with its slider or enter a value in mm.
- **Tools** exports all CAD solids in their current pose as a 3MF, including hidden parts. A mounted coil exports as a separate round-wire part with the current seat spacing. Select one solid for a separate 3MF, a binary STL or a horizontal DXF/SVG section. Arrange the parts in a slicer for printing. The sections are contours for CAM, without tool compensation or machine commands.

### Stream design studies

Send one JSON line per candidate. A worker returns its result as soon as it finishes, so an agent can use the first result to decide what to try next.

```sh
node agent.ts --jobs 4 <<'JOBS'
{"id":"catalog","op":"describe"}
{"id":"short","op":"trace","values":{"travel":15},"maxSamples":32}
{"id":"thin","op":"stress","study":"stop","values":{"stopThickness":1}}
JOBS
```

Match replies by ID. Run `npm run bench:agent` to compare one and four CPU workers and verify that the results agree. The [protocol guide](ts/AGENTS_API.md) covers persistent sessions, error handling and geometry export.

## Change the design

Save this as `ts/study.ts` and run `node study.ts` from the same directory. Each change in travel runs the slide again and passes its new peak load to the stress solver.

```ts
import { createEnclosure } from "./examples/02-enclosure.ts"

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

Forge supports extruded profiles, [3D rigid-body dynamics](docs/motion.md) with automatic contact, pneumatic studies, guided slides and linear static elasticity. The enclosure study transfers the slide’s peak limit reaction to a separate specimen. The [archived valve data](reference/README.md) comes from the retired simulator.
