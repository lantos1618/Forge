# Slide mechanics and force replay

The native solver advances one moving body along a grounded guide in 3D.
It computes position, velocity and reactions from applied loads. A caller
supplies the loads and the duration of each step. The slide has no gas
state, pressure calculation or programmed motion.

## From an assembly to a slide

1. Add solids or rigid groups with `AssemblyBuilder`. Mass is the sum of
   volume times material density for all children, in kg. Overlapping solids
   count separately, so remove overlaps in the geometry when necessary.
2. Use `Mate::fix` to ground a body. Flush and coplanar mates locate the
   support planes of a solid's local bounding box. Group mates accept child
   indices and default to child zero. Left, back and bottom are the negative
   X, Y and Z faces. The resolver aligns the nearest normal orientation.
3. Call `Assembly::resolve()` and check `converged` before constructing
   dynamics. Its degrees of freedom count describes the geometric mates.
   A cover with only a coplanar mate still has two translations and one
   rotation at this stage.
4. Call `Assembly::slide(jointId)` to create an independent mechanical
   state. The guide axis rotates with the resolved guide pose. A fixed
   joint connects a rigid payload to the moving body or a support to the
   ground. The moving mass includes each welded body once. The first
   moving solid supplies the friction and restitution coefficients.

The slide eliminates five degrees of freedom and starts at its lower stop.
Use `reset(position, velocity)` for a different initial condition. Each
created slide owns its state. The caller applies the returned displacement
to the rendered pose. The solver does not couple multiple slides or
compute collisions between arbitrary solids.

## Loads and units

The scalar `step` overload accepts a force in the direction of increasing
travel. The overload with a gravity vector adds the moving mass times
world acceleration in m/s². `stepWorld` accepts a world-space force in N.
It projects that load onto the guide and returns an opposing transverse
reaction. The reaction magnitude sets the Coulomb friction limit.

For a time increment divided into substeps of size `h`, the solver applies
the scalar damped XPBD spring and dry friction in one implicit update.
With mass `m`, stiffness `k`, damping `c`, axial load `F`, transverse
load magnitude `N` and friction coefficient `mu`, the unconstrained step is

```text
p = m v + h [F + k (rest - x)]
frictionImpulse = -clamp(p, -h mu N, h mu N)
vNext = (p + frictionImpulse) / (m + h c + h² k)
xNext = x + h vNext
```

The spring's free length is the **signed slide coordinate at zero spring
force**. For a return spring compressed by 0.5 mm at a travel of zero, set
`springFreeLen` to `-0.5_mm`. At 150 mm and 10 N/m it exerts −1.505 N.

If the free step crosses a limit, the constraint clamps position and
applies restitution on impact. A stationary stop balances sustained load
until the net force reverses. `stopForce` includes the impulse averaged over
the substep. `peakReactionForce` records the largest combined magnitude of
the transverse reaction and axial stop force since reset. The peak of a
rigid impact depends on substep duration. Estimating a physical peak stress
requires a contact model and an appropriate load distribution.

## Replaying the archived ram

Run the physics test binary with [the force trace](../../Handoff/light-ram-0.19.0.csv)
as its first argument. The [original run settings](../../PERFORMANCE.md)
use a 4,429 mg moving mass and a 10 N/m spring. The test uses 0.35 N·s/m
damping. It initializes travel and velocity once, at the first row with a
recorded gas force. It interpolates the applied gas force linearly between
samples, taking each midpoint over 16 nominal ticks of 112 ns each.

The 44 recorded force samples cover 5.964–25.690 ms. The test checks that
the first sample with negative velocity matches the recorded one, that
travel differs by at most 10 µm, and that speed differs by at most
0.01 m/s. It reports the actual maxima. These tolerances belong to this
sampled regression. The ram had already reached the end stop when force
logging began, so the comparison covers hold and release only. It cannot
establish extension timing, gas-flow accuracy or real-time CFD speed.
