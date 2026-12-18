# Collect the valve exhaust

In Forge, choose **File → Quick exhaust valve**. Set **Exhaust** to **Open receiver** and leave **Supply Bar Abs** at **3**. Wait for the ram to rise, then press **V** to vent the pilot. Watch **Outlet** and the cylinder pressure. Repeat with **Closed receiver**. Changing the fixture starts a fresh run.

The open cup lets air escape over its rim. Adding a lid traps the discharge, raising the pressure at the nozzle and slowing the cylinder's discharge. The pilot has its own atmospheric vent, so it can still empty.

- Press **3** and choose **Pressure → Slice**. In **Assembly**, expand **housing → receiver** and hide **shell** with the eye icon to see the gas inside. Visibility leaves the physical wall in place. Choose **Open receiver** to remove the lid physically.
- Choose **Sheet and gate** to restore the original experiment. **Gate X** and **Sheet X** apply only to that fixture.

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
