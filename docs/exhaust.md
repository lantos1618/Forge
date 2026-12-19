# Collect the valve exhaust

In Forge, choose **File → Quick exhaust valve**. Set **Exhaust** to **Open receiver** and leave **Supply Bar Abs** at **3**. Wait for the ram to rise, then press **V** to vent the pilot. Watch **Outlet** and the cylinder pressure. Repeat with **Closed receiver**. Changing the fixture starts a fresh run.

The open cup lets air escape over its rim. Adding a lid traps the discharge, raising the pressure at the nozzle and slowing the cylinder's discharge. The pilot has its own atmospheric vent, so it can still empty.

- Press **3** and choose **Pressure → Slice**. In **Assembly**, expand **housing → receiver** and hide **shell** with the eye icon to see the gas inside. Visibility leaves the physical wall in place. Choose **Open receiver** to remove the lid physically.
- Choose **Sheet and gate** to restore the original experiment. **Gate X**, **Sheet X** and **Sheet Lift** apply only to that fixture.
- Drag the sidebar divider to adjust its width. Double-click the divider to return to the default width. Long choices wrap into rows.

## Compare the inside and outside

Choose **Closed receiver**. Select **Point mic (mm)** and enter **X 0, Y 0, Z 49** inside the cup. Choose **Capture**, press **R**, start playback, wait for the stroke and press **V**. Choose **Finish** to replay. Compare **Camera**, **Pilot mic**, **Cylinder mic** and the fixed probe on the same capture.

The orthographic **Camera** mic sits one visible viewport height in front of the view target. Pan and zoom towards the receiver to move the mic into the air grid. Hover over the reading for its world coordinates in millimetres. The label tells you which signal is playing.

