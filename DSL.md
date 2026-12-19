# TypeScript builder reference

Import the API from [`ts/src/index.ts`](ts/src/index.ts). The [getting started guide](ts/README.md) covers installation and runnable studies.

## Inputs and evaluation

1. Declare a control schema with `b.inputs`. A model function takes `Infer<typeof controls>` and returns an assembly.
2. Pass the same model function to each study and to `createEngine({ controls, model, physics, stress, mechanism })`. Choose at most one of `physics` for a guided slide and `mechanism` for interactive contact. Named stress studies are optional.
3. Use `engine.set(patch)` to change dimensions, counts or selections. The engine validates the complete patch before applying it. Read the current values from `engine.settings`.
4. Call `engine.resolve()` or run a study to evaluate the design. Builders return new objects, so a profile can be reused across parts.

## Geometry and materials

Define a material with `b.material({ density, youngsModulus, poissonsRatio, yieldStrength, friction, restitution, color })`. Density, Young's modulus and yield strength use unit constructors. The colour is a six-digit hex string. Restitution ranges from zero to one. Optional material damping defaults to zero. A slide has its own damping coefficient in N·s/m.

| Operation | Meaning |
| --- | --- |
| `b.inputs({ key: b.mm(value).range(min, max) })` | Declare millimetre controls. The default must lie within the inclusive range. |
| `b.bar(value).range(min, max)` | Continuous pressure control in bar. Pass the numeric setting to `u.bar(setting)` once to give a solver pressure in pascals. |
| `b.count(value).range(min,max)` | Integer control with inclusive bounds. |
| `b.choice(labels, initialIndex?)` | Distinct nonempty labels. The value is a zero-based index, initially zero unless supplied. |
| `b.rect(w,h)`, `b.circle(r)`, `b.poly(points)` | Create a centred rectangle, a centred disk or a closed polygon in XY. |
| `.round(r)`, `.add(b)`, `.cut(b)`, `.intersect(b)` | Round a plain rectangle before placement or combine profiles before extrusion. |
| `.at(x,y)`, `.flipX()`, `.flipY()` | Translate or reflect one profile. |
| `.symX()`, `.symY()`, `.symXY()`, `.grid(nx,ny,sx,sy)` | Duplicate a profile. Grid spans measure the distance between first and last centres. |
| `.extrude(depth).material(mat)` | Extrude along +Z. Every solid needs a material for mass calculation. |
| `.at(x,y,z)`, `.on(z)`, `.flipX()` | Position a solid. `on` sets the base elevation. |
| `.expose({ key: feature })` | Retain a typed reference to a sketch operation as `part.refs.key`. |

## Assembly and studies

| Operation | Meaning |
| --- | --- |
| `b.assembly(parts)` | Object keys identify parts. Each top-level part is one body. Nested assemblies form rigid groups. |
| `.resolve(parts => mates)` | Declare geometric mates with `Mate.fix`, `Mate.flush` and `Mate.coplanar`. Plane mates use child bounds and the nearest normal orientation. |
| `.joints(p => ({ … }))` | Define named `b.joint.fixed` and `b.joint.slide` connections at the root. Slides accept signed coordinate axes, limits, damping and a spring. |
| `b.physics(model, options)` | Run one slide on a grounded guide. Supply gravity as a world vector in m/s². |
| `b.stress(model, options)` | Apply axial tension or cantilever bending to an uncut rectangular extrusion. Select a force, a settings callback or a registered physics study's `.peakLoads`. |
| `b.optimize({ controls, vary, minimize, require })` | Search bounded control ranges with Nelder–Mead. `require` returns Boolean checks. The result is the best feasible point evaluated. |

## Interactive contact

Set `mechanism: (parts, settings) => ({ joints, gravity, coils, timeScale })` in `createEngine`. All four fields are optional. Use `mechanism: () => ({})` for free bodies. Leave the assembly's separate `.joints()` map empty in this mode.

Each root part is one rigid body. Nested parts move together. `Mate.fix` grounds a root. Other geometric mates establish the initial pose. A free root can translate and rotate in all three dimensions. The live solver uses the solids and their materials to compute mass, centre of mass and inertia.

Forge finds contacts automatically between solids on different bodies whenever at least one body is movable. It splits extrusions into convex pieces to preserve openings and concavities. Curves are faceted. Leave running clearance where surfaces should move freely. Contact uses the geometric mean of the materials' friction coefficients and the higher restitution.

### Connections and loads

`joints` is a map from a name to a joint between two distinct root parts. Specify axes in the initial world frame. An axis follows the first body as it moves. Both hinge and slide limits must include zero, the design pose.

