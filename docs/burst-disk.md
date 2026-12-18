# Burst disk

Choose **File → Burst disk**. Switch modes on the bottom bar or under **Parameters → Run mode**. Changing inputs starts a new run.

- **Live** starts paused. Press **Space** to run or pause, or **→** to calculate one more interval. Live can continue past 1.6 ms.
- **Baked** calculates the first 1.6 ms. Drag the slider or step with **←** and **→** to inspect the separated mesh. The chart jumps to the first sample at peak stress.

The fixed chamber overlay shows one absolute pressure. Hide the liner in the assembly tree to look inside. The arrow button shows the cover's velocity vectors, with a logarithmic scale for speed. The mesh colours show the current area-weighted nodal membrane stress relative to the illustrative yield stress. Red indicates yield or higher. The status reports the maximum element stress reached so far. Use **Fit All** to restore automatic framing after a manual camera move.

## Try a change

The [example controls](../ts/examples/burst-disk.ts) set the inputs for each run.

| Control | Default | What it changes |
| --- | ---: | --- |
| Mesh | 384 | Choose 216, 384 or 864 triangles. A finer mesh costs more per step. |
| Stress | On | Toggle the stress colour field. |
| Spark (`spark`) | On | Off sets the heat input to zero. The chamber and sheet stay at rest. |
| Heat (`heatJ`) | 350 J | Total energy added to the gas. Try 100 J to see permanent deformation with the cover still sealed. |
| Duration (`durationUs`) | 350 µs | Time over which the same energy enters the gas. Change it to compare loading rates. |
| Thickness (`thickness`) | 0.5 mm | Changes sheet mass, stretching and bending stiffness, and the cross-section resisting shear at the clamp. |

With the defaults, the first sampled tear occurs at 0.26 ms and the first rim shear at 0.32 ms. The highest sampled pressure is about 19.2 bar absolute. These are results from an illustrative model. The material and failure thresholds are uncalibrated, so the study cannot establish a physical burst pressure or a safe operating limit.

## What drives the shape

[Diaphragm.ts](../ts/src/Diaphragm.ts) divides the circular span into 384 triangles on eight rings by default. The outer ring starts clamped. Differential pressure acts along each deformed triangle’s normal. The solver advances the vertices with lumped masses, in-plane elastic and plastic forces, and a bending moment computed from the local curvature.

- **Tearing** occurs when accumulated plastic strain under tensile loading reaches the material’s fracture strain. The in-plane model uses a plane-stress approximation with a von Mises yield surface and linear hardening.
- **Shearing** occurs at the clamp. The transverse reaction at a rim vertex divided by its supported arc length and sheet thickness gives a local shear stress. Reaching the shear strength releases that support.

When tension breaks a seam, the solver splits the local fan of triangles across the principal tension direction. It duplicates the shared vertex with its current position and velocity and partitions its mass by original area. All triangles remain in the mesh. The skins close separately around both sides of the new crack. Disconnected fragments keep their inertia and internal forces. They stop receiving chamber pressure once unsupported.

## How the gas responds

[BurstStudy.ts](../ts/src/BurstStudy.ts) starts a cylindrical chamber at 1 bar absolute and 293.15 K. The spark adds a smooth, prescribed heat pulse. The model treats the gas as a single uniform volume with constant specific heats. It computes the pressure difference across the sheet, advances the sheet, and subtracts the signed pressure work from the gas energy. Recoil can return energy to the gas.

The solver sums the areas between opposing crack edges and between the released rim and its original support. The aperture starts at zero for coincident edges and is bounded by the disk area. Overlapping gaps can overestimate the open area. A compressible orifice model allows choked outflow and admits ambient air if chamber pressure falls below ambient. The gas and sheet exchange updates at most 2.5 µs apart. The sheet takes smaller internal steps based on its mesh, stiffness and density.

The calculation runs in TypeScript on the CPU. It omits combustion chemistry, spatial pressure waves, the external jet, and heat transfer to the sheet. Temperatures can exceed the useful range of the constant-property model. Large folds and overlapping fragments reduce the accuracy of the bending and opening estimates. Crack paths depend on mesh resolution. Fragments have no self-contact or air drag.

## Inspect the samples

Run this from `ts/` with Node 24. The standalone solver uses metres, joules and seconds. Each frame includes `ms`, `pressureBar` and `temperatureK` for display.

```sh
node --input-type=module - <<'JS'
import { runBurst, burstHeat, burstDuration } from "./src/BurstStudy.ts"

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
node --test tests/diaphragm.test.ts tests/burst.test.ts
```

`openingArea` is in m². Positive `flow` means net outward kg/s averaged over the preceding frame. `volume` is the signed volume swept by the cover and `chamberVolume` includes the original gas volume. The residuals check gas mass in kg and gas energy in J, including heat, pressure work and enthalpy crossing the opening.

Each `mesh` has interleaved XYZ vertices in metres, triangle indices, velocities in m/s, masses in kg, stress in Pa and one damage value per vertex. For a separate sheet study, construct `new Diaphragm({ radius, thickness })` and call `step(seconds, differentialPressurePa)`, `sample()` and `mesh()`. In Live mode the CAD model’s `live()` returns an iterator in `frames` that produces geometry on demand. Calling the model’s `frames()` directly runs the finite numerical study. Its `recording()` prepares the baked geometry for playback.
