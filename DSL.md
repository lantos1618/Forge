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

Declare `mechanism: (parts, settings) => ({ hinge, slide, contact, seat, springRadius })` in the engine configuration. The callback receives the current typed root parts and input values. The dynamics use the resolved assembly. Keep the assembly's separate `.joints()` map empty for this mode.

| Field | Definition |
| --- | --- |
| `hinge` | `b.joint.hinge(ground, rotating, { pivot, limits, damping })` rotates around world Z at `[x, y]` in mm. Supply angle limits with `u.deg` or `u.rad` and optional rotary damping with `u.NmsPerRad`. |
| `slide` | `b.joint.slide(ground, moving, { axis: Axis.X, limits, damping, spring })` translates in world X. Both joint ranges must include zero. Use `u.NsPerM` for damping. |
| `contact` | `b.contact(roller, face)` pairs a circular extrusion on the rotating body with a rectangular extrusion on the translating body. Separation permits free motion. Compression transfers a reaction to both bodies. Their friction coefficients combine by geometric mean. |
| `seat` | A rectangular solid on the fixed body facing the translating solid on its +X side. Leave space at maximum travel. |
| `springRadius` | Outer coil radius in mm. It must fit on both faces. The optional slide spring determines the force. |

Use three distinct root bodies. Fix the shared ground with `Mate.fix`. The initial solids must be axis-aligned and the contact profiles uncut. Mass and hinge inertia include rigid children and their material densities. The contact pair must overlap in Z to transmit force. Only the declared pair participates in contact.

For `spring: { rate, freeLength }`, supply `rate` in `u.NPerM` and the unloaded slide coordinate `freeLength` in `u.mm`. The signed force is `rate * (freeLength - travel)` in SI. The coil depicts the distance between the moving face and the fixed seat. It has no wire mesh in manufacturing exports.

Access the live system through `engine.mechanism`. Read this property again after changing a dimension, since the new assembly starts at the design pose.

| Method | Result |
| --- | --- |
| `grab([x, y])`, `drag([x, y])` | Attach at a current world point on the rotating body and move the damped force target. Both inputs use XY millimetres. |
| `step(u.ms(dt))` | Advance by a positive interval up to 10 seconds using adaptive substeps of at most 0.25 ms. Return the resulting state. |
| `release()` | Remove the pointer force. Continue stepping for free motion. |
| `state()`, `reset()` | Read the state without advancing or restore the design pose and zero velocities. |

State includes `angle` (rad), `angularVelocity` (rad/s), `travel` and projected `gap` (m), `velocity` (m/s), and instantaneous `springForce` (N). The last step averages `contactForce` (normal N), `contactTorque` and `grabTorque` (N·m). The desktop applies the same C++ solver to pointer events. Use the [agent protocol](ts/AGENTS_API.md) for scripted input and sampled results.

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