- **3D air cell** samples the pressure in the fluid cell at the camera. The monitor removes steady pressure for listening. It applies no additional distance gain, vent estimate or housing sound. A fixed point mic in the same cell hears the same signal.
- **Solid cell · silent** means the mic is inside a solid. It stays there instead of snapping through the wall to nearby gas.
- **Grid edge + pilot + housing** combines the mean gauge pressure on the open sides and top of the air grid with a separate pilot vent estimate and [housing vibration](motion.md#how-housing-sound-is-calculated). The pilot vents directly to atmosphere and the housing vibrates even with the receiver sealed. Outside the grid, Forge estimates the signal at the camera using distance attenuation. The grid stops short of the listener, so this mix cannot predict a local shock waveform or absolute sound level.

In **Live**, the mic follows the camera. Cell probes use published air snapshots, including when you move to a different cell in **Baked** or history. They can miss changes between frames. The grid-edge signal and chamber pressures also use readings from completed mechanical substeps or coupled Metal batches between frames. The 48 kHz audio rate describes playback. It does not increase solver resolution.

## Replay a release

1. In **Live → Gas & pilot**, select **Camera** and zoom out until the label reads **Grid edge + pilot + housing**. Leave **ear 1×** on to hear the original pitch at any motion speed.
2. Press **S** to supply the valve. Once the ram rises, press **V**. Live playback groups samples into 26 ms of simulated time starting at the vent switch. Slow simulations can take longer to fill each packet.
3. Choose **Replay 1×** to hear the solved portion of the latest vent, up to 500 ms. **Hall 1×** plays the same samples with reflections from an illustrative 13.1 × 9.9 × 5.5 m room and a 1.4 s tail. This room affects only the replay. Use the waveform button to inspect either version.

The preview works while live sound is muted. A new vent replaces it. Resetting or switching microphones clears it. For a longer take or to compare listening positions, use **Capture**.

The [exterior monitor](../engine/acoustics/ExteriorMicrophone.hpp) estimates the separate pilot contribution from the rate of change of its mass flow, smooths it and mixes in the grid-edge signal. Fixed compression and a 48 Hz high-pass filter reduce low-frequency offsets before the housing mix. A quieter vent keeps its lower level.

## Check gravity and temperature

Select **Sheet and gate**, set **Supply Bar Abs** to **1** and set **Sheet Lift** to **10 mm**. This starts the sheet above the rails so you can see it drop without a jet. **Sheet Lift** sets an initial position and starts a fresh run. At zero lift the rails support the sheet. The [model](../examples/07-qev.ts) sets world gravity with `Axis.NegZ.scale(u.mPerS2(9.80665))`. The clock shows simulated time.

Choose **Thermal** and **3D** or **Slice** to see gas temperatures. The pilot and cylinder have separate uniform temperatures. **Air ΔT** shows the departure from ambient temperature in each exterior fluid cell, calculated from the solved pressure and density. The display does not calculate heat conduction through the sheet or housing.

## Compare equal intervals in the API

After [building the addon](../README.md#run-the-example), run this from the repository root with Node 24. Each trial has 24 ms on supply and 2 ms on vent. The two **Air Cell Size** choices are 3 mm and 2 mm, in that order.

```sh
FORGE_AIR_BACKEND=cpu node --input-type=module <<'JS'
import createQev, { Exhaust, Resolution, exhaustTop } from "./examples/07-qev.ts"
import { airCell, u } from "./sdk/index.ts"

const valve = createQev()
const cupMiddle = u.mm(exhaustTop + 18)
for (const airCellSize of [0, 1]) {
  for (const exhaust of [Exhaust.openReceiver, Exhaust.closedReceiver]) {
    valve.set({ exhaust, airCellSize, resolution: Resolution.uniform, supplyBarAbs: 3 })
    const sim = valve.mechanism
    sim.step(u.ms(24))
    sim.setSupply(false)
    const { joints, air } = sim.step(u.ms(2))
    const { width, spacing, first } = air.grid
    const mid = Math.floor(width / 2)
    const z = Math.round((cupMiddle - first[2]) / spacing)
    console.log(valve.controls.exhaust.options[exhaust], {
      cellMm: spacing / u.mm(1),
      outletBar: air.outletPressure / u.bar(1),
      cupBar: airCell(air, mid, mid, z).pressure / u.bar(1),
      cylinderBar: joints.cylinder.pressure / u.bar(1),
      retainedMg: (air.mass - air.initialMass) / u.mg(1),
      escapedMg: air.boundaryMass / u.mg(1),
    })
  }
}
JS
```

These are sample CPU results in bar absolute and milligrams. **Retained** measures the mass increase across the whole air grid, including the nozzle and the air around the cup. **Escaped** measures net mass leaving the outer grid boundary. Their sum should match `air.portMass`, the net mass transferred through the valve.

| Cell | Receiver | Outlet | Cup centre | Cylinder | Retained | Escaped |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 3 mm | Open | 1.24 | 1.02 | 1.34 | 0.33 | 14.07 |
| 3 mm | Closed | 1.98 | 1.96 | 1.98 | 7.81 | 0.00 |
| 2 mm | Open | 1.20 | 1.02 | 1.30 | 0.12 | 14.75 |
| 2 mm | Closed | 2.00 | 1.99 | 2.00 | 7.61 | 0.00 |

## Change the cup

Edit `withReceiver` in [07-qev.ts](../examples/07-qev.ts). The base sits on the nozzle rim, with a 10 mm through-hole feeding a 22 mm diameter, 24 mm deep cavity. The base, shell and optional lid belong to the fixed housing. To try a vent hole, cut a circle from the lid profile before extruding it. Keep all walls within the air grid and check both cell sizes. A small hole can disappear on a coarse grid.

The [solver](motion.md#what-is-resolved) resolves ideal gas flow in 3D near the outlet, including inside the cup. The pilot and working cylinder each have a single chamber pressure. The walls are rigid and the model omits seal leakage and material failure. The [receiver tests](../tests/sdk/receiver.test.ts) check the pressure response and mass balance.
