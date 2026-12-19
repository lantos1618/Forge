# Burst disk

Choose **File → Burst disk**. Choose **Live** or **Baked** at the top of the viewport.

- **Live** starts paused. Press **Space** to run or pause, or **→** to calculate one more interval. Live can continue past 1.6 ms. Drag the time ruler to review recent frames. The end button returns to the latest solution.
- **Baked** calculates the first 1.6 ms. Drag the time ruler or step with **←** and **→** to inspect the separated mesh. The chart jumps to the first sample at peak stress.

The fixed chamber overlay shows one absolute pressure. Hide the liner in the assembly tree to look inside. The arrow button shows the cover's velocity vectors, with a logarithmic scale for speed. The mesh colours show the current area-weighted nodal membrane stress relative to the illustrative yield stress. Red indicates yield or higher. The status reports the maximum element stress reached so far. Use **Fit All** to restore automatic framing after a manual camera move.

## Inspect the release

Open **ⓘ → State** and the waveform panel together. The thermometer shows the uniform chamber gas temperature in kelvin through the housing. The cover colours still represent stress. This study does not calculate the temperature of the aluminium.

### Listen at normal speed

Press **Space** with **ear 1×** and **3D mic** selected. Both start on for this study. Switch the ear off to hear the slower **Mix** with the picture. Click the circular **Reset** arrow immediately left of **Play** or press **R** to pause at the beginning. Live discards the run and keeps the current settings. Baked keeps the recording.

- **Live** waits for a short stretch of quiet before playing the collected sound. At 0.001× each millisecond of simulation takes at least a second to collect. **Buffering…** shows this wait. Pause, zoom or orbit and choose **3D mic → Replay sound at 1×** to hear the retained take from the new position.
- **Baked** plays immediately. The 1.6 ms run supplies 76 complete samples at 48 kHz. The audio filter settles for another 12 ms. Sound can arrive after the last pose. The ruler still ends at 1.6 ms.
- **Spectrum** and **Spectrogram** analyse the selected audio. While Live collects samples the panel shows the source. During 1× playback its cursor follows the sound. Hover over **3D mic** for the cell count, spacing and nominal travel time.

### What generates the sound

