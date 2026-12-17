# Mechanism simulation in Forge

## Grab the lever

On macOS, [launch Forge](../README.md#inspect-the-model-on-macos) and choose **File → Lever**. Press **2** for a top view. Drag the orange grip clockwise toward the right. The pin takes up the initial 3 mm gap, pushes the carriage along its guide and compresses the spring. Release the mouse or press **Esc** to remove the hand force. Press **R** to reset the mechanism.

### Try three changes

1. **Raise the lever.** Set `leverLift` to **4 mm** and drag. The pin still overlaps the carriage by 1 mm in Z. At **6 mm** it passes 1 mm above the carriage. Press **1** to see the gap. Restore `leverLift` to **0 mm**.
2. **Move the carriage away.** With the other dimensions at their defaults, set `clearance` to **36 mm** and drag again. The 52 mm pin reach and 42° clockwise limit give the pin about 34.8 mm of horizontal travel. The carriage stays still. Restore `clearance` to **3 mm**.
3. **Double the spring rate.** Open **Code** (⌘E) and use **Save As…** (⇧⌘S) to make a copy of [lever.ts](../ts/examples/lever.ts) in its folder. Find `returnRate` (⌘F), change `u.NPerM(220)` to `u.NPerM(440)` and press **⌘S** to save and reload. At 10 mm of travel the spring now pushes back with 4.4 N, up from 2.2 N.

If another editor changes the file, use **Revert…** to load its version or **Save As…** to keep your edits separately. Only run trusted TypeScript models.

### What the solver does

The [mechanism builder](../ts/src/Mechanism.ts) gives the [native solver](../cpp/src/mechanism.cpp) the resolved solids, material properties and joints. Each root is a rigid body with mass, centre of mass and inertia computed from the CAD model. You can drag any movable root. Forge pulls at the picked point with a bounded, damped force. The target moves in a plane parallel to the screen through that point. Orbit before grabbing to change the direction of the pull.

The lever rotates around Z and the carriage travels along X because of the joints in [lever.ts](../ts/examples/lever.ts). Remove a joint to free that body. A free body can move and turn in three dimensions. The solver discovers collisions between solids on different bodies, including the pin and the carriage. Lift the pin clear in Z and the parts can pass each other even when their top views overlap.

Jolt tests convex pieces made from the extrusions, including the material around holes and slots. Curves are faceted, so check small clearances carefully. The solver applies contact, friction, restitution, joint limits, damping and the linear spring together. The visible coil follows its attachment points. Individual wire turns and stresses are outside this rigid-body model. See the [API reference](../DSL.md#interactive-contact) for units and contact records.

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
5. **Multiphysics.** Couple pressure to the moving surface and feed the volume change back to the fluid. Couple thermal expansion and compliant contact only after each subsystem has its own balance and convergence checks.

### What an agent should be able to prove

Give a candidate a repeatable set of inputs and check measurable outcomes. For the lever, record minimum clearance, first contact time, peak handle torque, carriage stroke, return error and energy change. Verify that removing the lever removes its driving force. Change the friction and halve the timestep, then compare the results. Reject failed or unconverged runs before ranking candidates by mass or cost.

The [streaming protocol](../ts/AGENTS_API.md) already supports independent design trials and motion traces. These jobs run in parallel. Within one design, parts that exchange forces must advance on a consistent simulation clock.

## References

Fusion exposes joint freedoms and lets users select pairs for contact analysis. [Joint types](https://help.autodesk.com/cloudhelp/ENU/Fusion-Assemble/files/GUID-8818AE31-958A-4A59-989B-9875A174C67A.htm) · [Contact sets](https://help.autodesk.com/cloudhelp/ENU/Fusion-Assemble/files/ASM-CONTACT-SETS.htm)

SOLIDWORKS Motion Analysis combines mechanical loads with mates and can pass computed loads to a structural study. [Motion Analysis overview](https://help.solidworks.com/2025/English/SolidWorks/motionstudies/c_Motion_Analysis.htm?id=e2c1da7540224ebf8e5b22d77f343e61)
