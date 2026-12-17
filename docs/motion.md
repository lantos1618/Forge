# Mechanism simulation in Forge

## Grab the lever

On macOS, [launch Forge](../README.md#inspect-the-model-on-macos) and choose **File → Lever**. Press **2** for a top view. Drag the orange grip clockwise toward the right. The pin takes up the initial 3 mm gap, pushes the carriage along its guide and compresses the spring. Release the mouse or press **Esc** to remove the hand force. Press **R** to reset the mechanism.

### Try two changes

1. **Make the pin miss.** With the other dimensions at their defaults, set `clearance` to **36 mm** and drag again. The 52 mm pin reach and 42° clockwise limit give the pin about 34.8 mm of horizontal travel. The carriage stays still. Restore `clearance` to **3 mm**.
2. **Double the spring rate.** Open **Code** (⌘E) and use **Save As…** (⇧⌘S) to make a copy of [lever.ts](../ts/examples/lever.ts) in its folder. Find `returnRate` (⌘F), change `u.NPerM(220)` to `u.NPerM(440)` and press **⌘S** to save and reload. At 10 mm of travel the spring now pushes back with 4.4 N, up from 2.2 N.

If another editor changes the file, use **Revert…** to load its version or **Save As…** to keep your edits separately. Only run trusted TypeScript models.

### What the solver does

The [mechanism builder](../ts/src/Mechanism.ts) derives mass and pivot inertia from the solids and their materials. The [native solver](../cpp/src/mechanism.cpp) applies a bounded, damped force at the grab point. It advances the lever angle and carriage travel together, accounting for joint limits, friction, damping and the return spring. The pin can push the carriage only while touching it.

Motion is planar. The hinge rotates around Z and the carriage slides along X. Contact covers the declared round pin and rectangular carriage where their depths overlap. Other mesh pairs have no collision response. The visible coil follows the linear spring’s compression. Its wire stress and individual turns are outside this model.

**File → Enclosure** opens a separate recorded slide study. **Motion** calculates the slide’s reaction at the travel limit. The TypeScript study can pass the peak reaction into a static bar analysis.

## Future work

The table outlines broader interaction types and measurements under consideration.

| Interaction | What the solver needs | What to inspect |
| --- | --- | --- |
| Ground or weld | Rigid bodies and local attachment frames | Remaining degrees of freedom, reaction load |
| Hinge or slider | Axis, origin and allowed range | Angle or distance, speed, limit reactions |
| Pin in slot, cylindrical or ball joint | Allowed translations and rotations | Joint travel and play |
| Spring, damper or bushing | Two anchors, rest state, stiffness and damping | Preload, displacement, dissipated energy |
| Drive or external load | Force at a point, torque, gravity or a motor curve | Torque, speed, power and stall |
| Contact | Selected body pairs, collision shapes and material pair properties | Clearance, normal impulse, slip and rebound |
| Transmission | Gear ratio, screw lead, rack pitch or cable length | Direction, mechanical advantage and backlash |
| Trigger | Threshold, crossing direction, hysteresis and action | Event time and the state before and after |
| Structural study | Loaded faces, supports, material and load history | Deflection, stress distribution and convergence |

Future motor studies should distinguish prescribed motion from a torque-limited drive. A prescribed trajectory can tell you how much torque a motor would need. A torque-limited motor can stall.

### Implementation order

1. **Coupled rigid bodies.** Represent each frame in body-local coordinates. Compute mass, centre of mass and inertia from material and geometry. Resolve multiple hinges, sliders and welds together, including closed loops. Report redundant and conflicting constraints by assembly path.
2. **Contact and loads.** Use broad-phase bounds and detailed shape tests, with continuous checks for fast parts. Couple normal contact, material friction, restitution and spring forces into the same step. Distinguish joint travel limits from collisions. A limit alone should never report a hit on a nearby solid.
3. **Interaction and evidence.** Add force arrows, joint limit overlays, clearance checks and an event timeline. Report both sides of an interaction, including equal and opposite impulses. For sharp impacts, compare impulse under timestep refinement before trusting a peak force.
4. **Reusable mechanisms.** Compose motors, transmissions, cams, latches, linkages and actuators from the primitives. Keep measurement, export and scoring tools pluggable. A plugin that exchanges loads within a step needs an explicit solver interface beyond the current snapshot tools.
5. **Multiphysics.** Couple pressure to the moving surface and feed the volume change back to the fluid. Couple thermal expansion and compliant contact only after each subsystem has its own balance and convergence checks.

### What an agent should be able to prove

Give a candidate a repeatable set of inputs and check measurable outcomes. For the lever, record minimum clearance, first contact time, peak handle torque, carriage stroke, return error and energy change. Verify that removing the lever removes its driving force. Change the friction and halve the timestep, then compare the results. Reject failed or unconverged runs before ranking candidates by mass or cost.

The [streaming protocol](../ts/AGENTS_API.md) already supports independent design trials and motion traces. These jobs run in parallel. Within one design, parts that exchange forces must advance on a consistent simulation clock.

## References

Fusion exposes joint freedoms and lets users select pairs for contact analysis. [Joint types](https://help.autodesk.com/cloudhelp/ENU/Fusion-Assemble/files/GUID-8818AE31-958A-4A59-989B-9875A174C67A.htm) · [Contact sets](https://help.autodesk.com/cloudhelp/ENU/Fusion-Assemble/files/ASM-CONTACT-SETS.htm)

SOLIDWORKS Motion Analysis combines mechanical loads with mates and can pass computed loads to a structural study. [Motion Analysis overview](https://help.solidworks.com/2025/English/SolidWorks/motionstudies/c_Motion_Analysis.htm?id=e2c1da7540224ebf8e5b22d77f343e61)
