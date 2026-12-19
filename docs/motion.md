# Mechanism simulation in Forge

## Run live or replay a capture

The lever, flexure, air piston and quick exhaust valve open in **Live**. Switch between **Live** and **Baked** at the top of the viewport. The bottom bar shows elapsed simulation time. **Space** pauses or resumes. At rest the solver can sleep until a new interaction. Drag the ruler to review recent results, use **←** and **→** to step or play to catch up and resume the solver. The rolling history retains up to 600 frames within a target of 48 MiB, keeping at least the last two when available. For a longer recording, start an explicit capture.

Click the circular **Reset** arrow immediately left of **Play** or press **R**. In **Live**, this clears the current run and pauses at time zero with your settings intact. In **Baked**, this pauses at the first recorded frame and keeps the capture. Press **Space** to play.

1. Choose **Capture** to start from the current pose. To include the entire stroke of a moving piston, press **R** while capturing, then **Space**. This starts a fresh capture at time zero.
2. Drag a body or operate the valve in **Live**. Choose **Finish** to pause the solver and open the first captured frame in **Baked**.
3. Drag the time ruler, step with **←** and **→**, or use **Space** to play or pause. For models with a **Playback** setting, that speed also applies to replay. Export uses the displayed pose.
4. Choose **Live** to return to the latest solved state. Scrubbing leaves the live state intact. The air solver can complete one pending batch when paused.

**Baked** becomes available after capture starts. It replays completed solver states, including the bodies, contact and stress readouts, and any chamber pressures or free-air grid. The capture stays in memory until you begin another capture or rebuild the model. Forge keeps the first and latest frames and thins intermediate frames when the history reaches 4,096 frames or about 96 MiB. Stepping through a long capture can therefore skip short events.

## Inspect a motion spectrum

Open the waveform button while moving the lever or flexure. **Spectrum** shows the frequencies of signed motion. **Spectrogram** shows how they change with time. The label identifies the slide or body velocity component being analysed. The viewer resamples the retained poses in simulation time and limits the frequency range using the largest gap between samples. Capture enough movement to see a peak. These traces measure motion and have no associated speaker output.

## Listen to the gas

Compare the [sealed air piston at 1×](media/ram-camera.wav) with the [burst disk at 0.001×](media/burst-camera.wav). Both previews use the camera gain for a 200 mm listening distance. The piston uses extra amplification to make the housing audible, so the clips do not compare physical loudness.

Open **File → Air piston**. **Camera** is the default listener. The cutaway is for viewing only. A sealed ram radiates through its vibrating wall and end cap. Press **R**, then **Space** to repeat the stroke. Switch to **Chamber mic** to hear changes in the gas directly. The marker follows the middle of the moving gas volume.

Turn on the **ear 1×** button next to the waveform to keep the selected sound at physical speed while you slow down the picture. In Live, the solver collects short bursts of audio. In history and Baked, sound starts at the selected time and plays once. The picture can continue in silence. Turn the ear button off to follow motion again.

**Replay 1×** plays the recent camera or chamber signal once at its original speed, even if the speaker was muted during the stroke. At 0.02× a short pressure pulse can become too low to hear. The preview keeps up to four simulated seconds or 131,072 chamber observations across all joints. It leaves the simulation clock alone. The waveform button shows the spectrogram and spectrum. In **Baked**, switch listeners to analyse the same captured motion.

**Point mic (mm)** fixes a probe at world X, Y and Z. Enter **0, 0, 10** for a point inside the default piston. Inside a bore the probe reads its uniform chamber pressure. In the [quick exhaust](exhaust.md) grid it reads the containing fluid cell. Solid cells and positions outside these regions show **No gas**. The probe has no mass or volume and cannot obstruct a flow.

The viewer removes constant pressure and compresses large changes for listening. The bar readout is absolute pressure. The audio scale is uncalibrated. The orthographic camera uses a virtual ear one viewport height in front of the view target, with distance attenuation. The sealed camera signal is amplified to make small vibrations easier to hear.

### How housing sound is calculated

