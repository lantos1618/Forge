# Collect the valve exhaust

In Forge, choose **File → Quick exhaust valve**. Set **Exhaust** to **Open receiver** and leave **Supply Bar Abs** at **3**. Wait for the ram to rise, then press **V** to vent the pilot. Watch **Outlet** and the cylinder pressure. Repeat with **Closed receiver**. Changing the fixture starts a fresh run.

The open cup lets air escape over its rim. Adding a lid traps the discharge, raising the pressure at the nozzle and slowing the cylinder's discharge. The pilot has its own atmospheric vent, so it can still empty.

- Press **3** and choose **Pressure → Slice**. In **Assembly**, expand **housing → receiver** and hide **shell** with the eye icon to see the gas inside. Visibility leaves the physical wall in place. Choose **Open receiver** to remove the lid physically.
- Choose **Sheet and gate** to restore the original experiment. **Gate X**, **Sheet X** and **Sheet Lift** apply only to that fixture.
- Drag the sidebar divider to adjust its width. Double-click the divider to return to the default width. Long choices wrap into rows.

## Compare the inside and outside

Choose **Closed receiver**. Select **Point mic (mm)** and enter **X 0, Y 0, Z 49** inside the cup. Choose **Capture**, press **R**, wait for the stroke and press **V**. Choose **Finish** to replay. Compare **Camera**, **Pilot mic**, **Cylinder mic** and the fixed probe on the same capture.

The camera estimates the main discharge from mean pressure changes on the top and sides of the exterior grid. A sealed cup can hold pressure without exciting that boundary. The camera also mixes the pilot vent with [housing vibration](motion.md#how-housing-sound-is-calculated) from the pilot and cylinder. Closing the receiver can leave both sources audible. Each chamber mic follows its own gas volume. The point probe reads published grid snapshots, so the air signal can miss fluctuations between frames. The 48 kHz audio output does not increase solver resolution.

## Check gravity and temperature

Select **Sheet and gate**, set **Supply Bar Abs** to **1** and set **Sheet Lift** to **10 mm**. This starts the sheet above the rails so you can see it drop without a jet. **Sheet Lift** sets an initial position and starts a fresh run. At zero lift the rails support the sheet. The [model](../ts/examples/qev.ts) sets world gravity with `Axis.NegZ.scale(u.mPerS2(9.80665))`. The clock shows simulated time.

Choose **Thermal** and **3D** or **Slice** to see gas temperatures. The pilot and cylinder have separate uniform temperatures. **Air ΔT** shows the departure from ambient temperature in each exterior fluid cell, calculated from the solved pressure and density. The display does not calculate heat conduction through the sheet or housing.

## Compare equal intervals in the API

After [building the addon](../README.md#run-the-example), run this from `ts/` with Node 24. Each trial has 24 ms on supply and 2 ms on vent. The two **Air Cell Size** choices are 3 mm and 2 mm, in that order.

```sh
FORGE_AIR_BACKEND=cpu node --input-type=module <<'JS'
import createQev, { Exhaust, Resolution, exhaustTop } from "./examples/qev.ts"
import { airCell, u } from "./src/index.ts"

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

Edit `withReceiver` in [qev.ts](../ts/examples/qev.ts). The base sits on the nozzle rim, with a 10 mm through-hole feeding a 22 mm diameter, 24 mm deep cavity. The base, shell and optional lid belong to the fixed housing. To try a vent hole, cut a circle from the lid profile before extruding it. Keep all walls within the air grid and check both cell sizes. A small hole can disappear on a coarse grid.

The [solver](motion.md#what-is-resolved) resolves ideal gas flow in 3D near the outlet, including inside the cup. The pilot and working cylinder each have a single chamber pressure. The walls are rigid and the model omits seal leakage and material failure. The [receiver tests](../ts/tests/receiver.test.ts) check the pressure response and mass balance.