| Field or builder | Definition |
| --- | --- |
| `b.joint.fixed(a, b)` | Keep the initial relative pose. |
| `b.joint.hinge(a, b, { axis, pivot, limits, damping, flexure })` | Rotate around a 3D axis through a world point `[x, y, z]` in mm. Use `u.deg` or `u.rad` within ±π radians. Optional rotary damping uses `u.NmsPerRad`. |
| `b.joint.slide(a, b, { axis, limits, damping, spring, chamber })` | Translate along a 3D axis. Supply limits in mm and optional damping in `u.NsPerM`. |
| `spring: { rate, freeLength }` | Optional slide spring. Use `u.NPerM` and the unloaded slide coordinate in `u.mm`. Signed force in N is `rate * (freeLength - position)` in SI. |
| `gravity` | World acceleration vector, default zero. Use `Axis.NegZ.scale(u.mPerS2(9.81))` for downward gravity along Z. |
| `coils` | Map unique names to mounted compression springs. Names must be distinct from root part names. |
| `timeScale` | Viewer speed as a fraction of wall time in (0, 1]. Default 1. Explicit solver steps and agent actions always use simulation time. |

### Compression springs

Use `b.coil(material, { wireDiameter, meanDiameter, turns, freeLength, method })` followed by `.between(a, start, b, end)`. Both seats are initial world XYZ points in mm, attached to their respective root bodies. All three coil dimensions are in mm. Measure the mean diameter at the wire centreline. Use 1–128 whole turns. Free length must exceed the estimated solid height `(turns + 1) * wireDiameter`. The initial span must be at least that height.

| Method | Elastic response |
| --- | --- |
| `"beam"` (default) | Integrates the 3D helix compliance under aligned, rotation-constrained ends. Includes torsion, bending, axial stretch and transverse shear. |
| `"quick"` | Close-coiled rate from shear modulus and geometry, with a Wahl correction for inner-wire shear stress. |

The solver places half the wire mass at each seat and applies equal and opposite axial forces at the seats. A short initial span gives preload. A gap beyond free length gives zero force. A distance constraint limits compression at solid height. The optional slide spring acts in parallel.

Both methods use a linear axial response. Wire stress is an elastic estimate. The material yield value sets the colour scale. The uniform-pitch mesh does not resolve buckling, yielding, contact between turns or contact with other solids.

### Flexure hinges

Pass `flexure: b.flexure(material, {width, thickness, length})` to a live hinge. All dimensions are in mm. Width runs along the hinge axis. Length is the interval represented by this hinge. The rectangular bending section gives a restoring stiffness of `E I / L` about zero rotation, with `I = width * thickness³ / 12` in SI. A chain of hinges approximates a bending strip. Individual rigid segments keep their original shapes.

### Closed chambers

Pass `chamber: b.chamber({bore, initialLength, pressure, backPressure, gamma, temperature, heatJ, heatDuration})` to a live slide. The circular bore diameter and gas length at zero travel are in mm. Use absolute pressures in `u.Pa` or `u.bar`, initial temperature in kelvin and heat capacity ratio `gamma > 1`. Optional nonnegative `heatJ` is an energy in joules. A positive value requires a positive `heatDuration` in `u.ms` or `u.s`.

The optional `base` is the centre of the closed end in initial world mm, defaulting to the origin. The cylinder extends along the positive slide axis. Give `sliceNormal` a nonzero direction perpendicular to the axis or omit it for an automatic perpendicular. Both follow the first body. These fields place the pressure overlay and its longitudinal slice. They do not alter the slide force or add a printable part.

An optional `housing` on the chamber or study describes a cylindrical pressure shell for camera audio. Use `b.housing(material, {radiusMM, thicknessMM, lengthMM, capMM})` with the internal radius, wall thickness, unsupported length and fixed end thickness in mm. The optional `capMaterial` overrides the barrel material for the end. The optional `dampingRatio` defaults to 0.02 and must lie strictly between zero and one. Use the full pressure-bearing geometry even for a cutaway. This reduced acoustic model needs a pressure history and applies no reaction forces to the solver.

Positive travel expands the chamber. The lower limit must leave a positive gas length. The solver recomputes volume from actual slide position, updates gas energy for volume work and any prescribed heat, and applies the pressure difference times bore area along the slide. Back pressure stays constant. The chamber assumes a perfect seal, uniform ideal gas and constant specific heats. It does not infer a pressure boundary from the mesh or resolve ports, chemical kinetics or spatial flow.

### Pilot-operated exhaust

The optional `quickExhaust` property of a mechanism connects two distinct slide objects already declared in `joints`. Give each slide a chamber with the same positive back pressure and heat capacity ratio. Both use ideal air without prescribed heat. The pilot's upper travel limit is zero at the exhaust seat. Negative travel lifts it. Positive cylinder travel increases the working volume.

