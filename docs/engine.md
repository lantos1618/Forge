# Four-stroke engine

Open **File → Four-stroke engine** and select **Live** at the top. Press **Space** to start. Try moving **Throttle** from 100% to 50% and back. Watch the RPM in the footer and the spacing of the pulses in **Spectrogram**. To see the cam lobes turn, select **0.05×** on the bottom bar.

## Change the speed

At the latest live frame, these **Inputs** change the running engine while preserving the crank, clock, gas state and sound history.

| Control | What changes |
| --- | --- |
| **Bore** | Change the diameter from 28 to 32 mm. The mesh, swept volume, pressure, gas work and moving mass update. The edit holds the instantaneous crank angle, RPM and trapped mass constant. An adiabatic resize and a change of inertia impose work tracked in `resizeGasJ` and `resizeKineticJ`. |
| **Throttle (%)** | A butterfly restricts the intake. Closing it reduces the incoming air and available heat. There is no idle bypass or governor. A closed throttle can stall the engine. |
| **Load (mN·m)** | A brake takes energy from the shaft. Increase it to slow the engine under load or decrease it to let the engine accelerate. The setting gives the opposing torque at 3,200 rpm. Torque varies with the square of speed. |
| **Spark**, **Advance (°)** and **Heat J** | Set ignition, timing and available heat for the next trapped charge. The solver reads all three when the intake closes. An active burn finishes under the previous settings. |

RPM follows the work done by the gas and the brake. It fluctuates even within one revolution. At the same crank angle after eight cycles, the default 3D study finishes near 3,230 rpm at full throttle and 2,669 rpm at half throttle with the default load of 800 mN·m.

**Cam Lift** (0.75–3.5 mm) and **Cam Duration** (180–240 crank degrees) change the lobe profiles and valve openings. The intake opens at 0° and closes at the selected duration. The exhaust opens that many degrees before 720° and closes at 720°. Both cams turn once for every two crank revolutions. The same lift law drives the roller followers, poppets and valve curtain areas. The drive ratio is prescribed. The model omits cam contact forces, valve springs and valve float.

Changing the cams, stroke, clearance, exhaust model, initial RPM or starting angle requires a fresh solve from the initial state. Dragging a setup slider keeps the existing study running until you release it. Forge starts the new study automatically if the previous one was playing. A paused study stays paused. In the [code pane](projects.md), compatible changes preview as you type. **⌘S** saves the source. **⌘R** rebuilds it from disk.

## Turn the crank

Choose **Front** or **Iso** in **Live**. Drag the blue flywheel or crank around the shaft. A drag starts a paused simulation. Edge-on views orbit instead. The pointer's angular travel over wall time sets the signed shaft speed. Turning backwards pumps the gas without triggering spark. Holding still stops the crank. Release while turning to coast, or press **R** to return to the configured starting speed.

Both engine examples accept an unwrapped angle and signed speed through `study.grabCrank(targetDeg, driveRpm)`. For example, from 405° use `study.grabCrank(360, -30)` to turn back 45° at 30 rpm. Manual steps span at most one degree or 2 ms, whichever comes first. The crank stops at its target. A speed of zero holds the current position. Call `study.grabCrank(null)` to release. Angle-only calls retain the torque-limited spring and damper. Port flow and the simulation clock continue while held. `gripWorkJ` and `detentLossJ` track hand work and stopping losses.

## Run and inspect

