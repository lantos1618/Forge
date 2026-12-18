# Forge runtime and state ownership

A model is trusted TypeScript executed by Node. Its default export is a factory that returns a design. Forge supplies geometry, solvers and the viewer. **The model decides which physical quantities are connected.** Extruding a cylinder creates a solid. To give it a gas state, the model must also declare a chamber or provide a study that computes pressure and work.

## Who owns playback

**Model authors describe the experiment. Forge provides the player.** If changing a label, unit, input or result requires editing AppKit, that choice belongs in the model declaration. If changing a key binding, seek rule or audio buffer requires editing every model, that choice belongs in Forge.

| Model TypeScript | Forge |
| --- | --- |
| Choose dynamic time or static load, declare the controls, their units and when edits take effect. | Draw the mode switch, ruler, speed picker, playback buttons and parameter sidebar. Handle keyboard, mouse, accessibility and layout. |
| Provide fresh live and bake functions, initial conditions, valid step size and an end condition. | Request work at the selected rate, store delivered results, handle pause, step, seek, replay and audio scheduling. |
| Return poses, fields, labelled numeric readouts and optional sound or pressure data. | Render the same results in the viewport, footer, charts, speaker and spectrogram. |
| Save a complete solver snapshot and provide a way to restore it if the solver supports branching. | Track saved inputs and checkpoint IDs, bound memory and replace future results only after a successful restore. |

### Start a model

Open **File → Playback template** and press **⌘E** to inspect the [spring cart](../ts/templates/playback.ts). Copy it beside the original under a new name to keep its relative import working. Press **Space**, rewind, change the spring stiffness (`stiffnessNPerM`), then play again. The cart starts the new trajectory with its saved position and velocity. Switch to **Baked**, set the duration (`durationMs`) and click **Bake** to calculate a finite run.

The template uses [`definePlayback`](../ts/src/StudyPlayback.ts) to register the providers and their metadata. Both paths use the same integrator. Replace the cart's model, integration state, readouts and control lists with your own. Omit `checkpoint` for review-only history. No window code or timer is required. See the [API](../DSL.md#solver-checkpoints) for snapshot rules.

### One set of controls, different data

The native [controls](../cpp/viewer/PlaybackControls.h) and [ruler](../cpp/viewer/PlaybackRuler.mm) are shared. [StudyPlayer](../cpp/viewer/StudyPlayer.mm) requests samples from the worker. [MechanismPlayer](../cpp/viewer/MechanismPlayer.mm) steps an interactive native world. Their data sources determine the available actions.

- **Dynamic study** — time in seconds or milliseconds. Play from history to catch up, or edit a supported input to branch.
- **Interactive mechanism** — recent time history is automatic. Play resumes the solver at the live edge. Use **Capture** for a longer replay. A pose cannot restore contacts and air solver state.
- **Static equilibrium** — the ruler is load in newtons. Play sweeps loads at a presentation speed. Each point is an equilibrium solution, with no physical time implied.

## Where the work happens

| Owner | Inputs and responsibilities | State or outputs |
| --- | --- | --- |
| Model author in [ts/examples](../ts/examples) | Declare controls, dimensions, materials, geometry, mates and study inputs. Optional `live()` and `recording()` factories compose solvers, map results to parts and set bake defaults. | Model-specific parameter mapping, initial conditions, sample fields, geometry replacements, pose and audio choices. |
| Forge TypeScript [builders](../ts/src/ModelBuilders.ts) and [engine](../ts/src/Engine.ts) | Validate control patches, evaluate the model, encode its assembly through [IrEncoder](../ts/src/IrEncoder.ts) and call the [native addon](../cpp/src/node.cpp). | Immutable current settings, lazily evaluated scene, cached stress results and motion summary. A changed setting invalidates that cache. Mesh snapshots belong to the caller. |
| Forge native CAD and physics | Resolve mates, tessellate solids, calculate mass properties and execute the selected native solvers. | Assembly transforms, residual and degrees of freedom. Each running mechanism, slide or exhaust domain owns its numerical state. |
| Forge [viewer worker](../ts/viewer.ts) | Import the selected factory, apply parameter patches, advance the current iterator, pack mesh and sample data, dispatch export tools. | One session per open model. Retains the active engine, current live iterator owner, study or slide result and plugin registry. |
| Native [workspace](../cpp/viewer/App.mm) | [ModelSession](../cpp/viewer/ModelSession.mm) serializes requests over JSON lines. [StudyPlayer](../cpp/viewer/StudyPlayer.mm) handles study playback. [MechanismPlayer](../cpp/viewer/MechanismPlayer.mm) drives native rigid mechanisms directly. | Camera, selection, playback, draft inputs, audio and captures. [Viewport](../cpp/viewer/Viewport.mm) presents Metal frames. The solver backend depends on the study. |

