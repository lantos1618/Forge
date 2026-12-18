# Four-stroke engine

Choose **File → Four-stroke engine**. On the bottom bar or under **Parameters → Run mode**, choose **Live** or **Baked**. Both use the same one-degree integration, starting from the selected crank angle. Changing model inputs or mode starts a new run. You can rotate the view and toggle overlays without resetting the calculation.

- **Live** opens paused. Press **Space** to run or pause. **→** solves the next degree. The worker carries the kinetic energy, gas state and elapsed time forward until you pause, change inputs or the crank stalls. The speed menu sets the requested rate. The live readout measures the rate actually achieved. Forge only computes the initial state up through the chosen crank angle when opening the study.
- **Baked** computes **Cycles** (1–32, default 8) up front, or as many as possible before a stall. Drag the timeline or step with **←** and **→**. The bolt seeks the next spark and wraps around. The chart icon finds the highest recorded pressure. **Tools** exports the current pose.
- **Design** opens the static CAD model. **Motion** returns to the selected run mode.

## Read the cylinder

The gauge toggles a translucent cylinder between the crown and the head. Its colour represents one absolute pressure throughout the gas. The status shows pressure, temperature, crank angle, rpm, torque and piston motion. The arrow button toggles **solid velocities** at the piston, wrist pin, crank pin, connecting rod and valve caps. Arrow length and colour use a logarithmic speed scale. A dot indicates motion towards you and a cross indicates motion away. Gas velocity inside the cylinder is unresolved.

## Listen

In **Live**, click **Sound** beside the pressure gauge on the bottom bar. Press **Space** if paused. The speaker turns teal when enabled. Live starts at **1×** with sound off. **Spectrogram** can request the same signal while the speaker stays muted. The worker uses every crank step between screen updates to generate 48 kHz mono audio. The output buffers about 50 ms to absorb timing jitter. Slower speeds spread the pulses farther apart while preserving the short response of each pulse. Pausing or stepping stops audio. Click **Sound** again to mute.

In **Baked**, the speaker plays the full exhaust signal once at physical speed, independently of the visual playback rate. Visual playback defaults to **0.05×**.

Both modes use [the signed exhaust mass transfer](../ts/src/ExhaustSound.ts) at each crank step. A filtered time derivative of mass flow estimates the pressure pulses from a compact source. **Jet noise → Estimated** adds repeatable, band-limited noise whose amplitude follows the square root of the estimated jet power. Switch it **Off** to isolate the pulse signal. It has no effect on valve flow or shaft torque.

Live uses fixed gain with a peak limit. Baked normalises once across the whole run. The model omits exhaust pipe resonances, reflections, microphone placement and the sound of moving hardware. The broadband component and listening gain are illustrative. No recording is mixed into the output.

## See the sound

Click **Spectrogram** beside **Sound** in Live, or the waveform icon beside the speaker in Baked. Drag the heading to move the panel. Click and drag in the colour plot to read frequency, level and time.

- **Live** shows the last 4.8 seconds of generated audio. Press **Space** to start or pause. Time runs left to right with the latest analysed window at zero. Enabling the graph starts a fresh history. Changing playback speed clears it. Use **1×** when comparing against a recording.
- **Baked** shows the whole audio clip at physical speed, including its short filter tail. The white cursor follows the motion slider. Playing the audio preview uses its own clock.
- **20 kHz** shows the full band on a logarithmic frequency axis. **600 Hz** spreads the low harmonics across a linear axis. Brighter colours mean higher signal levels. The scale is fixed from −90 to −15 dBFS, referenced to a full-scale digital sine. These levels cannot predict acoustic loudness in a room.
- **Spectrum** shows the latest second of audio, or the available samples for a shorter run. It reports the strongest peak from 15 Hz to 20 kHz. **Mower reference** adds the fixed orange recording trace. Both curves use their own integrated power over that band. Changing the model speed moves only the Forge trace.
- **Compare runs…** opens the saved three-way comparison below. It stays fixed as the live engine runs.

The [spectrogram](../cpp/viewer/Spectrogram.hpp) uses centred Hann windows of 4,096 samples through 600 Hz and 1,024 samples above it. Both transforms use twofold zero padding. Live emits a column every 10 ms with about 43 ms of lookahead. Baked distributes 480 columns over the clip. The [line spectrum](../cpp/viewer/Spectrum.hpp) uses a Hann window and a 65,536-point FFT, with the mean removed. The viewer analyses PCM before device buffering and system volume.

## Compare with a recorded engine

![Time and frequency of the recorded mower, original engine model and revised engine model](media/engine-spectrogram.png)