| Property | Meaning |
| --- | --- |
| `pilot`, `cylinder` | References to the two slide objects. |
| `supply` | Absolute source pressure, at least the back pressure. |
| `inletBore`, `ventBore`, `exhaustBore` | Port diameters in mm. Lift and the exhaust diameter set the open curtain area. |
| `maxLipGap`, `lipStiffness` | Maximum opening in mm and effective stiffness in N/m. Pilot overpressure opens the one-way lip. |
| `discharge` | Dimensionless flow coefficient greater than zero and at most one. |
| `deadVolume` | Optional additional working volume in mm³ at zero lift. Shuttle displacement changes this volume. |
| `passages` | Optional visual extensions of the cylinder pressure. Each has a `base` in mm, an `axis` perpendicular to the slice normal, `length` and `radius` in mm. Use `innerRadius` for an annulus or `square` to make the radius a half-width. Set `followPilot` to move the near end with the shuttle. Include the volume separately in `deadVolume`. |
| `outlet` | Optional 3D air grid at the main exhaust. The first body of the pilot slide must be fixed. |

### Free air

Set `quickExhaust.outlet` to `{ origin, axis, spacing, width, depth, adaptive? }`. The world point `origin` in mm is the centre of the exit plane. The nonzero vector `axis` points downstream. The grid has `width × width × depth` cubic cells with side length `spacing` in mm. Two layers extend into the bore. The rest extend downstream.

- Choose an odd `width` from 7 to 63 and an integer `depth` from 5 to 96.
- The exhaust diameter must span at least two cells and leave at least one cell of clearance on each side.
- Set the spacing small enough to resolve the gaps that matter. At fixed spacing, increasing the counts moves the open atmospheric boundaries farther away.

Set `adaptive: true` to allow 2 × 2 × 2 blocks to merge in smooth regions on the coupled Metal backend. The finest spacing and visible grid bounds stay fixed. The first four axial layers, cells touching walls and inlet faces stay at full resolution. Uniform is the default. The CPU and air-only Metal paths use the fine grid, including while a body is grabbed.

Any assembly body inside the grid can obstruct flow. Its collision geometry blocks cells and faces. The solver applies pressure impulses to moving bodies and feeds pressure at the open bore back into the exhaust flow. A thin wall can block a face between two fluid cells. Only the main exhaust has this spatial flow model. The pilot vent discharges to atmosphere and each chamber retains a uniform pressure. Omitting `outlet` connects the main exhaust directly to atmosphere.

### Interactive state

Read `engine.mechanism` again after editing a dimension. Rebuilding starts the new assembly at its design pose.

| Method | Result |
| --- | --- |
| `grab(rootName, [x, y, z])` | Apply a bounded, damped pointer force at a current world point in mm on a movable root. |
| `drag([x, y, z])` | Move the target in world mm. The solver determines the body's response. |
| `setSupply(boolean)` | Connect the pilot to supply with `true` or to atmosphere with `false`. Switching preserves the mechanical and gas states. Reset starts on supply. |
| `setSupplyPressure(u.bar(value))` | Change the upstream absolute pressure on a live valve without moving the selector or replacing the gas. The pressure must be at least ambient. Reset keeps this setting. A rebuilt model uses its declared supply. |
| `step(u.ms(dt))` | Advance a positive interval of at most 10 seconds in substeps no longer than 0.25 ms and return the resulting state. |
| `wireStress(name)` | Current samples with fractional position along the helix and inner and outer von Mises estimates in Pa. |
| `description.coils` | Wire geometry in mm, mass in kg, stiffness `rate` in N/m and stress coefficients in Pa/m. |
| `release()` | Remove the pointer force. Continue stepping for free motion. |
| `state()`, `reset()` | Read the state without advancing or restore the design pose and zero velocities. |

- `bodies[name]` maps design-world points to current-world points using quaternion `rotation` in [w, x, y, z] order, then `translation` in metres. `velocity` is centre-of-mass velocity in m/s and `angularVelocity` is in rad/s.
- `joints[name]` reports `position` and `speed` in radians and rad/s for hinges or metres and m/s for slides. `springForce` is signed in N and includes mounted coils projected onto the shared slide. Flexure joints expose `springTorque` in N·m and absolute outer-fibre `stress` and `peakStress` in Pa. Gas slides expose `pressure` in Pa, `temperature` in K, `volume` in m³, signed `gasForce` in N and cumulative `heatAdded` in J.
- `coils[name]` reports `span` and `compression` in metres, elastic `force` in N, current `stress` and running `peakStress` in Pa, and `bound` at solid height. Peaks include intermediate solver steps and clear on reset.
- `quickExhaust` reports `supplying`, `lipGap` in metres, `pilotMass` and `cylinderMass` in kg. `inletFlow`, `ventFlow`, `transferFlow` and `exhaustFlow` are average kg/s over the last step or instantaneous rates immediately after switching. Positive transfer runs from pilot to cylinder. `peakVentFlow` and `peakExhaustFlow` retain the highest outward substep rates since switching.
- `air` is present when the mechanism has an `outlet`. It reports `ambient`, `outletPressure` and the peak outlet pressure since reset (`peakPressure`) in absolute Pa. `peakSpeed` is the fastest cell in the current snapshot in m/s. Net flow into the grid through the valve (`portMass`) and out through the atmosphere (`boundaryMass`) accumulates in kg. Check conservation with `mass = initialMass + portMass − boundaryMass`.
- `contacts` records the first encounter per solid pair during the last step, including brief impacts. Each entry gives assembly paths `a` and `b`, a world `point` in metres, a unit `normal` from A to B and signed penetration `depth` in metres. Small negative depths within 2 µm count as touching. With an air grid, the guided pilot and its fixed housing can combine contacts with similar normals into one representative contact patch.

