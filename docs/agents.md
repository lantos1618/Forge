# Stream CAD jobs to Forge

Keep one process open while an agent explores different dimensions. Send one JSON object per line and consume results as soon as they finish. Each job starts from the model's defaults. Match responses by `id`, since independent jobs may complete in any order.

## Start a session

Use Node 24, npm, Make and a C++20 compiler. Run these commands from the repository root.

```sh
npm ci
npm run build
node sdk/agent.ts --jobs 2
```

The default model is the [enclosure](../examples/02-enclosure.ts). Paste the following lines into the process. You can keep sending jobs after a reply. Close stdin to finish.

```jsonl
{"id":"catalog","op":"describe"}
{"id":"wide","op":"resolve","values":{"width":120}}
{"id":"short","op":"physics","values":{"travel":15}}
{"id":"path","op":"trace","maxSamples":2048,"values":{"travel":15}}
{"id":"thin","op":"stress","study":"stop","values":{"travel":15,"stopThickness":1}}
{"id":"frame","op":"tool","tool":"stl","part":0,"values":{"width":120}}
```

For npm, use `npm run --silent agent -- --jobs 2` so npm's command banner stays off stdout.

## Protocol

The input requires an `id` (string or safe integer) and an `op`. Give each job a distinct ID. Optional `values` maps control names to numbers. Check `describe` for each control’s `unit`. Dimensions use mm, pressures use bar, counts are whole numbers and choices are zero-based indices into `options`. Repeat a patch on every job that needs it. The CLI never applies an earlier job's settings to a later job.