- **Live** starts paused. **Space** toggles playback and **→** solves one degree. Drag the ruler to inspect recent poses. The end button returns to the latest solved time. The worker integrates up to the starting crank angle, then advances on demand until paused or stalled. To recover from a stall, reopen the throttle, click **Reset** immediately left of **Play** and press **Space**.
- **Try a different load.** Scrub back, change **Load** and press **Space**. The edit restores the selected crank position, shaft energy, cylinder charge, ignition state, work totals and any active 3D exhaust field. The next step uses the new brake torque. The restored engine starts with the hand grip released. **Run here** starts solving directly from the selected frame. Either action replaces the later history once accepted. **Play** alone reviews the recorded poses and sound. [Checkpoint details](runtime.md#branch-from-a-live-checkpoint)
- **Baked** opens **Bake settings**. Set **Cycles** (1–108) and press **Bake** to calculate the recording. Press **Space** to play motion and sound together. Drag the timeline or step between saved poses with **←** and **→**. The bolt seeks the next spark and wraps around. The chart icon finds peak cylinder pressure. **Tools** exports the current pose.
- Edit settings while replaying a recording. **Showing previous bake** means the new values are staged. **Bake again** replaces the recording after the solve succeeds. Edits during that solve are kept for the following bake. Returning to **Live** uses the edited settings and starts a fresh study.
- Click the **speed multiplier** for presets or drag it horizontally to adjust the time scale. The actual live multiplier shows the rate achieved on this machine. At 1×, one simulated second takes one wall-clock second when the worker keeps up. The elapsed time is simulation time.

The pressure gauge colours the cylindrical charge between the piston and head by its uniform absolute pressure. The footer shows temperature, crank angle, RPM, instantaneous gas torque and piston motion. The arrows show **solid velocities** at the piston, wrist pin, crank pin, rod and valve caps. Length and colour use a logarithmic speed scale. A dot indicates motion towards you and a cross indicates motion away. The cylinder overlay does not display the exhaust grid.

## Define a bake in code

Choose **File → Code** (⌘E) and edit `bakePlan` at the top of [08-engine.ts](../examples/08-engine.ts). The default 27 cycles last about a second at the default operating point. RPM changes the duration, and a stall ends the recording early. The sidebar overrides the starting settings for the current session. Saving the file changes the defaults for future runs.

To run a one-off experiment from TypeScript, pass overrides to `recording()`. This example closes the throttle partway at 250 ms and reopens it under greater load at 650 ms.

```ts
import createEngineStudy from "./examples/08-engine.ts"

const engine = createEngineStudy()
const take = engine.recording({
  cycles: 27,
  initialRpm: 3200,
  playbackScale: 1,
  keyframes: [
    { atMs: 250, throttlePct: 45 },
    { atMs: 650, throttlePct: 100, loadMilliNm: 1000 },
  ],
})
console.log(take.samples.at(-1)?.ms, take.stalled)
```

Keyframe times use simulated milliseconds from the start of the recording. Each change applies at the first crank step at or after that time and holds until another change. The API returns every crank sample and the complete base64 WAV in `take.audioWav`. The viewer uses `displayStride` to space saved poses, increasing it for long recordings to target 7,200 frames. It also keeps both endpoints, every spark and the first pressure maximum. This leaves audio and integration resolution unchanged.

## Listen to the outlet

The speaker starts on. **Live** and **Baked** share the mute setting. Enable the **ear 1×** button to keep the original pitch at any motion speed. In slow Live runs, sound arrives in short bursts. Replay from retained history or choose Baked to hear a continuous clip. The worker generates 48 kHz mono audio from the intervening crank steps. The live queue buffers about 50 ms. Pausing or stepping stops sound. Seeking and resuming uses the corresponding point in the waveform. Press **R** to reset and pause. Live starts a fresh run with the current settings. Baked returns to the first frame of the existing recording.

Choose **Exhaust** under Inputs to compare the three paths.

| Mode | Gas exchange | Audio |
| --- | --- | --- |
| **3D air** (default) | Bidirectional exchange with the local gas grid. Solved port pressure feeds back into the cylinder. | Pressure relative to ambient at an off-axis grid cell. |
| **Estimated** | Orifice against a fixed 1 bar reservoir. | Filtered derivative of mass flow plus repeatable broadband noise scaled by jet power. |
| **Pulse** | Same fixed reservoir. | Filtered derivative of mass flow alone. |

The [3D exhaust](../engine/include/cad/exhaust.hpp) uses the [finite-volume compressible Euler solver](../engine/include/cad/air_solver.hpp) on the CPU. The 9 × 9 × 8 grid uses 2.5 mm cells, a centred port and stem, a 5 mm head and open exterior boundaries. Symmetry reduces duplicate cell updates for this fixed geometry. The full grid remains available for numerical checks. The valve opening controls mass, enthalpy and momentum transfer. Acoustic substeps obey the grid stability limit even when the display advances multiple crank degrees.

The probe is 5 mm off axis and 6.25 mm beyond the head. Forge samples it at least 96,000 times per simulated second while the field is active. The [audio converter](../sdk/ExhaustSound.ts) integrates the pressure over each output sample, removes slow drift with a 12 Hz high-pass filter and applies fixed listening gain and a peak limit. Live and Baked share this conversion. Muting keeps the gas solver running. No recording or generated noise is mixed into the 3D signal.

This is a **near-field pressure trace**. It includes local flow pressure. The coarse symmetric grid cannot resolve turbulent mixing noise, arbitrary obstructions, a muffler or propagation to a distant listener. Digital levels have no calibrated relationship to acoustic loudness.

## Choose a listener

With **Exhaust → 3D air**, open the microphone menu and choose **3D camera mic · probe pressure · 1×**. The [camera microphone](runtime.md#camera-microphone) propagates the normalized audio from the near-field pressure probe through uniform air. It samples the wave at the viewport listener. Live updates the position between blocks. Replay a recording to hear it from a new position. The spectrum includes this propagation.

**Camera** mixes the exterior source with [housing vibration](motion.md#how-housing-sound-is-calculated) and adjusts the level with viewing distance. **Original monitor** isolates the source. **Chamber mic** follows the uniform cylinder pressure. Switch listeners during a live run, while reviewing history or in Baked.

## Navigate the graphs

Click the waveform icon to inspect the signal even while muted. Open **ⓘ** independently to compare the graph with **Inputs** or **State**. Choose the thermometer for the chamber gas temperature in kelvin. Drag the heading to move the panel. Hover inside the graph for values.

| Gesture | Effect |
| --- | --- |
| Drag a rectangle in the spectrogram | Zoom to the selected time interval and frequency band. Drag horizontally or vertically to zoom one axis. |
| Pinch inside the spectrogram | Zoom both axes around the pointer |
| Scroll in either graph or pinch in Spectrum | Zoom frequency around the pointer |
| Option-scroll over the spectrogram or scroll on its time labels | Zoom the time axis |
| Shift-drag in the spectrogram or drag in Spectrum | Pan the zoomed axes |
| Click the spectrogram in Baked or paused/replaying Live history | Seek motion and sound to that time while keeping the current play or pause state |
| Double-click the plot or choose **Reset view** | Restore the whole range |

While solving, **Live** displays the latest 4.8 seconds of audio. Zero marks the latest analysed window. Pausing or scrubbing back shows the retained audio against simulated time. The cursor follows playback. Forge keeps generating audio when muted, so you can rewind, unmute and listen. The ear button selects which recorded signal the waveform panel analyses. **Baked** analyses the original 48 kHz waveform even in slow motion. **Spectrum** uses up to 4,096 samples (85.3 ms) around the playhead in recordings and the latest second during live solving. It reports the strongest peak over 15 Hz–20 kHz. **Mower reference** adds the fixed recording trace. **Compare runs…** opens the saved comparison below.

The [spectrogram](../engine/acoustics/Spectrogram.hpp) uses centred Hann windows of 4,096 samples for lower frequencies and 1,024 for higher frequencies with twofold zero padding. Live emits a column every 10 ms with about 43 ms lookahead. Baked distributes 480 columns over the clip. Colour spans −90 to −15 dBFS with a full-scale sine as reference. The [spectrum](../engine/acoustics/Spectrum.hpp) removes the mean and uses a Hann window and a 65,536-point FFT. The viewer analyses PCM before device buffering and system volume.

## Compare with a recording

![Three seconds of the mower, estimated exhaust and 3D probe on identical frequency and time axes](media/engine-spectrogram.png)

The source is [WWS Lawnmower.ogg](https://commons.wikimedia.org/wiki/File:WWS_Lawnmower.ogg), recorded by Leena Ahonen for Work With Sounds / Werstas on 14 June 2015, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). It captures a complete Klippo mower with a Briggs & Stratton Diamond I/C 45. The 48–51 s excerpt was mixed to mono and resampled to 48 kHz. A 24 Hz spacing suggests about 2,880 rpm assuming one firing every two revolutions. There is no tachometer trace.

For both Forge clips, start at 2,880 rpm with the default cam, spark and full throttle. Run Live at 1×, discard the first second and retain the next three seconds. We adjusted the brake to compare at the same average speed because solving the port changes pumping work.

| Signal | Load at 3,200 rpm | Mean rpm | Strongest peak | Median power frequency | Power below 250 Hz |
| --- | ---: | ---: | ---: | ---: | ---: |
| Whole mower | Unknown | ~2,880 | 120 Hz | 192 Hz | 62.7% |
| Estimated | 1,169 mN·m | 2,878 | 192 Hz | 193 Hz | 66.7% |
| 3D air | 1,017 mN·m | 2,878 | 24 Hz | 48 Hz | 97.2% |

![Average power spectra and median frequencies](media/engine-spectrum.png)

The 3D signal emphasises the firing frequency and lacks much of the mower’s higher-frequency energy. The estimated signal is closer on these aggregate measures. The mower recording includes the blade, housing and surroundings. It cannot validate the individual outlet pressure or the cylinder model.

The saved spectrogram uses an 8,192-sample Hann window, 16,384-point FFT and 4 ms hop. It averages power density over 480 logarithmic display bands. The table uses Welch averages over one-second Hann windows with 75% overlap and 1 Hz bins. Each clip uses its own integrated power from 15 Hz to 20 kHz as reference. The saved dB/Hz scale therefore differs from the live dBFS display. The [reference script](../reference/mower_spectrum.py) regenerates the viewer overlay.

## What drives the motion

[EngineCycle](../sdk/EngineCycle.ts) integrates uniform ideal gas and the slider crank in one-degree steps. The [geometry](../examples/08-engine.ts) supplies the piston, wrist pin and rod masses, flywheel dimensions and rotating mounts. Exact linkage kinematics set piston descent, volume and the rod angle. Positive piston velocity points downwards. Net gas work against atmospheric back pressure and the shaft load changes kinetic energy. The rod is a uniform slender rod. Bearings, small journals and crank web inertia are omitted.

Each step splits volume change into two adiabatic intervals with heat release or gas exchange at the midpoint. The intake reservoir is at 1 bar absolute and 298.15 K. The gas has a fixed heat-capacity ratio of 1.4. The smaller of the valve curtain area and free port area around the stem limits flow, with an assumed discharge coefficient of 0.7. The intake also sees the projected butterfly opening. Flow follows the pressure gradient and [chokes at the sonic condition](https://www1.grc.nasa.gov/beginners-guide-to-aeronautics/mass-flow-rate-equations/). Residual gas carries into the next stroke.

**Spark** enables a prescribed 46° heat release starting at **Advance** degrees before compression top dead centre. **Heat J** sets the maximum energy per firing. The illustrative fuel schedule also caps heat at 1.2 J per mg of fresh air retained at intake closing. The model has no combustion chemistry or stress prediction. The CAD cutaway is for inspection and the cycle uses a complete cylinder.

## Inspect the data

From the repository root, after building the native addon, use Node.js to inspect one complete cycle.

```sh
node --input-type=module - <<'JS'
import create from "./examples/08-engine.ts"
const engine = create()
engine.set({ crankAngleDeg: 0, throttlePct: 70, camDurationDeg: 200 })
const cycle = engine.cycle()
console.table(cycle.filter(s => s.angleDeg % 90 === 0),
  ["angleDeg", "ms", "pressureBar", "outletPa", "rpm", "torqueNm", "shaftWorkJ"])
JS
node --test tests/sdk/engine_cycle.test.ts tests/sdk/exhaust.test.ts
```

`cycle()` throws if the engine stalls. `live()` supplies a stateful iterator in Live mode. `recording()` returns samples with rigid transforms relative to the starting design. In 3D air, `outletPa` is absolute port pressure. Each active `probePa` array spans the previous `intervalMs` with evenly spaced gauge pressures, including both endpoints. Only audio conversion consumes the raw arrays in the viewer.