The desktop and [agent protocol](ts/AGENTS_API.md) use the same native solver. The current world supports up to 128 root bodies. Interactive solids remain rigid.

### Inspecting air cells

`air.backend` identifies the selected solver. `air.device` names the device. Set `FORGE_AIR_BACKEND` before creating or resetting a mechanism with a free-air grid.

| Value | Execution |
| --- | --- |
| `auto` (default) | Selects `coupled` on a supported Mac with compatible joints, then `metal` for other joints, or `cpu` without Metal. |
| `coupled` | Metal advances chamber flow, driven slides, wall impulses, body velocity and free air. The slides must be independent, mounted on fixed frames, with axial coils on the driven slides. Jolt updates positions, contacts and constraints between batches. Pointer grabs use CPU motion and chamber steps until release. |
| `metal` | Metal advances free air. The CPU handles chambers, motion and contact. |
| `cpu` | CPU reference with double-precision chambers and gas transport. |

Explicit GPU requests fail on unsupported hardware. The Metal solvers use single precision for the field, so allow for rounding when checking conservation. A change in solver does not change the chamber model into a spatial grid.

`transportSteps` counts accepted active grid passes. `chamberSteps` and `rigidSteps` count GPU valve and driven slide updates. `contactSteps` counts CPU contact updates. `submissions` counts Metal command buffers, and `gpuSeconds` sums their GPU execution intervals. All counters start at zero on reset. Measure wall time around `step()` to include CPU work and queueing.

When `air.adaptive` is true the coupled solver has adaptive resolution enabled. `leafCells` counts active fluid volumes including `coarseCells` merged blocks. Each block appears as eight identical cells in the returned field. `remeshes` counts layout rebuilds. Compare `cellUpdates` against `uniformUpdates` for work on the same accepted passes.

For stage timings, set `FORGE_AIR_PROFILE=1` before creating a coupled Metal mechanism on a device supporting stage timestamps. `controllerSeconds`, `transportSeconds` and `bodySeconds` accumulate GPU seconds per stage. Profiling uses separate encoders and affects timing. Disable it for throughput measurements.

Call `airCell(air, x, y, z)` with zero-based integer indices. The first two coordinates run across the grid and the third follows the exhaust axis. The result includes the cell centre `position` in world metres, `velocity` in world m/s, absolute `pressure` in Pa, `density` in kg/m³ and a `solid` flag. Solid cells store zeros for the gas values.

For bulk reads, `air.grid.first` gives the world centre of cell (0, 0, 0), `axes` gives the three world directions and `spacing` is in metres. The `Float32Array` at `air.field` stores pressure, three world velocity components and density. Use `AirChannel.stride * (x + width * (y + width * z))` as the base offset and add `AirChannel.pressure`, `velocityX`, `velocityY`, `velocityZ` or `density`.

To omit the array from the returned snapshot, use `state({airField:false})` or `step(u.ms(dt), {airField:false})`. This keeps the solver and diagnostics active.

## Static stress

Use `analysis: Analysis.LinearStatic` and select one rectangular solid with `bar: parts => parts[name]`. The solid's length runs along its local X axis. The solver distributes the total `force` across the positive X face. With the default `BarLoad.Axial`, positive force acts along +X. With `loadCase: BarLoad.Cantilever`, the negative X face is clamped and positive force acts along −Z. Supply a force in newtons with `u.N`. Both `force` and `resolution` accept functions of the current settings.

The tetrahedral mesh has `nx`, `ny`, `nz` cells along the three axes. The node at grid coordinates `x, y, z` has index `x + (nx+1)*(y + (ny+1)*z)`. At that index, `field` gives von Mises stress and `axialStress` gives signed axial stress, both in Pa. `displacements` packs local XYZ metres starting at three times that index. The solver assumes linear elasticity. The yield comparison indicates where that assumption may fail.

## Live and baked studies

**Live** computes the requested state on demand. **Baked** lets the viewer scrub through a finite set of results. Guided slides support both automatically. Interactive mechanisms use **Capture** and **Finish** to record a replay. Returning to Live on a mechanism resumes its retained world.

Include the exported `runMode` in `b.inputs` and return `definePlayback(design, {live, bake, kind, liveControls, liveGeometryControls, bakeControls, pinnedControls, readouts, playbackUI})`. Only `live` and `bake` are required. Both can be async functions. The helper attaches mode-aware `live()` and explicit `recording()` providers to the same reactive design. Existing factories can still implement these methods directly. The [study types](ts/src/StudyPlayback.ts) define the frame format.