**3D camera mic** isolates the normalized [housing vibration](motion.md#how-housing-sound-is-calculated) and treats it as a virtual speaker at the deck centre. The [linear wave solver](runtime.md#camera-microphone) computes propagation through uniform air to the camera. The outlet flow estimate is excluded from this channel. The speaker approximates the vibrating structure. The propagation grid contains no CAD obstacles.

**Original monitor** follows the filtered change in simulated mass flow. **Chamber mic** uses the uniform pressure history. **Mix** combines the exterior estimate with housing vibration. **Room** adds a 300 ms reflection tail to that mix in a fixed listening space using the [image-source method](https://pubs.aip.org/asa/jasa/article/65/4/943/765693/Image-method-for-efficiently-simulating-small-room). Compare [Room](media/burst-room.wav), [Mix](media/burst-camera-1x.wav) and [Mix at 0.001×](media/burst-camera.wav) at a 200 mm listening distance.

The study prescribes heat in one uniform volume. It has no spatial combustion front, external shock field, tearing sound or impact audio. The room models the listening environment independently of the CAD geometry. Reflections add audible decay without adding data about the source. A frequency peak in the room mix can come from the room itself. Levels describe generated audio in dBFS and cannot establish physical sound pressure.

## Try a change

In **Live**, run past the first tear, then scrub back to **0.10 ms** and turn **Spark** off. Press **Space** to see how far the existing pressure and sheet motion carry the deformation. The edit [restores a checkpoint](runtime.md#branch-from-a-live-checkpoint) with the gas mass and energy, pulse phase, vertex velocities, plastic strain and cracks at that time. Once accepted it replaces later frames. To review the original motion, press **Play** without editing.

**Spark**, **Heat** and **Stress** are live inputs. Mesh, duration and thickness define the setup and require a fresh run. See [the model controls](../examples/06-burst-disk.ts).

| Control | Default | What it changes |
| --- | ---: | --- |
| Mesh | 384 | Choose 216, 384 or 864 triangles. A finer mesh costs more per step. |
| Stress | On | Toggle the stress colour field. |
| Spark (`spark`) | On | Off stops further heating. Energy already deposited remains in the system. |
| Heat (`heatJ`) | 350 J | Energy for a full pulse. A live edit scales only the remaining fraction. After the pulse ends, select an earlier frame to change the heat delivered. |
| Duration (`durationUs`) | 350 µs | Time over which the same energy enters the gas. Change it to compare loading rates. |
| Thickness (`thickness`) | 0.5 mm | Changes sheet mass, stretching and bending stiffness, and the cross-section resisting shear at the clamp. |

With the defaults, the first sampled tear occurs at 0.26 ms and the first rim shear at 0.32 ms. The highest sampled pressure is about 19.2 bar absolute. These are results from an illustrative model. The material and failure thresholds are uncalibrated, so the study cannot establish a physical burst pressure or a safe operating limit.

## What drives the shape

[Diaphragm.ts](../sdk/Diaphragm.ts) divides the circular span into 384 triangles on eight rings by default. The outer ring starts clamped. Differential pressure acts along each deformed triangle’s normal. The solver advances the vertices with lumped masses, in-plane elastic and plastic forces, and a bending moment computed from the local curvature.

- **Tearing** occurs when accumulated plastic strain under tensile loading reaches the material’s fracture strain. The in-plane model uses a plane-stress approximation with a von Mises yield surface and linear hardening.
- **Shearing** occurs at the clamp. The transverse reaction at a rim vertex divided by its supported arc length and sheet thickness gives a local shear stress. Reaching the shear strength releases that support.

When tension breaks a seam, the solver splits the local fan of triangles across the principal tension direction. It duplicates the shared vertex with its current position and velocity and partitions its mass by original area. All triangles remain in the mesh. The skins close separately around both sides of the new crack. Disconnected fragments keep their inertia and internal forces. They stop receiving chamber pressure once unsupported.

## How the gas responds

[BurstStudy.ts](../sdk/BurstStudy.ts) starts a cylindrical chamber at 1 bar absolute and 293.15 K. The spark adds a smooth, prescribed heat pulse. The model treats the gas as a single uniform volume with constant specific heats. It computes the pressure difference across the sheet, advances the sheet, and subtracts the signed pressure work from the gas energy. Recoil can return energy to the gas.

The solver sums the areas between opposing crack edges and between the released rim and its original support. The aperture starts at zero for coincident edges and is bounded by the disk area. Overlapping gaps can overestimate the open area. A compressible orifice model allows choked outflow and admits ambient air if chamber pressure falls below ambient. The gas and sheet exchange updates at most 2.5 µs apart. The sheet takes smaller internal steps based on its mesh, stiffness and density.

The calculation runs in TypeScript on the CPU. It omits combustion chemistry, spatial pressure waves, the external jet, and heat transfer to the sheet. Temperatures can exceed the useful range of the constant-property model. Large folds and overlapping fragments reduce the accuracy of the bending and opening estimates. Crack paths depend on mesh resolution. Fragments have no self-contact or air drag.

## Inspect the samples

Run this from the repository root with Node 24. The standalone solver uses metres, joules and seconds. Each frame includes `ms`, `pressureBar` and `temperatureK` for display.

```sh
node --input-type=module - <<'JS'
import { runBurst, burstHeat, burstDuration } from "./sdk/BurstStudy.ts"

const frames = runBurst({ thickness: 0.0005, heat: burstHeat, duration: burstDuration, rings: 8 })
const events = [
  frames[0],
  frames.find(f => f.torn > 0),
  frames.find(f => f.sheared > 0),
  frames.at(-1),
]
console.table(events.filter(Boolean), [
  "ms", "pressureBar", "torn", "sheared", "openingArea", "flow",
  "massResidual", "energyResidual",
])
JS
node --test tests/sdk/diaphragm.test.ts tests/sdk/burst.test.ts
```

`openingArea` is in m². Positive `flow` means net outward kg/s averaged over the preceding frame. `volume` is the signed volume swept by the cover and `chamberVolume` includes the original gas volume. The residuals check gas mass in kg and gas energy in J, including heat, pressure work and enthalpy crossing the opening.

Each `mesh` has interleaved XYZ vertices in metres, triangle indices, velocities in m/s, masses in kg, stress in Pa and one damage value per vertex. For a separate sheet study, construct `new Diaphragm({ radius, thickness })` and call `step(seconds, differentialPressurePa)`, `sample()` and `mesh()`. In Live mode the CAD model’s `live()` returns an iterator in `frames` that produces geometry on demand. Calling the model’s `frames()` directly runs the finite numerical study. Its `recording()` prepares the baked geometry for playback.
