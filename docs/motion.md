# Mechanism simulation in Forge

## Grab the lever

On macOS, [launch Forge](../README.md#inspect-the-model-on-macos) and choose **File → Lever**. Press **2** for a top view. Drag the orange grip clockwise toward the right. The pin takes up the initial 3 mm gap, pushes the carriage along its guide and compresses the spring. Release the mouse or press **Esc** to remove the hand force. Press **R** to reset the mechanism.

### Try three changes

1. **Raise the lever.** Set **Lever Lift** to **4 mm** and drag. The pin still overlaps the carriage by 1 mm in Z. At **6 mm** it passes 1 mm above the carriage. Press **1** to see the gap. Restore **Lever Lift** to **0 mm**.
2. **Move the carriage away.** With the other dimensions at their defaults, set **Clearance** to **36 mm** and drag again. The 52 mm pin reach and 42° clockwise limit give the pin about 34.8 mm of horizontal travel. The carriage stays still. Restore **Clearance** to **3 mm**.
3. **Stiffen the spring.** Select **Wire stress**. Drag the grip and watch the wire colour and peak stress change. Increase **Wire Diameter** from **0.7 mm** to **0.8 mm**. Compare the force at the same carriage travel. Try changing **Mean Diameter** or **Turns** separately.

To change material properties, open **Code** (⌘E) and use **Save As…** (⇧⌘S) to make a copy of [lever.ts](../ts/examples/lever.ts) in its folder. Find `springSteel` (⌘F), edit the properties and press **⌘S** to save and reload. If another editor changes the file, use **Revert…** to load its version or **Save As…** to keep your edits separately. Only run trusted TypeScript models.

### What the solver does

The [mechanism builder](../ts/src/Mechanism.ts) gives the [native solver](../cpp/src/mechanism.cpp) the resolved solids, material properties and joints. Each root is a rigid body with mass, centre of mass and inertia computed from the CAD model. You can drag any movable root. Forge pulls at the picked point with a bounded, damped force. The target moves in a plane parallel to the screen through that point. Orbit before grabbing to change the direction of the pull.

The lever rotates around Z and the carriage travels along X because of the joints in [lever.ts](../ts/examples/lever.ts). Remove a joint to free that body. A free body can move and turn in three dimensions. The solver discovers collisions between solids on different bodies, including the pin and the carriage. Lift the pin clear in Z and the parts can pass each other even when their top views overlap.

Jolt tests convex pieces made from the extrusions, including the material around holes and slots. Curves are faceted, so check small clearances carefully. The solver applies contact, friction, restitution, joint limits, damping and spring forces together. See the [API reference](../DSL.md#interactive-contact) for units and contact records.

**File → Enclosure** opens a separate recorded slide study. **Motion** calculates the slide’s reaction at the travel limit. The TypeScript study can pass the peak reaction into a static bar analysis.

## Choose a spring model

The lever uses a round wire compression spring with 10 turns, a 10 mm mean diameter measured at the wire centreline and 58 mm free length. **Spring Model** selects the calculation. Both options use the material and helix dimensions to derive stiffness. The following values use the [example material](../ts/examples/lever.ts) and **10 mm** of compression.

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

If you only know a slide's spring rate, use the `spring` option on `b.joint.slide`. For example, in [enclosure.ts](../ts/examples/enclosure.ts) changing `rate: u.NPerM(80)` to `rate: u.NPerM(160)` doubles the force at a given displacement from the unloaded coordinate. Here `freeLength: u.mm(30)` sets that coordinate. This ideal spring acts in both directions and has no wire or stress field. Adding one to a slide that already compresses a coil adds a second force.

## Bend the cantilever

Choose **File → Flexure**, press **2** and drag the orange pad up or down. Release it to watch the blade return. Select **Bend stress** to compare the estimated outer fibre stress along the blade. For a small transverse pull, the highest stress should be near the fixed clamp. The colour applies to each rigid segment, including the pad on the last segment.

In [flexure.ts](../ts/examples/flexure.ts), the blade extends along X. **Thickness** measures the bending section along Y and **Width** runs along Z. Try increasing thickness and repeating the pull. Doubling thickness multiplies the section’s bending stiffness by eight. Increase **Links** from 5 to 8 to compare the same blade with a finer approximation.

The blade consists of short rigid sections joined by elastic hinges. Each hinge represents the length between neighbouring section centres, with a half interval at the clamp. This estimates bending in one plane. It cannot resolve a continuous stress field around the clamp, the grip or individual cuts. The [tests](../ts/tests/flexure.test.ts) compare small deflections with cantilever theory and check the return after release.

## Drive a piston with air

Choose **File → Air piston**. Press **3** for a front view and **R** to repeat the stroke. **Playback** defaults to 0.02× to make the first few milliseconds visible. Choose 1× for wall-clock playback. Each change to a model parameter rebuilds the initial state.

**Pressure** shows the gas between the end cap and the piston. The chamber solver supplies one absolute pressure per chamber. Both views use the same colour scale in bar absolute. The marker follows the first chamber. The scale expands if a new peak exceeds its range.

- **3D** shows a translucent cylinder sized from the solved volume and bore. Press **1** to orbit from an isometric view. Greater viewing depth makes the gas more opaque.
- **Slice** shows the pressure colour without translucency. Move the slider to offset the longitudinal section across the bore. Click the offset in mm to centre it.
- **Off** hides the overlay. Switching views and moving the slice leave the simulation running. These views show the uniform chamber state and cannot reveal local jets or pressure waves.

The [cutaway cylinder](../ts/examples/pneumatic.ts) has a 24 mm bore, 28 mm initial gas length and 30 mm travel. The open side is for inspection. The solver assumes a full sealed bore, with a constant 1 bar absolute acting on the other side. Compare these two starting conditions.

| Charge, absolute | Initial net gas force | Settled travel | Settled gas force |
| --- | ---: | ---: | ---: |
| 1 bar | 0 N | 0 mm | 0 N |
| 2.5 bar | 67.86 N | 16.44 mm | 14.00 N |

The moving face increases volume by bore area times travel. During an adiabatic stroke the solver conserves `P V^γ`. It applies the net gas force to the two bodies, steps the slide, coil and contacts together, then updates the gas from the resulting travel. The piston can overshoot its equilibrium before damping brings it to rest. Wire stress can therefore peak before the final reading.

**File → Power stroke (heat input)** starts with equal pressures. Compare **0 J** with **4 J** over **20 ms**. [The model](../ts/examples/power-stroke.ts) supplies heat according to a smooth cumulative curve and accounts for work as the piston moves. Neither example has valves, leakage, fuel chemistry or spatially resolved flow. The energy pulse is prescribed, so this study cannot predict ignition or combustion rate.

## Vent the valve

To open the built viewer directly from the repository root on macOS, run

```sh
./Forge.app/Contents/MacOS/Forge "$PWD/ts/examples/qev.ts"
```

Choose **File → Quick exhaust valve** and press **3** for the front cutaway. The [editable model](../ts/examples/qev.ts) starts on supply at 3 bar absolute, with both chambers initially at 1 bar. Watch the ram rise. Press **V** once it stops. The pilot vents, the pressure difference pulls the shuttle away from its seat, and the working chamber discharges through the upright nozzle. Press **S** to refill without resetting the bodies. **R** restarts the experiment.

Choose **Pressure → 3D** for the gas volumes and blue streaks of discharged air. **Slice** shows the gas along a movable section and filters the jet to a thin slab. Hover over the pressure readout to see cumulative mass and normal impulse. The two peak rates are in pilot, main order. **Playback** starts at 0.02×. Try 0.005× to watch the first few milliseconds. Changing a model control rebuilds the experiment.

| Target | What to watch |
| --- | --- |
| Paper | A 0.728 g sheet rests 12 mm above the nozzle. It lifts, hits the upper rails and falls back. There is no joint on the sheet. |
| Side | The same sheet sits 32 mm to the side. Air passes it without lifting it. |
| None | Remove the stand and sheet to inspect the unobstructed jet. |
| Free | Remove the upper rails. The sheet can leave the camera view. Reset with **R**. |
| Leaf | The pulse rotates the blade and loads the short stem. Check its bending stress and watch it spring back. |

In a reference run after 80 ms of filling, the sheet rose about 19.6 mm in the first 4 ms of venting. The main exhaust peaked near 16.6 g/s and the pilot near 3.85 g/s. These are simulated values for this fixture. The [regression tests](../ts/tests/jet.test.ts) check sheet motion, misses, free flight, stem recovery and the mass balance.

### What is resolved

The [valve solver](../cpp/include/cad/qev.hpp) tracks mass, temperature, pressure and piston work in two well-mixed volumes. The annulus and connecting passage share the cylinder pressure. A pressure-driven spring approximation sets the one-way lip gap. Actual shuttle lift and the 10 mm bore set the main exhaust area. The cutaway shows a 12 mm pad. The pilot supply and vent are ideal boundaries with 3.175 mm ports. The ports use compressible orifice flow with a discharge coefficient and a sonic limit on mass flux. [NASA Glenn explains choked mass flow](https://www.grc.nasa.gov/www/k-12/airplane/mflchk.html) and [isentropic expansion](https://www.grc.nasa.gov/www/k-12/airplane/isentrop.html).

The [external jet](../cpp/src/jet.hpp) turns outward mass from the main exhaust into moving parcels. Ideal expansion to ambient supplies their kinetic energy. Their first collision with any solid transfers normal momentum at the hit point. The same calculation can lift a freely placed object or turn one about a hinge. The mounting absorbs nozzle recoil. Add a movable solid to the root assembly in `experiment()` to try another target. Leave it out of `Mate.fix` and give it a support or gravity will pull it down.

The jet uses a prescribed spread and a 100 mm range in this model. Escaped mass includes parcels leaving the domain, very slow discharge and overflow of the packet budget. Hit, escaped and airborne masses sum to emitted mass. The pilot vent goes directly to atmosphere. There is no ambient flow grid, entrainment, turbulence, rebound flow or pressure feedback from a blocked nozzle. The sheet and leaf blade are rigid. The stem uses a single elastic hinge with illustrative material properties. This model cannot predict paper flutter or plant damage.

## Reactive wave benchmark

**File → Reactive wave benchmark…** opens a separate one-dimensional calculation. All quantities are dimensionless. Scrub through pressure and reacted fraction with the slider, toggle playback with Space and step with the arrow keys. Change **Reaction** or **Cells** to compare the same instant.

The [native solver](../cpp/include/cad/wave.hpp) starts with a moving front using the non-stiff test in [Roussel and Schneider, §4.1.1](https://arxiv.org/pdf/1502.05235#page=14). It integrates reactive Euler transport on a uniform finite-volume grid with limited reconstruction, HLLC fluxes and split reaction steps. The dashed line follows the leading half-height crossing in the calculated pressure field. Turning off the reaction preserves the initial fields and transports the existing reacted fraction without further conversion.

The [regression test](../cpp/tests/wave_test.cpp) checks mass and energy balances including fluxes across the open ends. At dimensionless time 2.2 the nominal unit-speed front is at x = 0.2. Peak pressure below is the mean of frame maxima over the second half of the run.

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

The [streaming protocol](../ts/AGENTS_API.md) already supports independent design trials and motion traces. These jobs run in parallel. Within one design, parts that exchange forces must advance on a consistent simulation clock.

## References

For the spatial compliance approach, see [Ding and Selig, On the Compliance of Coiled Springs](https://researchportal.lsbu.ac.uk/en/publications/on-the-compliance-of-coiled-springs-3/). Forge uses a numerical integration of the wire compliance and reduces the response to axial loading between the seats.

For the wave initial data and comparison state, see [Roussel and Schneider, Adaptive multiresolution computations applied to detonations](https://arxiv.org/pdf/1502.05235#page=14).

Fusion exposes joint freedoms and lets users select pairs for contact analysis. [Joint types](https://help.autodesk.com/cloudhelp/ENU/Fusion-Assemble/files/GUID-8818AE31-958A-4A59-989B-9875A174C67A.htm) · [Contact sets](https://help.autodesk.com/cloudhelp/ENU/Fusion-Assemble/files/ASM-CONTACT-SETS.htm)

SOLIDWORKS Motion Analysis combines mechanical loads with mates and can pass computed loads to a structural study. [Motion Analysis overview](https://help.solidworks.com/2025/English/SolidWorks/motionstudies/c_Motion_Analysis.htm?id=e2c1da7540224ebf8e5b22d77f343e61)