Control lists use keys from the design's inputs. The helper includes geometry edits in the live set automatically. A bake control cannot also be live. Supply `kind` to select the axis. The viewer owns playback, layout, key bindings, seeking and audio timing.

Each optional `StudyReadout` declares a numeric `StudySample` field, a nonempty `label`, `digits` from 0 through 6, an optional `unit` and an optional finite `scale` multiplier for display. The worker preserves the original numeric values. A label or unit edit can update the footer without replacing the live iterator. A sample can also carry a short `phaseLabel` string to identify the current state.

| Mode | What the viewer requests |
| --- | --- |
| `runModes.live` (0, default) | Return a `LiveStudy` with `frames: Iterator<StudySample>` from `live()`. Forge consumes the initial frame, then advances on play or step. Optional `maxAdvanceMs` limits the requested simulation interval. |
| `runModes.baked` (1) | Return `undefined` from `live()`. The viewer then calls `recording()` for a `Study` with a finite `samples` array. The older name `runModes.recorded` remains an alias. |

Pass `kind: StudyKind.Equilibrium` to `definePlayback` or set `studyKind: StudyKind.Equilibrium` directly on the model for an on-demand static result or load sweep. The default, `StudyKind.Dynamic`, uses elapsed time and a seekable playhead. The worker sends this distinction as `motion.kind`, separately from `motion.live`. See [runtime and state ownership](docs/runtime.md).

For a recorded input schedule, provide `StudySample.inputs` with numeric values keyed by the corresponding live control names. Record each change at the time it takes effect. The viewer keeps these samples when reducing the display frame count and plots the values as steps under **ⓘ → Inputs**.

The model may also declare these control lists.

| Property | When edits take effect |
| --- | --- |
| `liveControls` | At the live edge the viewer calls `set()` on the running model. Editing a saved frame first restores the iterator there. Read current settings at the appropriate integration step. |
| `liveGeometryControls` | Subset of `liveControls` that needs updated CAD buffers. The running solver must explicitly handle changes to the corresponding physical quantities. |
| `pinnedControls` | Place setup controls above Assembly. A change rebuilds the study unless the key is also live. |
| `bakeControls` | A nonempty list enables explicit baking. These controls appear only in Baked. All edits there stay local until **Bake** or **Bake again**. Switching to Live applies the draft settings to a fresh run. |

Live setup sliders commit on release. A setup change starts a new study from its initial conditions and preserves the play or pause state. During a bake the viewer retains the previous recording and its export poses. Later edits belong to the next bake. Define recording defaults and scripted changes in the model module. The viewer calls `recording()` with the settings submitted for that bake.

### Playback UI

Pass an optional `playbackUI` to `createEngine` or `definePlayback`. The viewer owns the run mode, ruler, Reset, Play/Pause, Previous, Next, position and speed. File declarations select optional tools and group inputs and measurements in the sidebar or on either side of the viewport. `PlaybackUIFor<typeof controls>` checks bindings against the model's input keys.

| Property | Behaviour |
| --- | --- |
| `controls` | Distinct members of `PlaybackControl`. Omit for automatic selection. An empty list hides optional tools. The player shows a requested tool when its provider supports it. |
| `panels` | Ordered sections. Each requires a nonempty `title` and at least one input, readout or widget. |
| `panels[].placement` | `PanelPlacement.Sidebar` (default), `PanelPlacement.Left` or `PanelPlacement.Right`. Left and right panels float inside the viewport. |
| `panels[].widget` | Place a native tool in a left or right section. Use `PlaybackWidget.Gas`, `PlaybackWidget.Motion` or `PlaybackWidget.Stress` for mechanisms and `PlaybackWidget.Slice` for volume studies. Each can appear once. Visibility follows the model's capabilities and selected tools. |
| `panels[].inputs` | Existing model keys excluding `runMode`. Use each key in at most one panel. The input keeps its range, units and edit policy. Bake-only inputs appear in Baked. |
| `panels[].readouts` | Numeric `StudyReadout` entries with `field`, `label`, `digits` (0–6), optional `unit` and optional finite display multiplier `scale`. Values follow the selected sample. A dash indicates missing data. |

The optional tools are `Details`, `Peak`, `Spark`, `Vectors`, `Pressure`, `Thermal`, `Audio`, `Spectrum`, `Capture` and `Stress`. Selecting a tool does not add a physical data source. The viewer validates the declaration and renders native panels. A presentation-only edit during a compatible live preview keeps the current run.

### Solver checkpoints

To allow branching in a dynamic study, implement `checkpoint(): LiveCheckpoint` on the `LiveStudy` returned by `live()`. Without it, history supports pose review only.