The source is [WWS Lawnmower.ogg](https://commons.wikimedia.org/wiki/File:WWS_Lawnmower.ogg), recorded by Leena Ahonen for Work With Sounds / Werstas on 14 June 2015, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). It captures a complete Klippo mower with a Briggs & Stratton Diamond I/C 45. The 48–51 s excerpt was mixed to mono and resampled to 48 kHz. Peaks spaced about 24 Hz apart suggest roughly 2,880 rpm if one firing occurs every two revolutions. There is no tachometer trace.

The comparison uses three seconds of 1× Live output after one second of warm-up. To reproduce the revised operating point, set **Initial rpm** to **2,880**, **Load milli Nm** to **1,169**, **Jet noise** to **Estimated**, and keep the other defaults. The original model needed 1,232 mN·m for a similar speed. The saved spectrogram uses 4 ms hops and each clip’s total band power as its reference. That allows comparisons of spectral shape across different gains. Its dB/Hz scale differs from the live dBFS display.

![Average power spectra and median frequencies](media/engine-spectrum.png)

| Signal | Strongest peak | Median power frequency | Power below 250 Hz |
| --- | ---: | ---: | ---: |
| Whole mower | 120 Hz | 192 Hz | 62.7% |
| Original exhaust | 360 Hz | 504 Hz | 13.8% |
| Revised exhaust | 192 Hz | 193 Hz | 66.7% |

The table uses Welch averages over one-second Hann windows with 75% overlap and 1 Hz bins, normalised over 15 Hz–20 kHz. Median power frequency divides that band’s energy in half. The revised exhaust has much more low-frequency energy. Its strongest peak still differs, and its high frequencies die away between pulses while the mower has sustained noise. The recording includes the blade, housing and surroundings. It cannot validate the calculated cylinder pressure or establish a correct exhaust timbre. The [reference script](../reference/mower_spectrum.py) regenerates the in-app overlay using the viewer’s FFT size.

## Try a change

- **Crank angle deg** sets the starting angle. The default 405° shows the crank during expansion. The angle continues increasing through successive revolutions.
- **Spark** gates the prescribed heat input. **Advance deg** sets ignition before compression top dead centre. **Heat J** controls energy per firing. Even with zero shaft load, motoring the valves costs pumping work.
- **Load milli Nm** sets an opposing shaft load in mN·m at 3,200 rpm. It varies with the square of angular speed. The default 800 mN·m absorbs energy from the shaft. Zero removes this load and lets the speed keep rising under power. A stalled live run stops at the last resolvable crank degree. The model cannot reverse or restart itself.
- **Initial rpm** sets speed at intake top dead centre. **Bore**, **stroke** and **clearance** set cylinder diameter, travel and nominal top gap in millimetres.

The default eight-cycle recording runs for about 281 ms of simulated time and finishes near 3,455 rpm. The first full cycle takes about 37.03 ms. To open the engine directly on macOS, run `open -n Forge.app --args "$PWD/ts/examples" engine.ts` from the repository root.

## What drives the motion

[Engine geometry](../ts/examples/engine.ts) supplies the piston, wrist pin and rod masses, flywheel dimensions and rotating mounts. [EngineCycle](../ts/src/EngineCycle.ts) solves an idealised single-cylinder air cycle at one-degree intervals. Exact slider-crank geometry determines chamber volume, piston travel and rod angle. Piston velocity is positive downwards. The status bar shows instantaneous gas torque, computed as the pressure difference across the piston times the volume derivative with respect to crank angle in radians.

The intake and exhaust connect to 1 bar absolute reservoirs. Incoming air is at 298.15 K. The gas uses a constant heat-capacity ratio of 1.4. Each step splits the volume change into two adiabatic intervals. Between them, the solver applies either prescribed heat release over 46° or valve mass and enthalpy exchange.

The displayed valve lift drives the flow area. The smaller of the curtain opening and the port area around the stem limits flow. The assumed discharge coefficient is 0.7. The flow direction follows the pressure difference, with [compressible mass flow](https://www1.grc.nasa.gov/beginners-guide-to-aeronautics/mass-flow-rate-equations/) limited by the sonic condition. The exhaust remains seated at 540° and opens progressively. Residual gas carries into the next intake. This removes the abrupt pressure reset that produced the original click.

Net gas work after atmospheric back pressure and shaft load changes the kinetic energy of the flywheel, piston and rod. Rod inertia assumes a uniform slender rod. The model omits bearing friction, the small rotating journals and crank web inertia. Poppet lift follows a prescribed timing curve. The nominal clearance volume ignores small intrusions and recesses. The CAD section is open for inspection while the cycle uses a complete cylinder. The calculation has no combustion chemistry, spatial flow, contact solve or stress analysis.

## Inspect the data

From `ts/`, after building the native addon, use Node.js to inspect the cycle and run the checks.

```sh
node --input-type=module - <<'JS'
import createEngineStudy from "./examples/engine.ts"
const engine = createEngineStudy()
engine.set({ crankAngleDeg: 0, heatJ: 24 })
const cycle = engine.cycle()
console.table(cycle.filter(s => s.angleDeg % 90 === 0),
  ["angleDeg", "ms", "pressureBar", "temperatureK", "rpm", "torqueNm", "shaftWorkJ"])
JS
node --test tests/engine_cycle.test.ts
```

`cycle()` requests one complete cycle and throws if it stalls. `live()` supplies a stateful iterator in Live mode. `recording()` returns the selected cycle count of time-stamped rigid transforms relative to the initial design. The tests check pin closure, adiabatic compression, gas and shaft energy, mesh agreement at independently rebuilt angles, and the geometry passed to export plugins.
