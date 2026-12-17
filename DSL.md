# TypeScript builder reference

Import the API from [`ts/src/index.ts`](ts/src/index.ts). The [getting started guide](ts/README.md) covers installation and runnable studies.

## Inputs and evaluation

1. Declare a control schema with `b.inputs`. A model function takes `Infer<typeof controls>` and returns an assembly.
2. Pass the same model function to each study and to `createEngine({ controls, model, physics, stress })`. The physics study and the map of named stress studies are optional.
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

## Units and results

Sketch coordinates, solid placement, slide limits and settings use **plain millimetres**. Material properties, loads, times, spring free lengths and solver outputs use **SI**. The constructors in [Units.ts](ts/src/Units.ts) convert once. Compare a displacement with `u.mm(0.25)` or divide by `u.mm(1)` for display. TypeScript checks branded quantities at function boundaries. Ordinary JavaScript arithmetic returns numbers.

- `engine.resolve()` returns mass in kg, the typed part graph, body translations in metres, rotations as [w, x, y, z], residual and geometric degrees of freedom before applying dynamics joints.
- `engine.physics.run()` returns the final position and velocity, spring and stop forces, release time, step count and peak reaction. `until` runs at outer step boundaries. A recording must span a whole number of outer steps. Constant loads execute in native batches with the original substeps. A rigid stop's force depends on substep size.
- `engine.stress[name].solve()` returns peak element stress in Pa, maximum displacement in metres, yield margin, solver diagnostics and a copy of the nodal stress field. `resolution` counts cells along X. Stress is a separate static calculation.
- `engine.optimize(spec)` evaluates fresh trial scenes without changing the active controls. Apply the returned candidate with `engine.set(best.settings)`. No feasible candidate in the budget raises an error.

Changing a control invalidates the current scene. Unchanged settings reuse the cached assembly and study results. A peak-load study runs its physics dependency automatically. The Promise API executes the current native work on the calling thread.

## Boundaries

Source-feature IDs survive parameter changes at the same assembly path. They do not identify persistent surfaces after arbitrary 3D booleans. The native bridge accepts up to 128 bodies, 1,024 mates, 1,024 joints, 96 profile levels and 8,192 expanded edges per scene. It rejects unsupported nested connections and cut profiles in bar studies.

Use [C++](cpp) for custom tetrahedral meshes and tagged loads. General 3D booleans, automatic CAD meshing, self-collision, gas flow and nonlinear rubber mechanics are outside this API.
