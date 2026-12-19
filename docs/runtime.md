# Forge runtime and state ownership

A model is trusted TypeScript executed by Node. Its default export is a factory that returns a design. Forge supplies geometry, solvers and the viewer. **The model decides which physical quantities are connected.** Extruding a cylinder creates a solid. To give it a gas state, the model must also declare a chamber or provide a study that computes pressure and work.

## Who owns playback

**Model authors describe the experiment. Forge provides the player.** If changing a label, unit, input or result requires editing AppKit, that choice belongs in the model declaration. If changing a key binding, seek rule or audio buffer requires editing every model, that choice belongs in Forge.

| Model TypeScript | Forge |
| --- | --- |
| Choose elapsed time, dimensionless time or static load, declare the controls, their units and when edits take effect. | Draw the mode switch, ruler, speed picker, playback buttons and parameter sidebar. Handle keyboard, mouse, accessibility and layout. |
| Provide fresh live and bake functions, initial conditions, valid step size and an end condition. | Request work at the selected rate, store delivered results, handle pause, step, seek, replay and audio scheduling. |
| Return poses, fields, labelled numeric readouts and optional sound or pressure data. | Render the same results in the viewport, footer, charts, speaker and spectrogram. |
| Save a complete solver snapshot and provide a way to restore it if the solver supports branching. | Track saved inputs and checkpoint IDs, bound memory and replace future results only after a successful restore. |

### Start a model

Open **File → Playback template** and press **⌘E** to inspect the [spring cart](../examples/templates/playback.ts). Copy it beside the original under a new name to keep its relative import working. Press **Space**, rewind, change the spring stiffness (`stiffnessNPerM`), then play again. The cart starts the new trajectory with its saved position and velocity. Switch to **Baked**, set the duration (`durationMs`) and click **Bake** to calculate a finite run.

The template uses [`definePlayback`](../sdk/StudyPlayback.ts) to register the providers and their metadata. Both paths use the same integrator. Replace the cart's model, integration state, readouts and control lists with your own. Omit `checkpoint` for review-only history. No window code or timer is required. See the [API](DSL.md#solver-checkpoints) for snapshot rules.

### File-defined panels

Set `playbackUI` in [the TypeScript template](../examples/templates/playback.ts). Its **Cart motion** panel puts the stiffness input next to travel and velocity from the selected sample. The [enclosure](../examples/02-enclosure.ts) uses the same interface for drive force and travel.

- Choose optional tools with `controls`. Omit the list for automatic selection, or pass an empty list for the core player.
- List sections under `panels`. Leave `placement` out for the sidebar, or choose `PanelPlacement.Left` or `PanelPlacement.Right` to float a section beside the model. Each section can group existing inputs and numeric readouts. Moving an input keeps its validation and its live or bake behaviour.
- Move a native mechanism tool into a side panel with `widget`. The [quick exhaust model](../examples/07-qev.ts) places gas controls on the left, with motion, stress and a regulator input on the right. Edit the placements to switch sides. Each panel folds when you click its heading. Narrow viewports start with the side panels folded.
- Edit a panel title, regroup inputs or change the set of tools during a compatible live preview. The viewer keeps the solver and playhead. Changing the solver or its setup still follows the model's edit rules.

For a study, readouts use numeric fields on the selected sample. Native mechanisms expose elapsed time, travel and velocity of the first slider, its spring force when available, and peak stress for flexible parts. Pressure and temperature come from the first chamber. For quick exhaust, motion and gas readings follow the cylinder. Unavailable fields show a dash.