[HousingRadiation](../engine/acoustics/HousingRadiation.hpp) drives two damped elastic modes with the chamber pressure history. One expands the cylinder radially and one bends the fixed end plate. Geometry, density, Young’s modulus and Poisson ratio determine the modal mass and stiffness. The cap uses a clamped circular plate shape. [MIT plate and shell notes](https://ocw.mit.edu/courses/2-081j-plates-and-shells-spring-2007/1bd32d641a2b41ca518591d981405393_lecturenote.pdf#page=52)

The change in swept volume flow gives an estimate of radiated free-field pressure at the listener using a compact monopole approximation. [Gough, Musical Acoustics](https://www.math.ucdavis.edu/~saito/data/auditory/gough_musical-acoustics.pdf#page=7) Constant precharge is silent. The supplied models assume a damping ratio of 0.02. This one-way approximation omits joint and mounting vibration, feedback on the chamber, propagation delay, reflections and the exterior 3D wave field. Camera audio cannot predict calibrated sound levels.

## Grab the lever

On macOS, [launch Forge](../README.md#inspect-the-model-on-macos) and choose **File → Lever**. Press **2** for a top view. Drag the orange grip clockwise toward the right. The pin takes up the initial 3 mm gap, pushes the carriage along its guide and compresses the spring. Release the mouse or press **Esc** to remove the hand force. Press **R** to reset the mechanism.

### Try three changes

1. **Raise the lever.** Set **Lever Lift** to **4 mm** and drag. The pin still overlaps the carriage by 1 mm in Z. At **6 mm** it passes 1 mm above the carriage. Press **1** to see the gap. Restore **Lever Lift** to **0 mm**.
2. **Move the carriage away.** With the other dimensions at their defaults, set **Clearance** to **36 mm** and drag again. The 52 mm pin reach and 42° clockwise limit give the pin about 34.8 mm of horizontal travel. The carriage stays still. Restore **Clearance** to **3 mm**.
3. **Stiffen the spring.** Select **Wire stress**. Drag the grip and watch the wire colour and peak stress change. Increase **Wire Diameter** from **0.7 mm** to **0.8 mm**. Compare the force at the same carriage travel. Try changing **Mean Diameter** or **Turns** separately.

To change material properties, open **File → Code** (⌘E) and use **Save As…** (⇧⌘S) to make a copy of [04-lever.ts](../examples/04-lever.ts) in its folder. Find `springSteel` (⌘F), edit the properties and press **⌘S** to save. Use **⌘R** to rebuild if the change affects the active physics configuration. If another editor changes the file, use **Revert…** to load its version or **Save As…** to keep your edits separately. Only run trusted TypeScript models.

### What the solver does

The [mechanism builder](../sdk/Mechanism.ts) gives the [native solver](../engine/physics/mechanism.cpp) the resolved solids, material properties and joints. Each root is a rigid body with mass, centre of mass and inertia computed from the CAD model. You can drag any movable root. Forge pulls at the picked point with a bounded, damped force. The target moves in a plane parallel to the screen through that point. Orbit before grabbing to change the direction of the pull.

The lever rotates around Z and the carriage travels along X because of the joints in [04-lever.ts](../examples/04-lever.ts). Remove a joint to free that body. A free body can move and turn in three dimensions. The solver discovers collisions between solids on different bodies, including the pin and the carriage. Lift the pin clear in Z and the parts can pass each other even when their top views overlap.

Jolt tests convex pieces made from the extrusions, including the material around holes and slots. Curves are faceted, so check small clearances carefully. The solver applies contact, friction, restitution, joint limits, damping and spring forces together. See the [API reference](DSL.md#interactive-contact) for units and contact records.

## Guided slide

**File → Enclosure** opens the sliding cover at its starting pose. In **Live**, press **→** to solve the next interval or **Space** to run and pause. The drive releases when the cover reaches 18 mm of travel or registers a stop reaction. With the defaults this takes 4 ms. Try **0.01×** to watch the cover hit the stop. Live can keep advancing beyond the 1.5 s study window.

Choose **Baked** at the top of the viewport to calculate the 1.5 s run from the initial pose. Drag the slider or use **←** and **→** to inspect individual samples. The chart button jumps to the first sample reporting the peak stop reaction. Changing modes starts a new calculation.

The [TypeScript model](../examples/02-enclosure.ts) defines the guide, drive and release condition once. `engine.physics.frames()` advances on demand. `engine.physics.trace()` returns a finite run, and `engine.physics.run()` returns its summary. The separate static stress study uses the peak reaction from a finite run.

## Choose a spring model

The lever uses a round wire compression spring with 10 turns, a 10 mm mean diameter measured at the wire centreline and 58 mm free length. **Spring Model** selects the calculation. Both options use the material and helix dimensions to derive stiffness. The following values use the [example material](../examples/04-lever.ts) and **10 mm** of compression.

| Model | Wire diameter | Rate | Force | Highest sampled von Mises stress |
| --- | ---: | ---: | ---: | ---: |
| Beam | 0.7 mm | 229.4 N/m | 2.29 N | 353 MPa |
| Quick | 0.7 mm | 230.9 N/m | 2.31 N | 326 MPa |
| Beam | 0.8 mm | 391.1 N/m | 3.91 N | 408 MPa |

**Beam** integrates the spatial helix with the ends aligned and their rotations held. It accounts for bending, torsion, axial stretch and transverse shear. **Quick** uses the close-coiled spring formula and a Wahl correction for inner wire stress. In Quick mode, doubling the wire diameter multiplies the rate by 16 if the other dimensions stay fixed and the turns have clearance.

The solver assigns half the wire mass to each seat and applies equal and opposite forces along the line between them. A shorter installed length preloads the coil. At or above its free length the coil exerts no force. A distance constraint limits compression at the estimated solid height `(turns + 1) × wireDiameter`. **Bind** marks that limit. Force and stress readouts describe elastic compression and exclude the extra stop reaction.

**Wire stress** colours the current wire from blue at zero to red at the material yield strength. Forge interpolates between samples on the inner and outer fibres. The readout keeps the largest estimate reached during the run. Press **R** to clear it. The yield flag is a comparison with the material setting. Both models remain linear elastic and omit plastic deformation, fatigue and buckling. Only the seats participate in the spring dynamics. Individual wire turns can pass through nearby objects.

In TypeScript, read `engine.mechanism!.state().coils.returnSpring` for compression in metres, force in newtons and stress in pascals. Use `engine.mechanism!.wireStress("returnSpring")` for current samples along the wire. Select the spring in the assembly tree to export its STL. The assembly 3MF includes it as a separate part. Both exports use the current seat positions, uniform pitch and a constant wire diameter.

### Prescribe a rate directly

If you only know a slide's spring rate, use the `spring` option on `b.joint.slide`. For example, in [02-enclosure.ts](../examples/02-enclosure.ts) changing `rate: u.NPerM(80)` to `rate: u.NPerM(160)` doubles the force at a given displacement from the unloaded coordinate. Here `freeLength: u.mm(30)` sets that coordinate. This ideal spring acts in both directions and has no wire or stress field. Adding one to a slide that already compresses a coil adds a second force.

## Bend the cantilever

Choose **File → Flexure**, press **2** and drag the orange pad up or down. Release it to watch the blade return. Select **Bend stress** to compare the estimated outer fibre stress along the blade. For a small transverse pull, the highest stress should be near the fixed clamp. The colour applies to each rigid segment, including the pad on the last segment.

In [03-flexure.ts](../examples/03-flexure.ts), the blade extends along X. **Thickness** measures the bending section along Y and **Width** runs along Z. Try increasing thickness and repeating the pull. Doubling thickness multiplies the section’s bending stiffness by eight. Increase **Links** from 5 to 8 to compare the same blade with a finer approximation.

The blade consists of short rigid sections joined by elastic hinges. Each hinge represents the length between neighbouring section centres, with a half interval at the clamp. This estimates bending in one plane. It cannot resolve a continuous stress field around the clamp, the grip or individual cuts. The [tests](../tests/sdk/flexure.test.ts) compare small deflections with cantilever theory and check the return after release.

## Drive a piston with air

Choose **File → Air piston**. Press **3** for a front view and **R**, then **Space** to repeat the stroke. **Playback** defaults to 0.02× to make the first few milliseconds visible. Choose 1× for wall-clock playback. Changing only playback speed preserves the current state and capture. Changing model dimensions or the initial charge rebuilds the initial state.

**Pressure** shows the gas between the end cap and the piston. The chamber solver supplies one absolute pressure per chamber. Both views use the same colour scale in bar absolute. The marker follows the first chamber. The scale expands if a new peak exceeds its range.

- **3D** shows a translucent cylinder sized from the solved volume and bore. Press **1** to orbit from an isometric view. Greater viewing depth makes the gas more opaque.
- **Slice** shows the pressure colour without translucency. Move the slider to offset the longitudinal section across the bore. Click the offset in mm to centre it.
- **Off** hides the overlay. Switching views and moving the slice leave the simulation running. These views show the uniform chamber state and cannot reveal local jets or pressure waves.

The [cutaway cylinder](../examples/05-pneumatic.ts) has a 24 mm bore, 28 mm initial gas length and 30 mm travel. The open side is for inspection. The solver assumes a full sealed bore, with a constant 1 bar absolute acting on the other side. Compare these two starting conditions.

| Charge, absolute | Initial net gas force | Settled travel | Settled gas force |
| --- | ---: | ---: | ---: |
| 1 bar | 0 N | 0 mm | 0 N |
| 2.5 bar | 67.86 N | 16.44 mm | 14.00 N |

The moving face increases volume by bore area times travel. During an adiabatic stroke the solver conserves `P V^γ`. It applies the net gas force to the two bodies, steps the slide, coil and contacts together, then updates the gas from the resulting travel. The piston can overshoot its equilibrium before damping brings it to rest. Wire stress can therefore peak before the final reading.

For a heated power stroke in the same **Air piston** model, set **Charge bar abs** to **1** and compare **Heat** at **0 J** and **4 J** with **Pulse** at **20 ms**. The [model](../examples/05-pneumatic.ts) adds heat along a smooth cumulative curve and accounts for work as the piston moves. It omits valves, leakage, chemical reactions and spatial flow. The prescribed heat input cannot predict ignition or combustion rate.

## Vent the valve

To open the built viewer directly from the repository root on macOS, run

```sh
./Forge.app/Contents/MacOS/Forge "$PWD/examples/07-qev.ts"
```

Choose **File → Quick exhaust valve** and press **3** for the front cutaway. The [editable model](../examples/07-qev.ts) starts on supply at 3 bar absolute, with both chambers initially at 1 bar. Watch the ram rise. Press **V** once it stops. The pilot vents, the pressure difference pulls the shuttle away from its seat, and the working chamber discharges through the upright nozzle. Press **S** to refill without resetting the bodies. **R** resets the experiment. Press **Space** to run again.

The left **Gas & pilot** widget contains the microphone, pilot selector, flow rates, chamber readings and field controls. **Actuator**, **Spring** and **Regulator** sit on the right. Click a heading to fold or reopen a widget. The player stays at the bottom. To rearrange the widgets, change `placement` in [07-qev.ts](../examples/07-qev.ts).

The QEV starts with **ear 1×** enabled. With the **Camera** outside the air grid, press **V** then choose **Replay 1×** for the dry release or **Hall 1×** for the same release with simulated room reflections. See [Replay a release](exhaust.md#replay-a-release) for recording limits and how to interpret the signal.

Set **Supply Bar Abs** under **Regulator** with the slider or type a value from 1 to 300 bar absolute. This changes the upstream pressure during playback. It leaves the pilot selector, chamber contents, moving parts and elapsed time intact. If the pilot is vented, press **S** to reconnect it to supply. The model assumes ideal air and rigid parts throughout this range. The upper limit is a simulation input and gives no information about safe working pressures.

### Block the outlet

1. Set **Gate X** to **0 mm** to start with the orange plate covering the nozzle. Wait for the ram to rise. Press **V** and watch **Outlet**. The short bore fills, the outlet pressure rises and the cylinder retains its charge.
2. Drag the orange plate to the left while the pilot is still vented. Air flows past the exposed edge and lifts the loose sheet. Press **2** for the top view if the plate is hard to pick. You can move the sheet aside at setup with **Sheet X**.
3. Compare **Gate X** at **−16 mm** (clear) and **−6 mm** (partly covered). Changing the starting geometry or grid rebuilds the experiment. Grabbing a part, adjusting supply pressure and switching the pilot all work during a run.

**Pressure → 3D** shows the pressure field in the air around the outlet. **Slice** shows one movable cross-section. The chamber colours indicate absolute pressure. The external field uses a separate **Air Δp** scale with red above ambient pressure and blue below. Arrows show the velocity projected into the view or slice. Hover over **Outlet** for the grid dimensions, peak speed and mass balance.

**Playback** starts at a 1× target. You can change it while running without resetting the experiment. The viewer adjusts the work per batch from recent timings. **Live** shows simulated seconds completed per wall second. A rate of 0.04× means 40 ms of motion per second of waiting. Hover over **Metal · QEV**, **Air · Metal** or **Air · CPU** for the device, step counts, elapsed wall time and last batch cost. The viewer uses Metal for drawing in either case.

The [300 bar benchmark](../benchmarks/README.md#3d-air-at-300-bar) includes pressure feedback, contact and sheet motion. It measures the fill and vent separately because the external air may remain still throughout the fill.

### Use another solid

Open [the TypeScript model](../examples/07-qev.ts) and add a solid to the assembly returned by `experiment()`. Give it a material and place it within the grid. Use `Mate.fix` for a stationary obstacle, a joint to guide it, or leave it free. Give a loose part support if you want it to stay in place before the pulse. The air solver reads the same collision geometry as the rigid body solver. There is no list of objects that can receive air loads.

The [integration tests](../tests/sdk/air.test.ts) check air moving around all four edges of a suspended plate, through a circular cutout and back into the valve. They also check that a thin sheet and a thick solid can both seal the bore. In a separate run of the default assembly at 3 bar absolute, after 24 ms on supply and 2 ms on vent, the model gave these values.

| Initial gate X | Outlet pressure, absolute | Cylinder pressure, absolute | Net air out of the grid |
| ---: | ---: | ---: | ---: |
| −16 mm | 1.25 bar | 1.35 bar | 13.98 mg |
| −6 mm | 1.89 bar | 1.93 bar | 7.78 mg |
| 0 mm | 2.76 bar | 2.76 bar | 0.00 mg |

### What is resolved

The [valve solver](../engine/include/cad/qev.hpp) tracks mass, temperature, pressure and piston work in two well-mixed volumes. The annulus and connecting passage share the cylinder pressure. A pressure-driven spring approximation sets the one-way lip gap. Actual shuttle lift and the 10 mm bore set the main exhaust area. The cutaway shows a 12 mm pad. The pilot supply and vent are ideal boundaries with 3.175 mm ports. The ports use compressible orifice flow with a discharge coefficient and a sonic limit on mass flux. [NASA Glenn explains choked mass flow](https://www.grc.nasa.gov/www/k-12/airplane/mflchk.html) and [isentropic expansion](https://www.grc.nasa.gov/www/k-12/airplane/isentrop.html).

The [3D finite-volume solver](../engine/include/cad/air_solver.hpp) advances density, momentum and total energy for ideal air with a first-order Rusanov flux and acoustic substeps. Two grid layers extend inside the outlet. A circular wall represents the complete bore there even though the CAD housing is cut away. The valve exchanges gas and energy with the inlet layer in either direction. Its mean pressure affects the shuttle load and the discharge rate. The pilot still vents to a separate atmospheric boundary.

### Where Forge runs the physics

The default mode for the valve on supported Macs is **Metal · QEV**. The old loop waited for the CPU to read outlet pressure and compute the next discharge. In the [coupled solver](../engine/metal/coupled_kernels.inc) the GPU reads its own outlet cells, checks the wave speed, advances the [chambers](../engine/metal/metal_valve.inc) and supplies the next [3D air pass](../engine/metal/air_kernels.inc). The field stays in GPU buffers between passes. Each batch integrates the pressure impulses and moments on the bodies.

| Work | GPU | CPU | Apple Neural Engine (ANE) |
| --- | --- | --- | --- |
| Free air | 3D fluxes, moving walls, open boundaries, pressure feedback | Builds and updates the solid mask, remaps gas when occupancy changes, supplies a double-precision reference | Unused |
| Chambers | Pressure, mass, heat balance from work and gas exchange, lip gap and compressible port flow | Sets the boundary conditions and corrects pressure for contact displacement | Unused |
| Motion | Driven slide travel, spring and damping forces, gravity, linear and angular velocity from air loads | Jolt detects collisions, projects constraints and advances world poses | Unused |
| CAD and viewing | Metal rendering, pressure and slice display | TypeScript, geometry, assembly, interaction, file tree and export | Unused |
| Possible design search | Many independent simulation jobs or model inference | Schedule trials and check candidates against the solver | A trained Core ML model could rank candidates before simulation |

The last row is a possible extension. Current simulation measurements use the CPU and GPU. Apple provides general compute kernels through [Metal](https://developer.apple.com/metal/). Its [Neural Engine example](https://machinelearning.apple.com/research/neural-engine-transformers) uses supported neural network operations for inference. Forge ships no trained model.

The [host](../engine/physics/mechanism.cpp) shortens contact intervals as bodies speed up. The wall mask and boundary velocities stay fixed within each interval. This approximation can change collision times or which cells a moving object covers. A seated valve charging against both stops can use a longer mechanical interval while gas exchange retains its own substeps. The GPU checks acoustic stability before each active field pass. Jolt corrects the swept pose at the end of a batch, and chamber pressure follows the corrected volume at fixed mass.

Pointer grabs use CPU chamber and body steps with GPU air until release. With linked mechanisms or hinges the automatic mode selects **Air · Metal**. Without a compatible GPU it uses **Air · CPU**. Only the valve with an outlet uses the coupled path. Standalone sealed pistons and the general joint solver run on the CPU. See [the solver options](DSL.md#inspecting-air-cells) to force a backend.

### Grid resolution and limits

To add a chamber, set **Exhaust** to **Open receiver** or **Closed receiver**. The [receiver comparison](exhaust.md) shows the CAD walls and how to probe the resulting 3D field.

**Resolution → Adaptive** combines smooth groups of eight cells into one volume on coupled Metal. The solver checks pressure, density and velocity differences within each block and across its neighbours at contact boundaries. It sums fine fluxes on coarse-to-fine faces. The nozzle and walls keep fine cells. Hover over the solver badge for active cells, merged blocks and total work. The visible grid still uses the selected finest pitch. On the two supplied grids the extra indexing and mesh changes cost more wall time than the saved updates. **Uniform** remains the default.

The [geometry mask](../engine/fluids/air_mask.hpp) marks occupied cell centres and intersections between neighbours as the solids move. Pressure forces act at those walls and can translate or rotate a body. The external boundaries exchange air with an atmospheric reservoir. The [air API](DSL.md#inspecting-air-cells) exposes the raw cells and a signed mass balance.

The default **Air Cell Size** of 3 mm gives 15 × 15 × 19 cells, covering 45 × 45 mm and reaching 51 mm beyond the exit. The 2 mm option uses 23 × 23 × 28 cells. Finer cells cost more per simulated millisecond. Objects outside the box receive no pressure load from it. Narrow gaps can close numerically and the wall positions and moving gas volumes are approximate. The grid is inviscid and diffuses sharp fronts. It does not resolve boundary layers, turbulent mixing or paper flutter. Treat the numbers as model comparisons. They have no experimental calibration.

## Detonation wave

Open **File → Detonation wave** or choose [10-detonation-wave.ts](../examples/10-detonation-wave.ts) in the project tree. **Live** starts paused. Press **Space** to play, **→** to advance one output or **R** to reset. The box marks the extent of the 3D grid. The rails are display geometry.

1. Choose **Pressure** to find the rising front. Pause and switch to **Gas mix** to see the same cells coloured from fresh (purple) to reacted (teal). The pressure scale starts at 0–3 and expands to the next whole unit when a frame's peak exceeds 3.
2. Choose **XZ** or **XY** for a lengthwise slice. Move the layer slider to inspect a different Y or Z. Choose **YZ** and **Align** to look down the length of the box. The view tracks the front along X. **Iso** or a free orbit lets you see where the slice sits inside the volume.
3. Click a cell or drag along the **Along X** plot to pin the probe. The plot shows pressure and reacted fraction through that row. **Follow front** finds the largest pressure drop along the row and selects the cell just upstream. Moving the X slider in **YZ** also pins the probe.
4. **Immersed beam** starts on **Flexible**. Choose **XZ** through the middle to see the deflection or **XY** below the tip to see gas pass the sides. Grey cells and breaks in the row plot mark solid material. Switch to **Rigid** to hold the same geometry still or **Off** to remove it. Use **Beam geometry** to move or resize the arm. Geometry changes start a fresh run.

The initial gas ahead of the front already moves toward −X. It pushes the default beam left before the incoming wave pushes it right. **Net load** integrates both faces and **Tip X shift** uses the actual model displacement. Moving the inspection cursor has no effect on the load.

**Backend → Auto** selects Metal on a compatible Mac and CPU elsewhere. The Live panel identifies the selected solver. Select **CPU** for the double-precision reference or **Metal** to require a GPU. **Axial cells** sets the long dimension, with one quarter as many cells in each transverse direction. See [live timings](../benchmarks/README.md#3d-wave-playback) before choosing a large grid.

Scrub through stored volumes to inspect earlier states. Changing the field, layer, camera or inspection cursor reads the current volume without advancing the calculation. At **64 × 16 × 16**, Live keeps the entire run. Finer grids retain a shorter recent history. For replay from start to finish choose **Baked** and click **Bake**. Both modes solve 100 intervals from *t* = 0 to 2.2. At 1× the player targets one dimensionless time unit per second. A large bake increases **Display stride** automatically to keep the field data within 224 MiB. The resolution line reports that adjustment. Both endpoints are retained.

### What the volume solves

The [Metal kernels](../engine/metal/wave_kernels.inc) and [CPU reference](../engine/include/cad/wave_volume.hpp) advance mass, momentum in X, Y and Z, total energy and unreacted mass on a 4 × 1 × 1 domain. They use adaptive substeps, limited MUSCL–Hancock reconstruction, HLLC face fluxes and split reaction steps. The side walls reflect flow. The two X ends are transmissive. Metal keeps the evolving state on the GPU in single precision and chooses the time step there. The host collects boundary totals, pressure and mixture fields and rewind state at output times. The [comparison tests](../tests/engine/wave_metal_test.cpp) check agreement, conservation, transverse motion and replay.

**Corrugated** displaces the initial front in both transverse directions. Later shape changes come from the equations. For comparison with the 1D reference use **Planar** with the beam **Off**. **Reaction → Off** still transports the initial mixture. Changing the grid, front or reaction starts a fresh run.

The [beam](../sdk/WaveBeam.ts) is a bottom-clamped rectangular solid. Its mesh determines its location, size, modal mass and bending stiffness together with the assigned material. At every gas substep the solver integrates the pressure difference across the two X faces, weighted by the bending shape. The new shape moves both walls. Short fluid intervals next to each wall merge with their neighbour, and pressure does work on the moving surface. Flow through the transverse faces uses the area left open by the beam. Metal performs these operations on the GPU. Rewinding restores the beam and gas together.

The beam uses one linear bending mode with 12% damping. The wall moves continuously along X, while width and height are sampled at cell centres. Increasing resolution can change the wetted area. This model omits viscosity, plastic deformation, fracture and torsion. The reported forces and stresses depend on illustrative reference scales of 100 kPa and 100 kg/m³. They cannot predict the response to a physical detonation.

Pressure, time and reaction progress are dimensionless. The benchmark starts with an established moving wave. It has no fuel-specific chemistry or ignition model. The [3D tests](../tests/engine/wave_volume_test.cpp) check transverse momentum, mass and energy balance including end fluxes, flat-front convergence and checkpoint replay.

### One-dimensional reference

The TypeScript `waveBenchmark()` function and the [agent's `wave` operation](agents.md#protocol) retain the 1D reference for comparison. Its [initial data](../engine/include/cad/wave.hpp) follow the non-stiff test in [Roussel and Schneider, §4.1.1](https://arxiv.org/pdf/1502.05235#page=14). The numbers below are for that reference calculation.

The [regression test](../tests/engine/wave_test.cpp) checks mass and energy balances including fluxes across the open ends. At dimensionless time 2.2 the nominal unit-speed front is at x = 0.2. Peak pressure below is the mean of frame maxima over the second half of the run.

| Cells | Front with reaction | Front without reaction | Mean peak pressure with reaction |
| ---: | ---: | ---: | ---: |
| 200 | 0.2321 | −0.6863 | 1.5634 |
| 400 | 0.2190 | −0.6888 | 1.6472 |
| 800 | 0.2112 | −0.6893 | 1.7053 |

Even at 800 cells the mean peak pressure is about 5.7% below the ideal post-shock value of 1.8083. The grid spreads the sharp front over multiple cells. This study has no physical gas species, 3D walls or coupling to the piston. It starts after the wave has formed and cannot predict initiation.

## Future work

The table outlines broader interaction types and measurements under consideration.

| Interaction | What the solver needs | What to inspect |
| --- | --- | --- |
| Ground or weld | Rigid bodies and local attachment frames | Remaining degrees of freedom, reaction load |
| Hinge or slider | Axis, origin and allowed range | Angle or distance, speed, limit reactions |
| Pin in slot, cylindrical or ball joint | Allowed translations and rotations | Joint travel and play |
| Nonlinear bushing | Measured force and damping curves | Preload, displacement, dissipated energy |
| Drive or external load | Force at a point, torque, gravity or a motor curve | Torque, speed, power and stall |
| Contact | Collision shapes from solids and material pair properties | Clearance, normal impulse, slip and rebound |
| Transmission | Gear ratio, screw lead, rack pitch or cable length | Direction, mechanical advantage and backlash |
| Trigger | Threshold, crossing direction, hysteresis and action | Event time and the state before and after |
| Structural study | Loaded faces, supports, material and load history | Deflection, stress distribution and convergence |

Future motor studies should distinguish prescribed motion from a torque-limited drive. A prescribed trajectory can tell you how much torque a motor would need. A torque-limited motor can stall.

### Implementation order

1. **Constraint diagnostics.** Report redundant and conflicting constraints by assembly path and check closed loops for drift.
2. **Contact and loads.** Report impulses, slip and joint reactions alongside the existing solid paths, points and normals. Check curved contacts under finer tessellation.
3. **Interaction and evidence.** Add force arrows, joint limit overlays, clearance checks and an event timeline. Report both sides of an interaction, including equal and opposite impulses. For sharp impacts, compare impulse under timestep refinement before trusting a peak force.
4. **Reusable mechanisms.** Compose motors, transmissions, cams, latches, linkages and actuators from the primitives. Keep measurement, export and scoring tools pluggable. A plugin that exchanges loads within a step needs an explicit solver interface beyond the current snapshot tools.
5. **Multiphysics.** Extend closed chambers to spatial flow with open ports and moving boundaries. Couple thermal expansion and compliant contact only after each subsystem has its own balance and convergence checks.

### What an agent should be able to prove

Give a candidate a repeatable set of inputs and check measurable outcomes. For the lever, record minimum clearance, first contact time, peak handle torque, carriage stroke, return error and energy change. Verify that removing the lever removes its driving force. Change the friction and halve the timestep, then compare the results. Reject failed or unconverged runs before ranking candidates by mass or cost.

The [streaming protocol](agents.md) already supports independent design trials and motion traces. These jobs run in parallel. Within one design, parts that exchange forces must advance on a consistent simulation clock.

## References

For the spatial compliance approach, see [Ding and Selig, On the Compliance of Coiled Springs](https://researchportal.lsbu.ac.uk/en/publications/on-the-compliance-of-coiled-springs-3/). Forge uses a numerical integration of the wire compliance and reduces the response to axial loading between the seats.

For the wave initial data and comparison state, see [Roussel and Schneider, Adaptive multiresolution computations applied to detonations](https://arxiv.org/pdf/1502.05235#page=14).

Fusion exposes joint freedoms and lets users select pairs for contact analysis. [Joint types](https://help.autodesk.com/cloudhelp/ENU/Fusion-Assemble/files/GUID-8818AE31-958A-4A59-989B-9875A174C67A.htm) · [Contact sets](https://help.autodesk.com/cloudhelp/ENU/Fusion-Assemble/files/ASM-CONTACT-SETS.htm)

SOLIDWORKS Motion Analysis combines mechanical loads with mates and can pass computed loads to a structural study. [Motion Analysis overview](https://help.solidworks.com/2025/English/SolidWorks/motionstudies/c_Motion_Analysis.htm?id=e2c1da7540224ebf8e5b22d77f343e61)
