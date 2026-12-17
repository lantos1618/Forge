# TypeScript builder reference

Import the API from [`ts/src/index.ts`](ts/src/index.ts). The [getting started guide](ts/README.md) covers installation and runnable studies.

## Inputs and evaluation

1. Declare a control schema with `b.inputs`. A model function takes `Infer<typeof controls>` and returns an assembly.
2. Pass the same model function to each study and to `createEngine({ controls, model, physics, stress, mechanism })`. Choose at most one of `physics` for a recorded study and `mechanism` for interactive contact. Named stress studies are optional.
3. Use `engine.set(patch)` to change one or more dimensions in millimetres. The engine validates the complete patch before applying it. Read the current values from `engine.settings`.
4. Call `engine.resolve()` or run a study to evaluate the design. Builders return new objects, so a profile can be reused across parts.

## Geometry and materials

Define a material with `b.material({ density, youngsModulus, poissonsRatio, yieldStrength, friction, restitution, color })`. Density, Young's modulus and yield strength use unit constructors. The colour is a six-digit hex string. Restitution ranges from zero to one. Optional material damping defaults to zero. A slide has its own damping coefficient in N·s/m.

| Operation | Meaning |
| --- | --- |
| `b.inputs({ key: b.mm(value).range(min, max) })` | Declare millimetre controls. The default must lie within the inclusive range. |
| `b.rect(w,h)`, `b.circle(r)`, `b.poly(points)` | Create a centred rectangle, a centred disk or a closed polygon in XY. |
| `.round(r)`, `.add(b)`, `.cut(b)`, `.intersect(b)` | Round a plain rectangle before placement or combine profiles before extrusion. |
| `.at(x,y)`, `.flipX()`, `.flipY()` | Translate or reflect one profile. |
| `.symX()`, `.symY()`, `.symXY()`, `.grid(nx,ny,sx,sy)` | Duplicate a profile. Grid spans measure the distance between first and last centres. |
| `.extrude(depth).material(mat)` | Extrude along +Z. Every solid needs a material for mass calculation. |
| `.at(x,y,z)`, `.on(z)`, `.flipX()` | Position a solid. `on` sets the base elevation. |
| `.expose({ key: feature })` | Retain a typed reference to a sketch operation as `part.refs.key`. |

## Assembly and studies

| Operation | Meaning |
| --- | --- |
| `b.assembly(parts)` | Object keys identify parts. Each top-level part is one body. Nested assemblies form rigid groups. |
| `.resolve(parts => mates)` | Declare geometric mates with `Mate.fix`, `Mate.flush` and `Mate.coplanar`. Plane mates use child bounds and the nearest normal orientation. |
| `.joints(p => ({ … }))` | Define named `b.joint.fixed` and `b.joint.slide` connections at the root. Slides accept signed coordinate axes, limits, damping and a spring. |
| `b.physics(model, options)` | Run one slide on a grounded guide. Gravity is a world vector, e.g. `Axis.NegZ.scale(u.mPerS2(9.81))`. |
| `b.stress(model, options)` | Load an uncut rectangular extrusion along local X using `u.N(150)` or a registered physics study's `.peakLoads`. |
| `b.optimize({ controls, vary, minimize, require })` | Search bounded control ranges with Nelder–Mead. `require` returns Boolean checks. The result is the best feasible point evaluated. |

## Interactive contact

Set `mechanism: (parts, settings) => ({ joints, gravity, coils })` in `createEngine`. All three fields are optional. Use `mechanism: () => ({})` for free bodies. Leave the assembly's separate `.joints()` map empty in this mode.

Each root part is one rigid body. Nested parts move together. `Mate.fix` grounds a root. Other geometric mates establish the initial pose. A free root can translate and rotate in all three dimensions. The live solver uses the solids and their materials to compute mass, centre of mass and inertia.

Forge finds contacts automatically between solids on different bodies whenever at least one body is movable. It splits extrusions into convex pieces to preserve openings and concavities. Curves are faceted. Leave running clearance where surfaces should move freely. Contact uses the geometric mean of the materials' friction coefficients and the higher restitution.

### Connections and loads

`joints` is a map from a name to a joint between two distinct root parts. Specify axes in the initial world frame. An axis follows the first body as it moves. Both hinge and slide limits must include zero, the design pose.

| Field or builder | Definition |
| --- | --- |
| `b.joint.fixed(a, b)` | Keep the initial relative pose. |
| `b.joint.hinge(a, b, { axis, pivot, limits, damping })` | Rotate around a 3D axis through a world point `[x, y, z]` in mm. Use `u.deg` or `u.rad` within ±π radians. Optional rotary damping uses `u.NmsPerRad`. |
| `b.joint.slide(a, b, { axis, limits, damping, spring })` | Translate along a 3D axis. Supply limits in mm and optional damping in `u.NsPerM`. |
| `spring: { rate, freeLength }` | Optional slide spring. Use `u.NPerM` and the unloaded slide coordinate in `u.mm`. Signed force in N is `rate * (freeLength - position)` in SI. |
| `gravity` | World acceleration vector, default zero. Use `Axis.NegZ.scale(u.mPerS2(9.81))` for downward gravity along Z. |
| `coils` | Optional display array of `{ a, b, start, end, radius }`. Initial world endpoints in mm follow their respective bodies. Radius is in mm. The coil contributes no mass, collision geometry or force and is omitted from exports. |