| Member | Contract |
| --- | --- |
| `bytes: number` | Estimate the storage retained by this snapshot, including native buffers, as a nonnegative integer. |
| `restore(): LiveStudy` | Create an independent iterator that returns the saved sample at its original `ms` on its first `next()`. Later calls integrate forward. The restored study must support checkpoints too. |

Capture immutable copies of all state needed for the next step, including integrator history, pending events and any native fields. The worker saves the live inputs and both the requested and solved time. It restores those inputs before calling `restore()`, then applies edits after consuming the saved sample. Read the new inputs on subsequent steps. Keep snapshots independent so a second restore yields the same state. See [the viewer protocol and retention limits](docs/runtime.md#branch-from-a-live-checkpoint).

### Study samples

`playbackScale` sets the initial speed. On a fresh run, sample times `ms` begin at zero and increase strictly. Supply at least one finite declared readout value or one of these standard measurements per sample.

- `pressureBar` gives absolute pressure in bar.
- `peakN` gives the running peak reaction in newtons. For guided motion, `slide` holds moving root `names` and a world unit `axis`. Each sample gives displacement `mm`, `velocity` in m/s and forces `springN` and `stopN` in newtons.
- `loadN` gives the applied force for a static equilibrium. In Live, return one frame at the current force. A control named `loadN` enables direct adjustment in the viewer. A baked sweep uses `ms` only to order the loads.

Optional fields control what the viewer draws, exports and plays.

- List rigid root names in `bodies`. Supply matching `poses` relative to the design pose, with translations in metres and rotations as unit quaternions in WXYZ order.
- `gas` is a cylinder along +Z with base Z, height and radius in metres followed by absolute pressure in Pa. `vectors` packs world XYZ positions in metres and XYZ velocities in m/s. Add `temperatureK` to the sample to expose uniform chamber temperature. Optional `pressureScale` and `speedScale` establish the initial display ranges.
- `replacement` updates one top-level solid. Its `FieldMesh` can carry a `Float32Array` of `stressRatios`, one stress-to-yield ratio per triangle vertex. Provide `physical()` for full-scale export when displaying a cut or magnified deflection. Use `materialLabel` on the model to identify material assumptions.
- Live `audio` consumes intervening integration steps through `LiveAudio` during timed playback, including when the viewer is muted. A block's optional `cover(sample)` receives the interval that straddles its right edge. Implement `fork()` to copy the monitor, including filter state and fractional sample phase. This enables a second, independent 1× audio clock over the same solver steps.
- Baked `audioWav` accepts a base64 WAV with a standard 44-byte header and 48 kHz, 16-bit mono PCM. Start the samples at zero simulation time. `audioScale` sets simulated seconds per recorded second and defaults to 1. For a time-scaled recording, supply `audioPhysicalWav` in the same format at 1× to allow independent listening. A recording already at 1× can serve both clocks. The waveform panel analyses the selected recording at its recorded frequencies. Optional `audioLabel` names the source.
- A timed study with gas and a 1× pressure recording can provide `audioProbeM`, the world-space position of the audio probe as three finite numbers in metres. The 3D camera mic uses the normalized pressure recording as a virtual audio source at that position. This listening mode preserves the original solver history.
- Use `audioTransient: true` for a single short event with a 1× audio track. The viewer initially selects 1× listening and buffers live samples into a single clip. A study with a gas microphone also offers a virtual room. A bake can supply `audioTailWav` in the same mono WAV format for the filter decay after the 1× recording. The listening interval may extend past the last pose. Neither the simulation timeline nor the original samples change.
- A timed study without audio can supply signed `velocity` for frequency analysis. An equilibrium study can provide `modalSpectrum` with a descriptive `label` and a nonempty `frequenciesHz` array of positive finite frequencies in ascending order. The viewer displays mode frequencies without assigning amplitudes.
- Optional `displayStride` is a positive integer. It spaces the poses sent to the viewer and allows further thinning above 7,200 frames. The viewer retains the endpoints, sparks and first peak pressure. Pose exports use the displayed indices. The model's full sample array and audio stay unchanged.
- `probeStream()` and `probeSound(samples)` convert pressure histories to live and baked mono audio at 48 kHz. Supply a `Float64Array` of gauge pressures in Pa as `probePa`, sampled evenly from `ms - intervalMs` to `ms` inclusive. Omit it for quiet intervals. `exhaustStream()` and `exhaustSound(samples)` estimate sound from signed mass transfer `exhaustKg` and optional jet energy `exhaustJetJ` instead.

## Units and results

Sketch coordinates, solid placement, slide limits and coil dimensions use **plain millimetres**. Material properties, loads, times, ideal slide spring coordinates and solver outputs use **SI**. Counts and choices are integers. The constructors in [Units.ts](ts/src/Units.ts) convert once. Compare a displacement with `u.mm(0.25)` or divide by `u.mm(1)` for display. TypeScript checks branded quantities at function boundaries. Ordinary JavaScript arithmetic returns numbers.

- `engine.resolve()` returns mass in kg, the typed part graph, body translations in metres, rotations as [w, x, y, z], residual and geometric degrees of freedom before applying dynamics joints.
- `engine.controls` exposes input definitions and bounds. `engine.joints` returns the named connections for the current assembly. `engine.hasPhysics` indicates a guided slide study. Check `engine.mechanism` for interactive contact.
- `engine.mesh()` produces a caller-owned design-pose snapshot per solid and mounted coil. Each `MeshPart` carries its assembly path as an array of keys, colour, mass in kg and two flat Float32 arrays of XYZ points in world metres. `triangles` groups three vertices per face and `edges` groups two per feature segment.
- `const frames = engine.physics.frames()` creates a synchronous iterator for the current settings. Its first `next()` yields time zero. Each subsequent call advances one outer step with all substeps and drive checks. It can continue past the duration declared with `sim.record()`. After a sample, use `const saved = frames.checkpoint()` and then `saved.restore()` to get an independent slide iterator at that sample.
- In `slide.drive({ force, forceControl, until })`, optional `forceControl` names a numeric input in newtons. List that key in `liveControls` to edit it while driving. Missing controls fall back to `force`. Keep `until` a function of the supplied state. Forge saves the release decision but cannot copy arbitrary JavaScript closure state. Changes to assembly geometry require a new iterator.
- `engine.physics.run()` returns the final position and velocity, spring and stop forces, release time, step count and peak reaction. `until` runs at outer step boundaries. The finite duration must span a whole number of outer steps. Constant loads execute in native batches with the original substeps. A rigid stop's force depends on substep size.
- `engine.physics.trace(maxSamples?)` records a fresh run with time in seconds, position in metres, velocity in m/s, spring force, stop force and running peak reaction in N. It retains the initial and final states. The integer sample budget defaults to 2,048 and accepts 2 through 8,192. The recording stride only affects which outer steps are retained. A short impact can occur between samples.
- `engine.stress[name].solve()` returns peak element stress in Pa, maximum displacement in metres, yield margin, solver diagnostics and a copy of the nodal stress field. `resolution` counts cells along X. Stress is a separate static calculation.
- `engine.optimize(spec)` evaluates fresh trial scenes without changing the active controls. Apply the returned candidate with `engine.set(best.settings)`. No feasible candidate in the budget raises an error.

Changing a control invalidates the current scene. Unchanged settings reuse the cached assembly and study results. A peak-load study runs its physics dependency automatically. The Promise API executes the current native work on the calling thread.

## Composing systems

Use [`composeStudy`](ts/src/Systems.ts) to run components in declaration order on one clock. Each component reads the current step's upstream outputs. A component owns each output key exclusively. The graph supplies the timestamp and handles Live, Baked and checkpoint replay together. This example connects the wave to a pressure monitor without creating a viewer.

```ts
import { composeStudy, samplePressure, waveClock, waveSystem, type StudySystem } from "./src/index.ts"

const centre: StudySystem = {
  name: "Centre load",
  start: () => ({
    sample({ pressureField }) {
      if (pressureField?.units !== "dimensionless") throw new Error("Expected wave pressure")
      const pressure = samplePressure(pressureField, [0.5, 0.5, 0.5])
      return { loadN: pressure * 100 } // Illustrative mapping chosen for this model
    },
  }),
}
const study = composeStudy(waveClock, waveSystem({ nx: 128 }), centre)
const run = study.live()
run.frames.next()                         // Initial sample
const saved = run.checkpoint()
const next = run.frames.next()
const branch = saved.restore()            // First sample is the saved state
const trace = study.bake({ metricsOnly: true }) // All 101 samples, no meshes or cell arrays
```

For a component that evolves, implement `advance(dtMs, upstream)` and `checkpoint()` alongside `sample(upstream)`. Report retained bytes and supply a restore function that creates independent state. Pure projections only need `sample`. Each tick publishes a `SystemFrame` inside the graph. The worker strips the pressure accessor before recording the display frame.

The [wave example](ts/examples/10-detonation-wave.ts) uses a shared native solve for an immersed cantilever. Register the resolved CAD part and its material on the same bounds as the wave. No pressure measurement point is needed.

```ts
import { composeStudy, createWaveBeam, waveClock, waveSystem } from "./src/index.ts"

const box = { lowerMM: [-160, -40, 0], upperMM: [160, 40, 80] } as const
const part = design.mesh().find(p => p.path[0] === "arm")!
const beam = createWaveBeam(part, polymer, box)
const study = composeStudy(waveClock, waveSystem({ ...box, nx: 128 }), beam)
```

The wave system binds the geometry at startup. Each native substep advances the gas and the beam together, including pressure work. The second component converts the solved state to the display mesh and readouts. Pass `{rigid: true}` as the fourth argument of `createWaveBeam` to lock the same surface. The current solver supports one axis-aligned solid rectangular cantilever rooted at the bottom of a 4 × 1 × 1 box, bending along X. Each dimension must span at least one cell. Leave four cells of clearance at each X end. See the [model limits](docs/motion.md#what-the-volume-solves).

For a separate, one-way measurement, `cantileverSystem` reads a point in a pressure field, maps it to newtons and scales a static Tet4 solution. A [QEV outlet](ts/tests/systems.test.ts) can supply the same interface using `airPressure(air)`. QEV pressure is in Pa. Wave pressure is dimensionless. Provide the appropriate mapping in `load(pressure, units)`. Sampling is trilinear at cell centres and rejects contributing solid cells.

Composition currently supports one displayed volume and one replacement mesh per frame. Both share the study clock.

## Three-dimensional wave volume

The [wave example](ts/examples/10-detonation-wave.ts) starts with a moving front and an idealized reaction law. Pressure and time are dimensionless. Use the native API below for direct field access.

```ts
import { WaveVolume } from "./src/index.ts"

const nx = 64, reactive = true, corrugated = true
const wave = new WaveVolume(nx, reactive, corrugated, "auto")
const start = wave.snapshot()
wave.step()
const cells = wave.fields()
const ny = nx / 4
function probe(x: number, y: number, z: number) {
  const offset = 2 * (x + nx * (y + ny * z))
  const reacted = cells[offset + 1]
  return { pressure: cells[offset], fresh: 1 - reacted, reacted }
}
wave.restore(start)
```

- Choose a multiple of four from 64 to 320 for `nx`. The grid shape is `[nx, nx/4, nx/4]`. Each `step()` advances one output interval of 0.022 through adaptive substeps. The run ends after 100 intervals.
- The default `"auto"` picks Metal on supported Macs and CPU elsewhere. Pass `"cpu"` to use the double-precision reference. Pass `"metal"` to require GPU execution. Check `backend()` and `lastGpuMs()` for the selected backend and elapsed GPU time of the last interval.
- `snapshot()` returns a compact same-backend state (Float32 on Metal, Float64 on CPU). `checkpoint()` always produces Float64. Restore with matching grid and initial settings. A Float64 export of GPU data retains the precision of the original Float32 values.
- For a custom study, set `volume` to `{shape, lowerMM, upperMM, pressureMax}`. Bounds are the two opposite outer corners in world millimetres. Supply `volumeData` on every sample as an interleaved `Float32Array` of pressure and reacted fraction, with X changing fastest. The pair [0, 0] denotes a solid cell. Gas pressure must be positive. Use a positive pressure maximum for the colour scale.
- Place `PlaybackWidget.Slice` in a side panel for plane selection, depth and probing. The viewer draws selected cells from the saved array. Set `dimensionless: true` on the study to display `ms / 1000` as dimensionless time.

## One-dimensional wave benchmark

Import `waveBenchmark` from the main entry point. Calling `waveBenchmark({cells, reactive})` runs the full finite calculation independently of a model or the desktop run mode. Choose 200, 400 (default) or 800 cells and a Boolean reaction switch (default on). The solver uses fixed dimensionless initial data. It starts with a moving front.

- `xMin` and `xMax` bound a uniform grid. Each frame in `frames` holds `time`, measured front position `front` and cell-centred `Float64Array` fields `pressure` and `reacted` in increasing x order.
- `mass` and `energy` each contain `initial`, `final` and `netInflow`. Subtract the initial value and net inflow from the final value to check the balance.

## Model entry point and plugins

Export a zero-argument factory as the module default. Each invocation must return a fresh engine. The desktop keeps one live engine. The [agent interface](ts/AGENTS_API.md) creates an independent engine per job and uses multiple CPU workers. Treat module-level values as immutable.

Export an optional `plugins` array of `definePlugin({ id, label, scope, extension?, run })` values. Each ID must be unique across built-in and custom tools. The same registry supplies the desktop Tools menu and the agent's `describe` response.

| Scope | Values supplied to `run` |
| --- | --- |
| `"assembly"` | `parts` contains all posed meshes and `settings` contains the current dimensions. |
| `"part"` | The same values plus the selected `part`. |

Return a string for a readout. Supply a file extension without a leading dot and return a string or `Uint8Array` for a file. Async handlers are supported. Model modules and plugins execute with local Node permissions.

## Boundaries

Source-feature IDs survive parameter changes at the same assembly path. They do not identify persistent surfaces after arbitrary 3D booleans. The native bridge accepts up to 128 bodies, 1,024 mates, 1,024 joints, 96 profile levels and 8,192 expanded edges per scene. It rejects unsupported nested connections and cut profiles in bar studies.

Use [C++](cpp) for custom tetrahedral meshes and tagged loads. Surface tessellation supports rendering and export. General 3D booleans, automatic tetrahedral meshing of arbitrary solids, self-collision, spatial gas flow through CAD assemblies and nonlinear rubber mechanics are outside this API.