The [agent CLI](../ts/AGENTS_API.md) runs independent jobs from model defaults. Its worker pool does not share a running desktop session. Repeat all required control overrides for each job.

### CAD constraints

[Assembly resolution](../cpp/src/assembly.cpp) uses a [damped least-squares solve](../cpp/src/resolver_lm.cpp). Each root part is one rigid body. Nested assemblies move together. `Mate.fix` grounds a root. `Mate.flush` and `Mate.coplanar` establish the initial pose. Declare moving connections explicitly at the root. Contact between movable and stationary geometry is discovered by the interactive rigid solver.

Choose either a guided `physics` slide or an interactive `mechanism` per engine. A mechanism cannot also expose a recorded study to the viewer. Named stress studies can consume a prescribed force or the peak load from a registered slide. See the [builder API](../DSL.md) for units and supported shapes.

## What each model solves

| Model and inputs from the author | Provider and resolution | Outputs and limits |
| --- | --- | --- |
| [Loaded arm](../ts/examples/loaded-arm.ts) — arm dimensions, material, tip load and resolution | Native CPU [linear static FEA](../cpp/src/fea_tet4.cpp). Default 48 × 8 × 6 cells, 13,824 linear tetrahedra and 3,087 nodes. | Deflection and von Mises stress in the clamped arm. Sections and displacement scale affect display. The fixture is rigid and yield is a reference threshold. |
| [Enclosure](../ts/examples/enclosure.ts) — cover dimensions, guide, drive and release condition | [TypeScript scenario](../ts/src/Simulation.ts) and native [XPBD](../cpp/src/physics_xpbd.cpp). One grounded slide, 1 ms steps with four substeps. | Travel, speed, spring and stop reactions. A separate static stop study can use peak reaction. |
| [Lever](../ts/examples/lever.ts) — pivot, carriage, clearances and spring geometry | Native [Jolt mechanism](../cpp/src/mechanism.cpp). Mechanical steps at most 0.25 ms, reduced for stiffness. Beam or quick coil model. | Contact, displacement, spring force and elastic wire stress. The coil acts between two seats. |
| [Flexure](../ts/examples/flexure.ts) — section, length and link count | Jolt with 5–8 rigid links and compliant hinges. Steps at most 0.125 ms. | Bend angles and section stress estimates. Resolution follows link count. |
| [Pneumatic](../ts/examples/pneumatic.ts) — bore, charge, coil and optional heat pulse | Native slide with one uniform sealed gas volume. Chamber and spring stiffness limit the step. | Pressure, temperature, volume, heat and piston travel. Heat input is prescribed. |
| [Quick exhaust](../ts/examples/qev.ts) — supply, passage dimensions, gate or receiver and outlet grid | Two [uniform chamber states](../cpp/include/cad/qev.hpp) plus [3D air](../cpp/include/cad/air_solver.hpp) outside the port. Default 15 × 15 × 19 at 3 mm or 23 × 23 × 28 at 2 mm. | Pressure, flow, back pressure, contacts and body motion. Internal passages share cylinder pressure. [Backend selection](motion.md#where-forge-runs-the-physics) controls CPU and Metal work. |
| [Four-stroke engine](../ts/examples/engine.ts) — linkage, masses, cams, ignition, throttle and brake | Forge TypeScript [cycle integrator](../ts/src/EngineCycle.ts), one degree per moving crank step, uniform cylinder gas. Default [CPU exhaust](../cpp/include/cad/exhaust.hpp) uses 9 × 9 × 8 cells at 2.5 mm. | RPM, work, pressure, kinematic poses and sound. Only the 3D air option supplies an exhaust pressure probe. Other sound modes use estimates. |
| [Burst disk](../ts/examples/burst-disk.ts) — thickness, mesh, prescribed pulse | Forge TypeScript [uniform gas](../ts/src/BurstStudy.ts) and [sheet solver](../ts/src/Diaphragm.ts) on CPU. 216, 384 or 864 triangles with coupling intervals up to 2.5 µs. | Deflection, stress, crack opening, gas temperature and a sound estimate from outflow. Illustrative material, mesh-dependent damage and no external jet solve. |

## State transitions

The goal is to let you try a different input at a known instant and calculate the consequences. The viewer tracks the selected frame separately from the solver's latest state. Looking back leaves the solver untouched. Branching requires the solver to supply a restorable checkpoint.

| Decision | Explicit owner | What Forge can infer |
| --- | --- | --- |
| Geometry and assembly | User code declares materials, dimensions, roots and mates. | The CAD kernel derives mass, bounds and the initial transforms. |
| Physics | User code registers a solver, constraints, forces, gas volumes and boundary conditions. | The selected solver resolves contact and motion within that model. A visible cavity alone does not create a flow domain. |
| Horizontal axis | `studyKind` on the factory result defaults to `StudyKind.Dynamic`. Use `StudyKind.Equilibrium` for force-controlled static studies. | The transport uses time or applied load even when a dynamic sample also carries a load. |
| Playback source | `runMode`, `live()`, `recording()` and optional `bakeControls`. | A guided slide receives a mode switch if the author omitted it. Native mechanisms replay captures. |
| Live mutation | The author lists `liveControls` and the subset `liveGeometryControls`. The iterator must read these inputs and account for state changes. | The worker keeps the iterator for declared live edits and refreshes the mesh when requested. It cannot derive a gas remap from a CAD edit. |
| Branching | A dynamic solver provides [`LiveStudy.checkpoint()`](../DSL.md#solver-checkpoints). Guided slides supply this automatically. | **Run here** appears for earlier live frames with a checkpoint ID. A pose alone supports visual review. |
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
    Finished --> Restarting: Restart
    Restarting --> Playing: New iterator ready
```

Drag the [time ruler](../cpp/viewer/PlaybackRuler.mm) to pause at the last delivered sample at or before the pointer. Arrow keys move between samples. Open **ⓘ** to compare **State** (what the solver calculated) and **Inputs** (what you changed) over time.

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

**Worker protocol.** The [viewer worker](../ts/viewer.ts) returns `checkpoint: { id, oldest, inputs }` on opening a supported run and after each advance that produces a new sample. Send `{ resumeFrom: id, values: patch }` to the same session. Use only declared live keys, or omit `values` to keep the saved inputs. Wait for `restored: id` before the next `advanceMs` request. Use the actual ID for each frame. IDs can have gaps after a branch, and `oldest` identifies the first retained checkpoint.

**Retention.** The [worker](../ts/src/LiveHistory.ts) keeps up to 601 checkpoints including one for an in-flight update, with a 96 MiB budget for reported solver data. The viewer keeps up to 600 poses and 48 MiB of encoded replacement meshes. Both keep the latest state. The ruler shortens as old frames expire or a mesh change invalidates poses. Resetting, rebuilding or closing the session loses its checkpoints. Saving source writes no trajectory.

**Audio.** For studies with a sound source, timed playback records 48 kHz mono samples even while muted. The waveform icon and **ⓘ** work independently. Each audio block carries its simulated start and end time. Multiple blocks can share a single solver pose at slow rates. If a solver limits the requested advance, the audio rate uses the time actually covered. A new branch cuts off later audio only after the worker accepts the restore. Single-step requests produce no sound.

For models that declare a housing, the camera mixes [barrel and end-cap vibration](motion.md#how-housing-sound-is-calculated) with any exterior source. [HousingDecoder](../cpp/viewer/HousingDecoder.h) reads the mechanical properties from the model and [HousingRadiation](../cpp/viewer/HousingRadiation.hpp) integrates the response to the pressure history. The chamber microphone bypasses the wall.

The engine and disk send chamber pressure samples alongside the exterior source. Native mechanisms can supply a passive `GasSample` trace from completed mechanical substeps or coupled Metal batches. The [gas monitor](../cpp/viewer/GasMonitor.mm) reads those values and the published exterior grid. Switching the [listener](motion.md#listen-to-the-gas) requires no solver reset or additional GPU readback. Native captures keep the substeps for retained frames. Across discarded frames the monitor interpolates the gap.

The audio window is bounded by the retained poses, 60 seconds of audio and 8,192 blocks, whichever limit arrives first. Replay uses the selected speed and changes pitch if the speed differs from the original run. The spectrogram displays the recorded signal.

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
- The [enclosure](../ts/examples/enclosure.ts) saves the native slide, loads, tick and release decision. Try stepping to 1 ms, then changing `driveN` from 45 to 10 N. Once the drive releases (4 ms at defaults), a change has no effect until you return to an earlier frame.
- Interactive mechanisms support playback scale and the QEV supply boundary when the remaining configuration matches.

[Code preview](../ts/src/SourcePreview.ts) validates the in-memory draft before switching the displayed factory. In history, changing a live control default branches at the selected frame. Unchanged defaults preserve the saved inputs. Formatting edits leave the trajectory alone. Rewriting a generator body cannot replace an already running generator. Save and reload explicitly to rebuild.

### Next improvements

1. Add numeric differences and a choice of saved reference runs to the current single-run comparison.
2. Let each solver declare its overlays and capture capabilities explicitly so the viewer can build controls before the first sample arrives.
3. Capture contact, constraint and air state for native mechanisms. Saving branches across sessions would also require a versioned snapshot format and checks against the model and solver.

### Reading the performance panel

Render time measures the interval between presented frames. Simulation time measures the latest worker advance or static solve. Simulation FPS counts new delivered results over the last second. A result can contain many integration steps. Cached results and playback do not count. A stationary arm can show **0 simulation FPS** while the camera redraws and the last solve duration stays visible. Use elapsed simulated time divided by wall time to assess real-time speed on a dynamic study.
