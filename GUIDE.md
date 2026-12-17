# Valve Lab 0.19.0 user guide

[Build the app](README.md#run-on-macos) and open **Valve Lab.app**. The Designs folder starts with two editable TypeScript files.

- [QEV](Examples/QEV.ts) opens first. Press Space to run, S to supply, E to vent and G to toggle refill. Press V to frame the valve and R to frame the ram.
- [Car](Examples/Car.ts) uses one slider to size both wheels. Run and drag the chassis with Select. Release while moving to roll it.

Open [DSL.md](DSL.md) for the typed builders, controls, measurements and solver limits. The app accepts single-file TypeScript. Older command files and retired globals no longer compile. Existing personal files stay separate from the two starter designs. New designs you save stay in the folder you choose.

## Workspace

Use **2D**, **3D**, **Code** and **Chat** above the file tree. Drag the dotted title grips to place Files and Chat independently. Drop within 110 points of an edge for the outside slot and farther inward for the inside slot. Code docks to either side of the viewport. The timeline docks above or below. Drag dividers to resize. **View → Reset Layout** restores the defaults.

**Copy report** copies the latest built simulation as JSON. **Include results** attaches solver data to a chat edit when you send it and requires review before applying. The report includes the time, measurements, mesh, accepted passes and retries. Rebuild outstanding edits before attaching results. No background conversation runs between the app and a desktop agent.

Use the macOS **File** menu to open, save or export a design. **View** switches between Section (⌘2) and 3D (⌘3) and toggles Code (⌘E), Files (⌘B) or Chat (⌘J). Press ⌘Return to build from the editor.

## Run the QEV

New and unchanged QEV starters open with **100 bar absolute** in the tank, about **1,450 psi absolute**. The refill target also starts at 100 bar. The generator starts off. Existing edited designs keep their settings. The unit switch changes how the app displays absolute pressure. In the same convention, 800 psi equals 55.16 bar and 3,000 psi equals 206.84 bar.

Click the value beside **Initial** and enter an absolute pressure such as `60 bar` or `300 bar`. If a run has already begun, **Reset** applies the new initial fill. **Refill to** belongs to the optional generator and leaves the initial fill alone. The ideal-gas model has no real-gas equation of state or material failure model. A completed simulation cannot establish safe operating pressures.

Use the speed menu on the right of the timeline. You can switch modes during a run and keep the current solution and elapsed time.

| Mode | Behaviour |
| --- | --- |
| **Fastest** | The new starter default prioritizes the solver. It groups adaptive steps and aims for a fresh snapshot about every 100 ms, up to 128 ticks at a time. |
| **Auto** | Uses the same adaptive integration with more frequent redraws. |
| **Target speed…** | Enter simulated milliseconds per real second. Enter `0.1` to aim for 1 ms every 10 seconds or `1000` for real time. **Limited** in amber means throughput fell below 90% of the requested rate in the measurement window. |
| **Steps per update** | Select a fixed batch with the original gas timestep and stability retries. Larger batches can take longer than adaptive playback. |

All modes advance mechanics every 16 nominal ticks. Only accepted solutions advance the clock. The application never skips ahead to meet a rate target.

**Sim** shows the physical time at the playhead. **Real** is a stopwatch for time spent running the live simulation in this session. It pauses during pause, scrubbing and replay, resumes when live solving continues, and clears on Reset or a fresh build. It shows minutes, seconds and tenths, adding hours for long sessions. A change to the valve controls does not restart the stopwatch.

The performance overlay shows accepted gas passes per second and the most recent physical gas timestep. The timeline and **ms/s** readout track simulated time. At 0.1 ms/s, one simulated millisecond takes ten seconds to compute. Real time would read 1,000 ms/s.

### Inspect volumetric flow

The default design opens a 3D cutaway. Its 704 × 280 mm world uses 0.5 mm cells near the mechanism and 2 mm cells in distant free air. Change `freeAirLOD` in the domain settings to 2 for 1 mm exterior cells or 1 for uniform resolution. Smaller cells resolve more detail and increase compute time. The XY grid is coupled to a local 8 × 44 × 45 Cartesian block around the seat. The 4 mm axial block leaves room for moving rubber. The rest of the assembly, including the moving surfaces, uses the planar solver. Press **V** with Pressure selected to see a YZ section across the cavity. **Around seat** reports net mass flow across that section’s horizontal midline throughout the block, positive upward. Local recirculation can produce a small net reading.

At valve zoom, **Turn flow** reports the upper and lower gas flows into the exhaust in g/s. These are instantaneous estimates from normal momentum density across each turn. A negative value means reverse flow. The gas between those cuts and the outlet can accumulate or expand, so the two readings need not sum to the outlet reading in a single frame. **Cylinder gas peak** is the highest local gas speed on the pressure side of the ram. Ram travel and rod speed describe the moving solid.

Choose **Display → Emphasize slow flow** to lengthen and brighten weak vectors on the XY and YZ slices without changing the gas state or numeric readings. Select **Origin** to follow the tagged gas from the supply fill.

Choose **Display → Streamlines** to follow the instantaneous XY velocity through a bend in either view. Arrowheads point downstream. The lines use the current gas state, stop at solid boundaries and can change every frame. They cannot track the same parcel through time or follow it out of the plane. Turn Streamlines off for individual arrows. The YZ inset uses its own labelled pressure range and projects velocities onto that section. The main viewport keeps the global scale.

The solver assumes symmetry in Z. At each axial end of the local block, open gas faces meet the planar section at their corresponding radius on the same side of the axis. The calculation rotates radial momentum and limits the shared open area to the available depth on each side. The rubber bands have constrained shear travel including reverse deflection, with no full continuum deformation or stress tensor. Neither the 3D view nor a successful numerical check establishes accuracy at high pressure.

### Observe venting

Click a region in the pressure or density legend to focus its trace and scale the vertical axis to the visible time window. Click it again to restore all traces. This helps when the supply pressure is much higher than the cylinder pressure. While the ram presses against its extension stop, the overlay shows the gas and spring forces along the motion axis.

The sleeve connects the supply to the pilot during **Supply**. When it moves to **Vent pilot**, it isolates the tank. The cylinder and connected cavity discharge through the outlet. It is normal for the tank to stay pressurized. **Delivery** measures the pilot tube, **Exhaust** measures the outlet and both record rightward flow as positive. They measure separate streams and can have different pressure histories.

Press **E** after supplying the pilot. Watch **Exhaust** for signed mass flow and **Cylinder** for the pressure and remaining gas mass on the driving side of the head. These readings use the section model. Positive outlet flux points right. The exhaust measurement is taken inside the outlet near its end. The cylinder measurement covers the bore up to the moving head and excludes the valve passages. Its mass can briefly keep rising after a vent command as the sleeve and seal move. Both travel labels can read zero during discharge. The return spring can only pull the ram off its stop once the opposing gas load falls sufficiently.

The solver discards an unstable gas trial and retries the same time interval with shorter steps. Only accepted intervals advance the clock. A persistent failure pauses the simulation.

## Inspect the section

Use 2 for Section, 3 for 3D, F to frame the selected part and 0 to fit everything. Use the wheel or pinch to zoom, and middle drag to pan.

The section redraws geometry at screen resolution and adjusts detail to the visible area. The lower left shows a physical scale and the solver pitch when zoomed in. **Display → Solver cells** in a live QEV section shows the gas samples without colour interpolation. Fixed wall cells are slate and moving solid cells are teal. Grid lines show the 0.5 mm fine cells and 2 mm exterior cells when zoom allows. The scale lists both sizes. Toggle the same item to return to design geometry.

The normal centre section uses the sketch outline and interpolates gas colours at the edges. The raw view shows cell occupancy. Fractional lip fluxes and the local annular path are separate from that mask. Zooming never changes the solver grid, clock or simulation history.

Choose **Asinh** or **Linear** next to the colour legend. The nonlinear scale makes small variations near ambient conditions easier to see while retaining high values. Hover for the midpoint. Numeric probes always show physical quantities.

Press **V** while running QEV. The rates overlay includes each lip opening in µm, signed gas flow in g/s and the centre displacement relative to the rim. Positive flow travels right. A gap smaller than the grid pitch uses a partial flow face. A narrow gap may be invisible at fit zoom.

## Local development

Build with `./build.command` from this folder on a Mac with Xcode and Metal. Run `./verify.command` to check the signature, simulations, editor and reference samples. The source and vendored dependencies live alongside the app. The reference covers Car and QEV only. These examples are numerical demonstrations. They do not establish hardware performance or pressure limits.

### Reproduce the QEV checks

Run these commands from the source folder on a Mac with Metal.

```sh
app="Valve Lab.app/Contents/MacOS/ValveLab"
"$app" --spatial --refine
"$app" --profile-cycle --3d
```

The refinement check halves the time step at a fixed spatial pitch and duration. The 3D regression compares a passage around a fixed obstruction with a sealed control at the same position. These are numerical checks. Accuracy against hardware would require independent measurements and spatial refinement.

For a frame budget breakdown run `"$app" --profile-cycle --frame-budget`. The CSV reports sequential wall times for 16 nominal ticks, transfer and a 3D pressure render with velocity arrows. The 120 Hz display budget is 8.333 ms per frame. A completed group of 16 ticks advances this model by 1.792 µs. Live playback can overlap rendering with the next solve.

The cycle benchmark uses 128 steps per batch, a 2,048-step warmup and separate timings for solving, copying and rendering. The QEV editor opens at step zero in Fastest mode. The air model uses 112 ns per nominal tick. Auto adapts the actual gas timestep within each full 1.792 µs interval.

To save a reproducible image of both turns, run `"$app" --preview "$PWD/turns.png" --turn-preview --detail --model`. Omit `--model` to render the XY section. The preview uses a temporary project, a 60 bar initial fill and Auto gas stepping. It commands vent after 12,288 ticks and captures the accepted state 8,192 ticks later. The live stopwatch stays at zero because the command advances the solver directly.

Use `"$app" --spatial --hold 60 300` to check the sustained runs. For each case the test supplies at step 4,096, vents at 81,920 and finishes at 98,304. The test reports wall time and rejected gas trials, and checks the gas state and cylinder travel throughout.


The release check uses the same adaptive gas steps as playback. It verifies outflow, falling cylinder pressure and mass, and compares the pressure and mass readings against a separate sum over cells up to the moving head. Add `--short` for a short supply pulse or `--fixed` for reference stepping. Add `--taps` to report simultaneous gauge readings from the accepted simulation history. Each `tap` row contains simulated milliseconds, Delivery in g/s and Exhaust in g/s. Both pulse lengths keep the same observation window after the vent command so the valve has time to move.

```sh
"$app" --spatial --release 60
"$app" --spatial --release 300
```

To compare cumulative exhaust flow with the gas inventory in the connected valve and cylinder, use the longer 300 bar regression. It switches the sleeve at step 39,936 and checks that the ram begins to return by step 229,376. The test integrates the signed outlet readings after the pilot seal closes, including the off-plane gas cells in the inventory. It checks numerical consistency within this model.

```sh
"$app" --spatial --release 300 --balance
```

## Diagnostics and parameter fitting

See [measured timings and numerical checks](PERFORMANCE.md). Run `python3 Handoff/check_constants.py` to check the declaration boundaries in the two designs, TypeScript runtime and selected Swift files, and compare the Swift and Metal gas buffer slots.

`--profile-cycle --auto` benchmarks Auto with the same 128-tick reporting interval as the fixed benchmark. The CSV separates gas GPU, motion, diagnostics, state transfer and rendering time. The solver rate excludes rendering and transfer. Use `--profile-cycle --compare-dispatch` to alternate the two Metal paths and compare cell data after every 1,024 ticks. Use `--profile-cycle --playback` to measure eight wall seconds of Fastest playback, including transfers and rendering the 3D cutaway. Append `--smooth` for Auto or `--target-ms-s 0.05` for paced playback. Append `--uniform` for a comparison at the same world size with fine exterior cells. The CLI does not present a window.

`--fit FILE SLIDER READING TARGET TOLERANCE STEPS [MANUAL]` performs a local bounded search. Use an exact reading key from `--run`. Every trial resets, applies the same optional manual target and advances to the same simulation time. Candidates that change the clock or fail the solver are rejected. The score is `10 / (1 + absoluteError / tolerance)`. The search keeps the lowest error, halves the search distance on a tie or regression and stops at tolerance or after six rounds. The result is JSON. It leaves the source file untouched.

```sh
"$app" --fit Examples/Car.ts radius "datum/0/Wheel mass (g)" 100 1 16
```