| Operation | Request options | Successful result |
| --- | --- | --- |
| `wave` | Optional `cells` (200, 400 or 800), `reactive` (Boolean) | Runs the complete dimensionless [1D reference](motion.md#one-dimensional-reference). Returns domain bounds, mass and energy balances, and `frames` of `time`, `front`, `peakPressure` and `meanReacted`. Omit model settings. Use the TypeScript `waveBenchmark` function for full fields. |
| `describe` or `schema` | | Control names, bounds and values, available operations, `hasPhysics` for guided motion, `hasMechanism` for 3D rigid bodies, stress study names, tools and indexed parts with assembly paths. Models with `hasMechanism` also return `mechanism.bodies` with each root's name and fixed flag, plus `mechanism.joints` with each joint's name, kind and endpoint names `a` and `b`. `mechanism.coils` gives the method, rate in N/m, mass in kg, peak stress per metre of compression and yield strength in Pa. |
| `resolve` | | Total `mass` in kg, geometric degrees of freedom, residual and named bodies. Each body has a mass in kg, translation in metres and a quaternion ordered w, x, y, z. |
| `physics` | | Guided motion summary. Position is in metres, velocity in m/s, forces in N and times in s. |
| `trace` | Optional `maxSamples`, integer 2–8192, default 2048 | Summary and samples of a motion study or static load sweep. Each slide sample includes `time`, position, velocity, spring and stop forces, and running peak reaction in SI units. |
| `mechanism` | Required `actions` array | Simulated `duration` in seconds and `samples` of body motion, joints and detected contacts in SI units. |
| `stress` | Required `study` name | Static stress summary including force in N, peak von Mises stress in Pa, maximum displacement in metres, safety factor, pass flag and solver diagnostics. The nodal field stays in the worker. |
| `mesh` | Optional `solved` boolean | Scene with per-part `triangles` and `edges` as base64 Float32 buffers in world metres, packed xyz in native byte order. Triangles group three vertices and lines group two. `grams` is in g. |
| `tool` | Required `tool` ID, zero-based `part` for part tools, optional `solved` boolean | `data` contains base64 file bytes or `message` contains text. Discover the extension and scope with `describe`. |

The CLI starts a fresh model for each job. Where `describe` exposes `runMode`, set `values.runMode` to 0 for **Live** or 1 for **Baked**. With `solved: true`, the result depends on the study.

- **Guided slide** runs the finite study to the end in either mode. The mesh response gives final displacement in `motion.offset` in millimetres and moving top-level names in `motion.names`. Apply that displacement to those meshes once. The tool operation already applies the displacement before export.
- **Custom studies** return the initial live frame or the baked sequence in `motion.samples` for a solved mesh. A solved tool export uses the initial dynamic frame or the full applied load for a static study. The loaded arm exports the complete solid with physical displacement, even if the displayed section or scale differs.

Each output line contains `{"id":…,"ok":true,"result":…}` or `{"id":…,"ok":false,"error":…}`. Malformed JSON, missing IDs and oversized requests get a null ID. A failed job leaves the stream usable. JSON represents nonfinite study values such as an infinite unloaded safety factor as null.

## Motion samples

`trace` explicitly requests a fresh finite run even when a model defaults to Live in Forge. It leaves the desktop run alone. `steps` counts intervals before downsampling. The sample budget preserves both endpoints and retains spark markers when space permits. Meshes, poses, overlay buffers and audio stay out of the response.

For [10-detonation-wave.ts](../examples/10-detonation-wave.ts), run `node sdk/agent.ts --model examples/10-detonation-wave.ts` and send `{"id":"volume","op":"trace","maxSamples":11}`. The 3D study returns `dimensionless: true`, peak pressure and mean reacted fraction (0–1). The trace omits the cell arrays. Use [WaveVolume](DSL.md#three-dimensional-wave-volume) to read them in TypeScript.

For a Metal run with the flexible beam, send `{"id":"beam","op":"trace","values":{"backend":2,"axialCells":3,"beam":1},"maxSamples":101}`. Choice index 3 selects 128 × 32 × 32. Set `beam` to 0 for empty, 1 for flexible (default) or 2 for rigid. Change `beamX`, `beamY`, `beamWidth`, `beamHeight` and `thickness` in millimetres. The flexible response includes signed `loadN`, tip shift `mm` and `peakStress` in pascals on illustrative scales. Use `backend: 0` for automatic device selection or `backend: 1` for the CPU reference. The trace keeps every scalar output even when the viewport uses a larger display stride.

For `examples/08-engine.ts`, `examples/09-v8.ts` and `examples/06-burst-disk.ts`, samples report `time` in seconds, `pressureBar` in absolute bar and `temperatureK` in kelvin.

- The [engine](engine.md) adds `angleDeg`, `rpm`, `torqueNm`, `mm` and `velocity` in m/s. `intakeKg` is positive into the cylinder, `exhaustKg` is positive out, and `exhaustJetJ` gives outgoing jet energy in joules. These three quantities describe a single integration step. Downsampling drops the intervening transfers.
- The engine's `exhaust` choices are Pulse (0), Estimated (1) and 3D air (2, default). In 3D air, `outletPa` is the absolute port pressure and `intervalMs` is the last integration interval. The agent trace omits the raw audio-rate pressure arrays. Use the TypeScript iterator for `probePa`. Set `throttlePct` and `loadMilliNm` to change the operating point.
- The [V8](v8.md) reports pressure, temperature and piston travel for cylinder 1 at the top level. Read `cylinders` for all eight and `firingCylinder` for the cylinder sparking at this step (zero otherwise). Shaft `rpm`, gas `torqueNm` and mass transfers cover both banks. Set `throttlePct` and `loadNm` to change the drive.
- In `09-v8.ts`, `exhaust: 0` selects 3D coupling and `exhaust: 1` selects the 1D preview. Set `tailDiameter` in mm and `airPitch` to the index of the requested cell spacing. Each cylinder reports `outletPa` in absolute pascals. In 3D mode, a direct `recording()` includes per-step `tailPa` (gauge Pa) and `tailM3s` (signed volume rate) traces. Viewer frames omit these arrays. The camera uses `audioSourcesM` and separate physical-clock `audioSourcesWav` or live `audioSourcesPCM` channels.
- The disk includes `maxZ` in m, `peakStress` in Pa and `openingArea` in m². The cumulative counters `torn` and `sheared` count mesh splits and released rim supports respectively. All triangles remain in the mesh.

For `examples/01-loaded-arm.ts`, `trace` returns a static sweep of eleven load levels before downsampling. Each sample includes `loadN`, downward tip deflection `mm` and `peakStress` in Pa. Static samples omit time. Use `{"op":"stress","study":"tip","id":"full","values":{"loadN":380}}` to solve only the requested force. Both aluminium studies include an illustrative, uncalibrated `materialLabel` in the trace.

```sh
node sdk/agent.ts --model examples/06-burst-disk.ts --jobs 1 <<'JOBS'
{"id":"off","op":"trace","values":{"spark":0},"maxSamples":2}
{"id":"pulse","op":"trace","values":{"thickness":0.5}}
JOBS
```

### Guided slides

In TypeScript, use `const slide = engine.physics` and `const states = slide.frames()` for a live iterator. The first `states.next()` yields the initial pose. Each subsequent call solves one outer step and returns the next sample in SI units. Pausing calls leaves that iterator's state untouched. It can run beyond the duration given to `sim.record()`. Each call to `engine.physics.frames()` starts an independent simulation with the current settings.

Use `await engine.physics.trace(maxSamples)` in TypeScript or the `trace` operation above. Both run the native dynamics from the initial pose. Samples always include time zero and the final state. The stride in outer steps is `ceil(steps / (maxSamples - 1))`. The final interval can be shorter. A smaller budget skips intermediate observations, while drive checks and integration substeps still run at full frequency. The summary records the release time even if that tick falls between samples.

The default enclosure returns 1,501 states at 1 ms intervals, including its drive release at 4 ms. Use `physics` for just the final summary and peak load during large sweeps.

## Drive a rigid body in 3D

Run `node sdk/agent.ts --model examples/04-lever.ts --jobs 2` from the repository root. Use `describe` to find the movable roots. The two motion jobs apply the same pull. The second moves the carriage out of the pin's reach by changing the initial clearance. The solver discovers contacts from the solids during motion.

```jsonl
{"id":"parts","op":"describe"}
{"id":"contact","op":"mechanism","actions":[{"grab":{"body":"lever","point":[0,90,30]}},{"drag":[60,70,30]},{"ms":600},{"release":true},{"ms":300}]}
{"id":"miss","op":"mechanism","values":{"clearance":36},"actions":[{"grab":{"body":"lever","point":[0,90,30]}},{"drag":[60,70,30]},{"ms":600},{"release":true},{"ms":300}]}
```

Each job starts at rest. Send 1–128 actions with one key each. The desktop’s [Capture and Finish controls](motion.md#run-live-or-replay-a-capture) keep an in-memory replay in the viewer. To reproduce an interaction in the CLI, supply the actions and timing explicitly.

| Action | Effect |
| --- | --- |
| `{"grab":{"body":"lever","point":[x,y,z]}}` | Attach the pointer to a movable root at a current world point. Supply each coordinate in mm from −1,000 to 1,000. The CLI trusts your point and skips viewport picking. |
| `{"drag":[x,y,z]}` | Move the held pointer's target to a world point in the same units and range. The native solver computes the response. |
| `{"ms":n}` | Advance by a positive integer number of milliseconds. A job must advance 1–10,000 ms in total. |
| `{"release":true}` | Detach the pointer. Release before grabbing again. |
| `{"supply":false}` or `{"supply":true}` | On a quick exhaust valve, vent the pilot with `false` or connect it to supply with `true`. This preserves the gas state and body motion. |

Only `ms` advances the solver. Alternate `drag` and `ms` to follow a path. Samples include the initial state, every 5 ms within each time action and its exact endpoint. A job with only `ms` actions lets bodies move freely under the model's loads.

Each sample contains `time` in seconds and the following fields. The last two depend on the model.

| Field | Interpretation |
| --- | --- |
| `bodies` | Keyed by root name. Rotate each design-world vertex by `rotation` (quaternion w, x, y, z), then add `translation` in metres. The vectors `velocity` and `angularVelocity` give centre-of-mass speed and spin in m/s and rad/s. |
| `joints` | Keyed by joint name. `position` and `speed` use metres and m/s for slides, radians and rad/s for hinges. `springForce` is signed in N along the slide. Flexures report `springTorque` in N·m and `stress` and `peakStress` in Pa. Gas slides report `pressure` in absolute Pa, `temperature` in K, `volume` in m³, `gasForce` in N and `heatAdded` in J. Free bodies need no joints. |
| `coils` | Keyed by name. `span` and `compression` in metres, elastic `force` in N, current `stress` and running `peakStress` in Pa, and `bound` at solid height. |
| `contacts` | An array of detected solid pairs. Each item has path arrays `a` and `b`, a world `point` in metres, a unit `normal` from A to B and a signed penetration `depth` in metres. Small negative depths can result from the solver’s contact tolerance. |
| `quickExhaust` | Valve models expose `supplying`, `pilotMass` and `cylinderMass` in kg, and `lipGap` in metres. The mean rates `inletFlow`, `ventFlow`, `transferFlow` and `exhaustFlow` cover the previous sample interval in kg/s. The initial sample gives instantaneous rates. `peakVentFlow` and `peakExhaustFlow` track maxima since the last selector change. |
| `air` | A free-air grid reports `ambient`, `outletPressure` and the highest outlet pressure since reset (`peakPressure`) in absolute Pa. `peakSpeed` is the current maximum speed in m/s across all cells. `portMass` is net inflow from the valve and `boundaryMass` is net outflow to the surroundings, both cumulative since reset. The mass balance in kg is `mass = initialMass + portMass − boundaryMass`. |

For job `contact`, look for paths `["lever","pin"]` and `["carriage"]` in either order. Compare `joints.guide.position` and `joints.guide.springForce` at 0.6 s and 0.9 s to see the return after release. In job `miss`, the lever turns freely and the carriage stays at its starting position.

### Compare pressure and motion

Run `node sdk/agent.ts --model examples/05-pneumatic.ts --jobs 2`. With the default charge choices, index zero selects 1 bar absolute and index three selects 2.5 bar absolute.

```jsonl
{"id":"balanced","op":"mechanism","values":{"chargeBarAbs":0},"actions":[{"ms":200}]}
{"id":"charged","op":"mechanism","values":{"chargeBarAbs":3},"actions":[{"ms":200}]}
```

Compare `joints.stroke.gasForce` with `coils.returnSpring.force` at rest. The initial atmospheric charge has no net gas force. The higher charge reaches an equilibrium near 16.44 mm. Playback speed has no effect on these samples.

### Measure outlet pressure during a valve cycle

Run `node sdk/agent.ts --model examples/07-qev.ts --jobs 1`. Set `values.supplyBarAbs` to a number from 1 to 300 in absolute bar. The `describe` response includes `mechanism.quickExhaust` with the pilot and cylinder joint names and supply pressure in absolute Pa. Its optional `outlet` gives the outlet centre (`origin`) and cell `spacing` in mm, a unit `axis` and integer grid dimensions `width × width × depth`.

```jsonl
{"id":"valve","op":"describe"}
{"id":"cycle","op":"mechanism","actions":[{"ms":18},{"supply":false},{"ms":2},{"supply":true},{"ms":1}]}
```

Compare the charged sample at 18 ms with the vented sample at 20 ms. Check `joints.pilot.pressure`, `quickExhaust.exhaustFlow`, `air.portMass` and the peak rise above ambient, `air.peakPressure - air.ambient`. The last millisecond shows the start of recharge. Supply changes appear in the next time sample.

Samples include `air.grid` in SI units. Its `first` point is the world centre of cell (0, 0, 0), `axes` are the three unit directions and `spacing` is in metres. The CLI skips transferring the large cell buffers. To inspect specific cells in TypeScript, pass the full air snapshot to [`airCell(air, x, y, z)`](DSL.md#inspecting-air-cells).

### Choose a solver for the air grid

Set `FORGE_AIR_BACKEND` when starting the agent. Each sample reports the selected solver in `air.backend` and the device name in `air.device`.

| Setting | Work placement |
| --- | --- |
| `auto` (default) | Uses `coupled` on a supported GPU for compatible assemblies. Other assemblies use `metal` on the same device. Without a compatible GPU it uses `cpu`. |
| `cpu` | Runs the air and valve calculations in double precision on the CPU. Use this for reference comparisons. |
| `metal` | Runs the air grid on the GPU. The CPU advances the valve and bodies. |
| `coupled` | Runs the air grid, valve chambers and mechanical integration on the GPU. Jolt resolves contacts and constraints on the CPU between batches. |

Both GPU modes require a supported Metal device and use single precision for the air field. Coupled mode supports independent slides attached to fixed frames, with axial coils on the pressure-driven slides. A hinge or a linked chain of joints requires CPU motion. Explicit requests for an unavailable device or an unsupported coupled assembly fail.

For example, launch `FORGE_AIR_BACKEND=coupled node sdk/agent.ts --model examples/07-qev.ts --jobs 1` and send the cycle above. Compare counters between samples to see how much work a time interval required. They accumulate from reset.

| Counter | Measurement |
| --- | --- |
| `air.transportSteps` | Active grid updates on the selected backend. A resting field can skip transport while the valve continues to advance. |
| `air.rigidSteps`, `air.chamberSteps` | Mechanical substeps and valve passes integrated on the GPU. Both stay zero in `cpu` and `metal` modes. While a pointer holds a body, the CPU advances motion and chambers until release. |
| `air.contactSteps` | CPU updates of the Jolt contact and constraint solver. |
| `air.submissions` | Metal command buffers submitted. A single submission can advance several substeps. |
| `air.gpuSeconds` | Total GPU command execution time in seconds, excluding host overhead. Use wall time around the job to measure end-to-end throughput. |

## Save binary output

The CLI leaves file naming to the caller. Decode one completed STL job into the current directory with this pipeline.

```sh
printf '%s\n' '{"id":1,"op":"tool","tool":"stl","part":0}' |
  node sdk/agent.ts --jobs 1 |
  node --input-type=module -e '
    import { readFileSync, writeFileSync } from "node:fs"
    const reply = JSON.parse(readFileSync(0, "utf8"))
    if (!reply.ok) throw new Error(reply.error)
    writeFileSync("frame.stl", Buffer.from(reply.result.data, "base64"), {flag: "wx"})
  '
```

## Parallelism and model code

- `--jobs N` sets the worker count from 1 to 64. The default is the smaller of four and Node's available CPU count. Each worker runs one request at a time and waits for its reply to flush before taking more input. Read stdout concurrently while writing large batches to avoid filling both pipes.
- The process reads UTF-8 lines up to 64 KiB each. Blank rows are skipped. Memory use still depends on the model and size of each result. Prefer `resolve` and `stress` for large sweeps and export the shortlisted designs.
- `--model ./path/to/design.ts` imports a **trusted local module** from the current working directory. Its default export is a zero-argument factory returning a fresh [engine](../sdk/README.md). It can also export a `plugins` array. The module loads once per worker. Keep shared module state immutable to make results independent of scheduling.
- The model and plugins run with the process's permissions. Their logs go to stderr. Startup failures and worker crashes stop the process with a nonzero status. Track outstanding IDs if the caller needs to recover interrupted work.

## Compare one and four workers

After building the addon, run `node benchmarks/bench-agent.ts` from the repository root. The benchmark sends the same 1,200 enclosure stop stress requests through two fresh CLI processes. Width cycles from 60 to 159 mm. Each job resolves the model, runs the slide and applies its peak reaction to the stop specimen.

The CSV reports completed jobs, time to the first complete reply, total elapsed time and completed jobs per wall second. Timing starts before process launch and ends at exit, including worker startup, native calculations, pipe transport and reply parsing. The benchmark checks every result against the single-worker run by ID before it prints timings. Repeat the command under similar system load to compare throughput. The measurement covers independent studies, with no viewport or file export.