### Interactive state

Read `engine.mechanism` again after editing a dimension. Rebuilding starts the new assembly at its design pose.

| Method | Result |
| --- | --- |
| `grab(rootName, [x, y, z])` | Apply a bounded, damped pointer force at a current world point in mm on a movable root. |
| `drag([x, y, z])` | Move the target in world mm. The solver determines the body's response. |
| `step(u.ms(dt))` | Advance a positive interval of at most 10 seconds in substeps no longer than 0.25 ms and return the resulting state. |
| `release()` | Remove the pointer force. Continue stepping for free motion. |
| `state()`, `reset()` | Read the state without advancing or restore the design pose and zero velocities. |

- `bodies[name]` maps design-world points to current-world points using quaternion `rotation` in [w, x, y, z] order, then `translation` in metres. `velocity` is centre-of-mass velocity in m/s and `angularVelocity` is in rad/s.
- `joints[name]` reports `position` and `speed` in radians and rad/s for hinges or metres and m/s for slides. `springForce` is the signed elastic force in N.
- `contacts` records the first encounter per solid pair during the last step, including brief impacts. Each entry gives assembly paths `a` and `b`, a world `point` in metres, a unit `normal` from A to B and signed penetration `depth` in metres. Small negative depths within 2 µm count as touching.

The desktop and [agent protocol](ts/AGENTS_API.md) use the same native solver. The current world supports up to 128 root bodies. Interactive solids remain rigid.

## Units and results

Sketch coordinates, solid placement, slide limits and settings use **plain millimetres**. Material properties, loads, times, spring free lengths and solver outputs use **SI**. The constructors in [Units.ts](ts/src/Units.ts) convert once. Compare a displacement with `u.mm(0.25)` or divide by `u.mm(1)` for display. TypeScript checks branded quantities at function boundaries. Ordinary JavaScript arithmetic returns numbers.

- `engine.resolve()` returns mass in kg, the typed part graph, body translations in metres, rotations as [w, x, y, z], residual and geometric degrees of freedom before applying dynamics joints.
- `engine.controls` exposes input definitions and bounds. `engine.joints` returns the named connections for the current assembly. `engine.hasPhysics` indicates a recorded motion study. Check `engine.mechanism` for interactive contact.
- `engine.mesh()` produces a caller-owned snapshot per solid. Each `MeshPart` carries its assembly path as an array of keys, colour, mass in kg and two flat Float32 arrays of XYZ points in world metres. `triangles` groups three vertices per face and `edges` groups two per feature segment.
- `engine.physics.run()` returns the final position and velocity, spring and stop forces, release time, step count and peak reaction. `until` runs at outer step boundaries. A recording must span a whole number of outer steps. Constant loads execute in native batches with the original substeps. A rigid stop's force depends on substep size.
- `engine.physics.trace(maxSamples?)` records a fresh run with time in seconds, position in metres, velocity in m/s, spring force, stop force and running peak reaction in N. It retains the initial and final states. The integer sample budget defaults to 2,048 and accepts 2 through 8,192. The recording stride only affects which outer steps are retained. A short impact can occur between samples.
- `engine.stress[name].solve()` returns peak element stress in Pa, maximum displacement in metres, yield margin, solver diagnostics and a copy of the nodal stress field. `resolution` counts cells along X. Stress is a separate static calculation.
- `engine.optimize(spec)` evaluates fresh trial scenes without changing the active controls. Apply the returned candidate with `engine.set(best.settings)`. No feasible candidate in the budget raises an error.

Changing a control invalidates the current scene. Unchanged settings reuse the cached assembly and study results. A peak-load study runs its physics dependency automatically. The Promise API executes the current native work on the calling thread.

## Model entry point and plugins

Export a zero-argument factory as the module default. Each invocation must return a fresh engine. The desktop keeps one live engine. The [agent interface](ts/AGENTS_API.md) creates an independent engine per job and uses multiple CPU workers. Treat module-level values as immutable.

Export an optional `plugins` array of `definePlugin({ id, label, scope, extension?, run })` values. Each ID must be unique across built-in and custom tools. The same registry supplies the desktop Tools menu and the agent's `describe` response.

| Scope | Values supplied to `run` |
| --- | --- |
| `"assembly"` | `parts` contains all posed meshes and `settings` contains the current dimensions. |
| `"part"` | The same values plus the selected `part`. |

Return a string for a readout. Supply a file extension without a leading dot and return a string or `Uint8Array` for a file. Async handlers are supported. Model modules and plugins execute with local Node permissions.

## Boundaries

Source-feature IDs survive parameter changes at the same assembly path. They do not identify persistent surfaces after arbitrary 3D booleans. The native bridge accepts up to 128 bodies, 1,024 mates, 1,024 joints, 96 profile levels and 8,192 expanded edges per scene. It rejects unsupported nested connections and cut profiles in bar studies.

Use [C++](cpp) for custom tetrahedral meshes and tagged loads. Surface tessellation supports rendering and export. General 3D booleans, automatic tetrahedral meshing of arbitrary solids, self-collision, gas flow and nonlinear rubber mechanics are outside this API.
