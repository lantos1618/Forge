# Mechanism simulation in Forge

**Design proposal.** Forge currently resolves rigid assemblies and simulates a single slide on a fixed guide. It can record the slide’s motion, calculate its reaction forces and pass the peak load into a static bar study. The additional interactions below are proposed work.

## The first mechanism worth building

Drag a lever until its tip meets a carriage. The carriage should start moving at contact, compress a spring, then return when released. Move the lever's pivot and repeat. A longer handle changes the torque for the same hand force. Moving the carriage out of reach should prevent the lever from driving it.

This one test exercises geometry, mass, rotation, translation, contact, friction and force transfer. No component needs to know that it belongs to a lever mechanism.

## What a designer controls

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

Keep **dragging**, **prescribed motion** and **force-driven motion** distinct. Dragging probes the legal range. A prescribed trajectory can answer how much torque a motor would need. A torque-limited motor can stall. Always identify which mode produced a result.

## Implementation order

1. **Coupled rigid bodies.** Represent each frame in body-local coordinates. Compute mass, centre of mass and inertia from material and geometry. Resolve multiple hinges, sliders and welds together, including closed loops. Report redundant and conflicting constraints by assembly path.
2. **Contact and loads.** Use broad-phase bounds and detailed shape tests, with continuous checks for fast parts. Couple normal contact, material friction, restitution and spring forces into the same step. Distinguish joint travel limits from collisions. A limit alone should never report a hit on a nearby solid.
3. **Interaction and evidence.** Add a drag handle, force arrows, joint limits, clearance checks and an event timeline. Report both sides of an interaction, including equal and opposite impulses. For sharp impacts, compare impulse under timestep refinement before trusting a peak force.
4. **Reusable mechanisms.** Compose motors, transmissions, cams, latches, linkages and actuators from the primitives. Keep measurement, export and scoring tools pluggable. A plugin that exchanges loads within a step needs an explicit solver interface beyond the current snapshot tools.
5. **Multiphysics.** Couple pressure to the moving surface and feed the volume change back to the fluid. Couple thermal expansion and compliant contact only after each subsystem has its own balance and convergence checks.

## What an agent should be able to prove

Give a candidate a repeatable set of inputs and check measurable outcomes. For the lever, record minimum clearance, first contact time, peak handle torque, carriage stroke, return error and energy change. Verify that removing the lever removes its driving force. Change the friction and halve the timestep, then compare the results. Reject failed or unconverged runs before ranking candidates by mass or cost.

The [streaming protocol](../ts/AGENTS_API.md) already supports independent design trials and motion traces. These jobs run in parallel. Within one design, parts that exchange forces must advance on a consistent simulation clock.

## References

Fusion exposes joint freedoms and lets users select pairs for contact analysis. [Joint types](https://help.autodesk.com/cloudhelp/ENU/Fusion-Assemble/files/GUID-8818AE31-958A-4A59-989B-9875A174C67A.htm) · [Contact sets](https://help.autodesk.com/cloudhelp/ENU/Fusion-Assemble/files/ASM-CONTACT-SETS.htm)

SOLIDWORKS Motion Analysis combines mechanical loads with mates and can pass computed loads to a structural study. [Motion Analysis overview](https://help.solidworks.com/2025/English/SolidWorks/motionstudies/c_Motion_Analysis.htm?id=e2c1da7540224ebf8e5b22d77f343e61)