See [the playback UI contract](DSL.md#playback-ui) for the available tools and binding rules.

### One set of controls, different data

One [playback component](../desktop/PlaybackControls.h) owns the [ruler](../desktop/PlaybackRuler.mm), keyboard shortcuts, clock, speed and button order. **Reset**, **Play/Pause**, **Previous** and **Next** stay in place when optional tools change. [StudyPlayer](../desktop/StudyPlayer.mm) requests samples from the worker. [MechanismPlayer](../desktop/MechanismPlayer.mm) steps an interactive native world. Their data sources determine the available actions.

- **Dynamic study** — time in seconds or milliseconds. Play from history to catch up, or edit a supported input to branch.
- **Interactive mechanism** — recent time history is automatic. Play resumes the solver at the live edge. Use **Capture** for a longer replay. A pose cannot restore contacts and air solver state.
- **Static equilibrium** — the ruler is load in newtons. Play sweeps loads at a presentation speed. Each point is an equilibrium solution, with no physical time implied.
- **[Detonation wave](motion.md#detonation-wave)** — the shared ruler tracks dimensionless time. The viewer owns the [section cursor](../desktop/SlicePanel.mm) and camera. Moving the cursor only inspects cells. The native solver integrates pressure over the immersed beam at each gas substep.

## Where the work happens

| Owner | Inputs and responsibilities | State or outputs |
| --- | --- | --- |
| Model author in [examples](../examples) | Declare controls, dimensions, materials, geometry, mates and study inputs. Optional `live()` and `recording()` factories compose solvers, map results to parts and set bake defaults. | Model-specific parameter mapping, initial conditions, sample fields, geometry replacements, pose and audio choices. |
| Forge TypeScript [builders](../sdk/ModelBuilders.ts) and [engine](../sdk/Engine.ts) | Validate control patches, evaluate the model, encode its assembly through [IrEncoder](../sdk/IrEncoder.ts) and call the [native addon](../engine/bindings/node.cpp). | Immutable current settings, lazily evaluated scene, cached stress results and motion summary. A changed setting invalidates that cache. Mesh snapshots belong to the caller. |
| Forge native CAD and physics | Resolve mates, tessellate solids, calculate mass properties and execute the selected native solvers. | Assembly transforms, residual and degrees of freedom. Each running mechanism, slide or exhaust domain owns its numerical state. |
| Forge [viewer worker](../sdk/viewer.ts) | Import the selected factory, apply parameter patches, advance the current iterator, pack mesh and sample data, dispatch export tools. | One session per open model. Retains the active engine, current live iterator owner, study or slide result and plugin registry. |
| [WebGPU viewer](webgpu.md) | A local Node session runs the selected example. The browser owns its camera, parameter controls, playback and WebGPU rendering. | [WebGPU compute](../sdk/WebGPUWorker.ts) keeps the active uniform V8 field on the device between batches. The SDK retains checkpoint data on the CPU. |
| Native [workspace](../desktop/App.mm) | [ModelSession](../desktop/ModelSession.mm) sends JSON lines. Desktop replies carry two little-endian 32-bit lengths, JSON and an optional raw Float32 live volume. Ordinary CLI clients still receive JSON lines. [StudyPlayer](../desktop/StudyPlayer.mm) handles study playback. [MechanismPlayer](../desktop/MechanismPlayer.mm) drives native rigid mechanisms directly. | Camera, selection, playback, draft inputs, audio and captures. [Viewport](../desktop/Viewport.mm) presents Metal frames. The solver backend depends on the study. |

The [agent CLI](agents.md) runs independent jobs from model defaults. Its worker pool does not share a running desktop session. Repeat all required control overrides for each job.

### CAD constraints

[Assembly resolution](../engine/geometry/assembly.cpp) uses a [damped least-squares solve](../engine/geometry/resolver_lm.cpp). Each root part is one rigid body. Nested assemblies move together. `Mate.fix` grounds a root. `Mate.flush` and `Mate.coplanar` establish the initial pose. Declare moving connections explicitly at the root. Contact between movable and stationary geometry is discovered by the interactive rigid solver.

Choose either a guided `physics` slide or an interactive `mechanism` per engine. A mechanism cannot also expose a recorded study to the viewer. Named stress studies can consume a prescribed force or the peak load from a registered slide. See the [builder API](DSL.md) for units and supported shapes.

## What each model solves

| Model and inputs from the author | Provider and resolution | Outputs and limits |
| --- | --- | --- |
| [Loaded arm](../examples/01-loaded-arm.ts) — arm dimensions, material, tip load and resolution | Native CPU [linear static FEA](../engine/materials/fea_tet4.cpp). Default 48 × 8 × 6 cells, 13,824 linear tetrahedra and 3,087 nodes. | Deflection and von Mises stress in the clamped arm. Sections and displacement scale affect display. The fixture is rigid and yield is a reference threshold. |
| [Enclosure](../examples/02-enclosure.ts) — cover dimensions, guide, drive and release condition | [TypeScript scenario](../sdk/Simulation.ts) and native [XPBD](../engine/physics/physics_xpbd.cpp). One grounded slide, 1 ms steps with four substeps. | Travel, speed, spring and stop reactions. A separate static stop study can use peak reaction. |
| [Flexure](../examples/03-flexure.ts) — section, length and link count | Jolt with 5–8 rigid links and compliant hinges. Steps at most 0.125 ms. | Bend angles and section stress estimates. Resolution follows link count. |
| [Lever](../examples/04-lever.ts) — pivot, carriage, clearances and spring geometry | Native [Jolt mechanism](../engine/physics/mechanism.cpp). Mechanical steps at most 0.25 ms, reduced for stiffness. Beam or quick coil model. | Contact, displacement, spring force and elastic wire stress. The coil acts between two seats. |
| [Pneumatic](../examples/05-pneumatic.ts) — bore, charge, coil and optional heat pulse | Native slide with one uniform sealed gas volume. Chamber and spring stiffness limit the step. | Pressure, temperature, volume, heat and piston travel. Heat input is prescribed. |
| [Burst disk](../examples/06-burst-disk.ts) — thickness, mesh, prescribed pulse | Forge TypeScript [uniform gas](../sdk/BurstStudy.ts) and [sheet solver](../sdk/Diaphragm.ts) on CPU. 216, 384 or 864 triangles with coupling intervals up to 2.5 µs. | Deflection, stress, crack opening, gas temperature and a sound estimate from outflow. Illustrative material, mesh-dependent damage and no external jet solve. |
| [Quick exhaust](../examples/07-qev.ts) — supply, passage dimensions, gate or receiver and outlet grid | Two [uniform chamber states](../engine/include/cad/qev.hpp) plus [3D air](../engine/include/cad/air_solver.hpp) outside the port. Default 15 × 15 × 19 at 3 mm or 23 × 23 × 28 at 2 mm. | Pressure, flow, back pressure, contacts and body motion. Internal passages share cylinder pressure. [Backend selection](motion.md#where-forge-runs-the-physics) controls CPU and Metal work. |
| [Four-stroke engine](../examples/08-engine.ts) — linkage, masses, cams, ignition, throttle and brake | Forge TypeScript [cycle integrator](../sdk/EngineCycle.ts), one degree per moving crank step, uniform cylinder gas. Default [CPU exhaust](../engine/include/cad/exhaust.hpp) uses 9 × 9 × 8 cells at 2.5 mm. | RPM, work, pressure, kinematic poses and sound. Only the 3D air option supplies an exhaust pressure probe. Other sound modes use estimates. |
| [Cross-plane V8](../examples/09-v8.ts) — two banks, shared crank, bore, cams, ignition, throttle and brake | The [WebGPU option](webgpu.md) runs the uniform grid through Dawn. Coupled 3D Auto prefers the [Metal V8 kernel](../engine/metal/v8_kernels.inc). It advances the shaft, eight uniform charges and both 3D manifolds together for a batch of crank steps. The optional [adaptive mesh](v8.md#adaptive-mesh) splits connected blocks as waves arrive and merges them as gradients fall. [Parallel sweeps](v8.md#how-the-groups-stay-synchronized) share a fine-step stability limit. Optional [local time stepping](v8.md#local-time-stepping) lets complete merged cubes advance once per pair of fine steps. Auto times real batches on larger grids to choose the group count. [V8Cycle](../sdk/V8Cycle.ts) schedules batches and provides the CPU reference. [Coarse 3D](v8.md#choose-the-3d-exhaust-solver) groups connected cells on CPU and retains valve feedback. The 1D preview fixes valve backpressure. | Cylinder and port pressure, shaft speed and torque, two outlet signals at 48 kHz. Live checkpoints retain the backend and restore charges, air cells, mesh decisions, refinement timing and audio history. [Profiling](v8.md#profile-live-playback) separates GPU time and CPU waits. [Model limits](v8.md#model-limits) include prescribed heating and one-way propagation to the camera. |
| [Detonation wave](../examples/10-detonation-wave.ts) — backend, resolution, front, reaction and optional beam geometry | The [Metal solver](../engine/metal/wave_metal.mm) or [CPU reference](../engine/include/cad/wave_volume.hpp) advances six conserved quantities per cell together with the [cantilever mode](../engine/include/cad/wave_beam.hpp). The moving wall changes gas volume, momentum and energy. | [Composition](DSL.md#composing-systems) binds the geometry at startup. Each checkpoint stores gas, tip displacement, velocity, force and damping loss. The display uses the same mode for deformation, stress and export. |

## State transitions

The goal is to let you try a different input at a known instant and calculate the consequences. The viewer tracks the selected frame separately from the solver's latest state. Looking back leaves the solver untouched. Branching requires the solver to supply a restorable checkpoint.

| Decision | Explicit owner | What Forge can infer |
| --- | --- | --- |
| Geometry and assembly | User code declares materials, dimensions, roots and mates. | The CAD kernel derives mass, bounds and the initial transforms. |
| Physics | User code registers a solver, constraints, forces, gas volumes and boundary conditions. | The selected solver resolves contact and motion within that model. A visible cavity alone does not create a flow domain. |
| Horizontal axis | `studyKind` defaults to `StudyKind.Dynamic`. Set `dimensionless: true` on a benchmark study. Use `StudyKind.Equilibrium` for force-controlled static studies. | The player displays elapsed time, dimensionless time or applied load. A benchmark uses 1,000 transport milliseconds per time unit. |
| Playback source | `runMode`, `live()`, `recording()` and optional `bakeControls`. | A guided slide receives a mode switch if the author omitted it. Native mechanisms replay captures. |
| Live mutation | The author lists `liveControls` and the subset `liveGeometryControls`. The iterator must read these inputs and account for state changes. | The worker keeps the iterator for declared live edits and refreshes the mesh when requested. It cannot derive a gas remap from a CAD edit. |
| Branching | A dynamic solver provides [`LiveStudy.checkpoint()`](DSL.md#solver-checkpoints). Guided slides supply this automatically. | **Run here** appears for earlier live frames with a checkpoint ID. A pose alone supports visual review. |
| Overlay availability | The model supplies pressure, velocity, sound, stress or replacement geometry. | The viewer exposes controls for fields in the initial result. These remain implicit capabilities. |

### Playback state machine

```mermaid
stateDiagram-v2
    [*] --> Paused
    Paused --> Playing: Play
    Playing --> Paused: Pause or seek in a bake
    Playing --> Finished: Live iterator ends
    Paused --> Inspecting: Seek behind the live edge
    Playing --> Inspecting: Seek behind the live edge
    Finished --> Inspecting: Seek back
    Inspecting --> Replaying: Play stored poses
    Replaying --> Inspecting: Pause
    Replaying --> Playing: Reach a running live edge
    Replaying --> Finished: Reach a completed live edge
    Inspecting --> Restoring: Edit a live input or select Run here
    Replaying --> Restoring: Edit during replay
    Restoring --> Paused: Accept an edit made while paused
    Restoring --> Playing: Accept Run here or an edit during replay
    Restoring --> Inspecting: Reject the restore
    Inspecting --> Paused: Jump to the latest unfinished state
    Inspecting --> Finished: Jump to the completed state
    Finished --> Restarting: Play again or reset
    Playing --> Restarting: Reset
    Paused --> Restarting: Reset
    Inspecting --> Restarting: Reset
    Replaying --> Restarting: Reset
    Restarting --> Playing: Play again
    Restarting --> Paused: Reset complete
```

Click **Reset** immediately left of **Play** or press **R** to stop sound and pause at the start. Live resets the solver and clears its history while retaining parameter settings. Baked rewinds the current recording. Reset during a live capture starts a fresh take and leaves capture armed. A load sweep returns to the minimum load. Press **Space** to run.

Drag the [time ruler](../desktop/PlaybackRuler.mm) to pause at the last delivered sample at or before the pointer. Arrow keys move between samples. Open **ⓘ** to compare **State** (what the solver calculated) and **Inputs** (what you changed) over time.

Each row uses its own vertical scale. The number beside it is the selected frame’s value. Click a change dot or use the arrows beside the change count to jump between input changes. The count includes crank grabs and releases, and counts edits together when they first appear in the same solved frame. The curves connect delivered samples, so short events between display updates can be missed.

After a branch, **Previous run** overlays the discarded trajectory as dashed lines on the same time and value scales. The comparison keeps only scalar readings after the branch point and lasts until the traces no longer overlap, another branch replaces it, or the run is reset. You cannot resume the dashed trace.

Click the speed multiplier to choose a preset or drag horizontally to adjust it down to **0.0001×**. This changes how much simulated time Forge requests per real second. Each solver still sets its integration step.

### Branch from a live checkpoint

In **Live**, scrub back in the engine, burst disk or enclosure. The sidebar shows the live inputs saved at the selected frame.

| Action in history | What happens |
| --- | --- |
| **Play** | Replay recorded poses and, when unmuted, the available audio. At the latest frame, live solving resumes unless the run has ended. The end button jumps there without playing. |
| **Run here** | Restore the selected solver state and its inputs, discard later frames and start calculating immediately. |
| Edit a live input while paused | Restore that state, apply the edit and stay paused. Press **Space** to calculate the new trajectory. Editing while replaying continues automatically. |
| Change setup | Return to the latest frame first. A setup change starts a fresh study. |

Forge removes later frames only after the worker accepts the restore. A rejected edit leaves the existing trajectory intact. There is one active history per session. **Baked** recordings and interactive mechanism captures support playback only. A static study solves each load independently.

**Worker protocol.** The [viewer worker](../sdk/viewer.ts) returns `checkpoint: { id, oldest, inputs }` on opening a supported run and after each advance that produces a new sample. Send `{ resumeFrom: id, values: patch }` to the same session. Use only declared live keys, or omit `values` to keep the saved inputs. Wait for `restored: id` before the next `advanceMs` request. Use the actual ID for each frame. IDs can have gaps after a branch, and `oldest` identifies the first retained checkpoint.

**Retention.** The [worker](../sdk/LiveHistory.ts) keeps up to 601 checkpoints including one for an in-flight update, with a 96 MiB budget for reported solver data. The viewer keeps up to 600 poses and 48 MiB of encoded replacement meshes. Both keep the latest state. The ruler shortens as old frames expire or a mesh change invalidates poses. Resetting, rebuilding or closing the session loses its checkpoints. Saving source writes no trajectory.

**Audio.** For studies with a sound source, timed playback records 48 kHz mono samples even while muted. The waveform icon and **ⓘ** work independently. Each audio block carries its simulated start and end time. Multiple blocks can share a single solver pose at slow rates. If a solver limits the requested advance, the audio rate uses the time actually covered. A new branch cuts off later audio only after the worker accepts the restore. Single-step requests produce no sound.

The coupled V8 has an optional [pitch-preserving Live monitor](v8.md#hear-the-exhaust). It stretches microphone PCM on the producer side of the playback queue. Only the device hears the stretched output. The measured signal goes directly to the spectrogram, recording and rewind history.

For models that declare a housing, the camera mixes [barrel and end-cap vibration](motion.md#how-housing-sound-is-calculated) with any exterior source. [HousingDecoder](../desktop/HousingDecoder.h) reads the mechanical properties from the model and [HousingRadiation](../engine/acoustics/HousingRadiation.hpp) integrates the response to the pressure history. The chamber microphone bypasses the wall.

The engine and disk send chamber pressure samples alongside the exterior source. Native mechanisms can supply a passive `GasSample` trace from completed mechanical substeps or coupled Metal batches. The [gas monitor](../desktop/GasMonitor.mm) reads those values and the published exterior grid. Switching the [listener](motion.md#listen-to-the-gas) requires no solver reset or additional GPU readback. When a capture drops an intermediate pose, [MechanismTape](../desktop/MechanismTape.hpp) carries its gas samples into the next interval. It keeps the latest samples within the memory budget and the monitor interpolates any gaps.

The QEV defaults to physical-time audio. [ValveAudio](../engine/acoustics/ValveAudio.hpp) starts a fresh packet at the applied vent edge and keeps the first 500 ms for an independent [camera replay](exhaust.md#replay-a-release). When following motion, the audio clock uses simulated elapsed time divided by the selected speed. GPU completion latency affects delivery, never pitch.

The audio window is bounded by the retained poses, 60 seconds of audio and 8,192 blocks, whichever limit arrives first. By default sound follows the motion rate. The **ear 1×** option plays physical-time PCM from the current playhead. After the initial start, changing the visual rate keeps the audio clock running. A seek, listener change or audio mode change starts a new clip at the current simulation time. A clip plays once. The spectrum and spectrogram use the selected recording before device gain.

For forkable study audio, the worker feeds both renderers the same solver steps and checkpoints fractional sample timing and filter state. The native gas monitor similarly renders both clocks from completed steps. Neither path asks the solver for future states. Live output at low rates collects packets of roughly 1–50 ms. When the solver produces less than a second of sound per wall second, gaps are expected. Use history or Baked for uninterrupted listening.

Short events can set `audioTransient` to start in 1× mode. [TransientAudio](../engine/acoustics/TransientAudio.hpp) buffers a live take until the signal stays below 6% of its peak for half a millisecond, reaches 10 ms after onset or the run finishes. It plays the take once. Pause to replay the retained recording. The bake can append a separate filter decay. [ListeningRoom](../engine/acoustics/ListeningRoom.hpp) applies the [image-source method](https://pubs.aip.org/asa/jasa/article/65/4/943/765693/Image-method-for-efficiently-simulating-small-room) to the camera mix in a fixed rectangular space. It uses FFT convolution outside the device callback. The extra 300 ms belongs only to the audio timeline. Physical motion, exports and checkpoints keep their original times.

### Camera microphone

The [camera listener](../desktop/Camera.hpp) is one visible viewport height in front of the target in an orthographic view. The source depends on the study.

- **3D air mechanisms** read local fluid pressure inside the published grid at snapshot cadence. Solids are silent. Outside the grid, the QEV camera mixes intermediate grid-edge pressure samples with estimated pilot radiation and housing motion. See [exhaust monitoring](exhaust.md).
- **3D camera mic** uses a separate linear acoustic grid. A recorded pressure probe provides the engine signal in 3D air mode. For the disk, the normalized housing monitor acts as a speaker at the deck centre. Neither path includes a synthesized jet. The solver works with normalized audio and does not feed pressure or forces back into CAD.

[CameraWave](../engine/acoustics/CameraWave.hpp) advances a pulse through homogeneous air with a 19-point finite-difference stencil, mirror symmetry around the source and a damping layer at the outer edges. The microphone interpolates the pressure at its position. For background see [3D acoustic finite differences](https://www.pure.ed.ac.uk/ws/files/11222113/06145615.pdf). The viewer caches the impulse response for each current offset and convolves the audio outside the speaker callback. Live streaming uses the preceding samples from the input tape at each block boundary. A single take holds its camera position through playback.

The tooltip reports the solved cell count, spacing and nominal travel time. Distance reduces high-frequency detail because the grid coarsens to bound computation. Beyond 10 m the 3D mic reports unavailable. There are no obstacles, echoes, nonlinear shocks or calibrated sound levels in this listening mode.

The waveform button also works on silent models. Timed motion can supply a signed velocity signal. An equilibrium model can supply labelled natural frequencies. Load indices have no physical sample interval, so the viewer never interprets them as audio.

### Solver and worker state

- The worker sends `motion.kind` as `dynamic` or `equilibrium` and `motion.live` for a live study. `runMode` selects Live or Baked. For a guided slide without a model control, the viewer supplies that selection locally.
- A dynamic live iterator permits `advanceMs`. The worker tracks completion independently. The viewer owns play, pause and the selected sample. A pending bake and an existing recording can coexist.
- Native mechanisms use a separate world and capture tape. The viewer tracks pause, capture and replay flags. Pausing stops new advances. An already submitted air batch can still finish.
- While a worker request is in flight, `ModelSession` merges parameter edits and retains the latest source draft. New ticks wait behind pending edits.

| Event | Result |
| --- | --- |
| Open a model or reload from disk | Start a fresh session. The first request asks for the initial study. The engine in Baked mode waits for Bake. |
| Play or single-step a dynamic study | The worker advances the iterator toward a bounded simulation-time target. Single-step requests one sample. Completion or stall ends advancement. |
| Change the live arm load | Solve one static equilibrium at the requested load. No physical clock advances. Baked exposes eleven proportional load levels from one linear solve. |
| Select Baked on the engine | Stage settings in the workspace. Bake submits a snapshot for a finite calculation. Returning to Live starts from the chosen inputs. |
| Select Baked on the enclosure or disk | Calculate a finite trace from the initial conditions. Scrubbing reads the resulting samples. |
| Capture an interactive mechanism | Record completed states from the current pose. Finish enters Baked. Returning to Live uses the retained world. |
| Edit a live control at the latest frame | Keep the iterator or native world. A supported edit in history restores an independent iterator at the selected frame. |

### What can change during a run

- The [engine](engine.md) reads throttle and brake load while stepping. Spark, timing and heat apply to a new charge. A bore change updates moving mass and gas state at fixed crank angle and speed. Stroke, cams and exhaust configuration require a new run.
- The [burst disk](burst-disk.md) retains the gas, plastic strain, cracks and support releases. Spark and heat affect only the remaining pulse. Stress colouring changes the displayed field.
- The [enclosure](../examples/02-enclosure.ts) saves the native slide, loads, tick and release decision. Try stepping to 1 ms, then changing `driveN` from 45 to 10 N. Once the drive releases (4 ms at defaults), a change has no effect until you return to an earlier frame.
- Interactive mechanisms support playback scale and the QEV supply boundary when the remaining configuration matches.

[Code preview](../sdk/SourcePreview.ts) validates the in-memory draft before switching the displayed factory. In history, changing a live control default branches at the selected frame. Unchanged defaults preserve the saved inputs. Formatting edits leave the trajectory alone. Rewriting a generator body cannot replace an already running generator. Save and reload explicitly to rebuild.

### Next improvements

1. Add numeric differences and a choice of saved reference runs to the current single-run comparison.
2. Check tool availability against solver capabilities before the first sample arrives. Today the file selects tools and the player checks the available data at runtime.
3. Capture contact, constraint and air state for native mechanisms. Saving branches across sessions would also require a versioned snapshot format and checks against the model and solver.

### Reading the performance panel

**Render** measures the interval between presented frames. **Solver** shows integration time for the last update or static solve and counts new results delivered in the last second. Cached results and playback do not count. A stationary arm can show **0 updates/s** while the camera redraws. For time-based live studies, **Simulated** shows the time advanced and the number of integration steps in that update.

**Target** sets the requested live speed. **Actual** compares simulated time with wall time over the last second of live solving. A study can set `initialBatchMs` to let the desktop adapt the amount requested per update to the measured worker cost. Fixed output uses `outputIntervalMs` instead. `maxAdvanceMs` remains a hard limit. Single-step still asks for one sample. See the [V8 measurements](v8.md#profile-live-playback).
