# Model a part in TypeScript

Draw in millimetres. Give the part a material. Change one dimension and ask the native solver how its mass and stress changed.

This is the Node API on the `cpp` branch. The [Mac editor](../DSL.md) has a separate scripting runtime.

## Run it

From this directory, use Node 24, npm, Make and a C++20 compiler. No global TypeScript install is required.

```sh
npm ci
npm test
npm run example
npm run bench
```

`npm test` builds the native addon, type-checks the public API and runs both builder and integration tests. Use `npm run build` to rebuild just the addon after C++ changes.

## A complete first study

Save this as `ts/first.ts` and run `node first.ts` from this directory after building. The bar starts 8 mm wide and 8 mm deep. Halving its width halves the mass and doubles the axial stress.

```ts
import { b, u, Analysis, createEngine, type Infer } from "./src/index.ts"

const controls = b.inputs({ width: b.mm(8).range(2, 12) })
const alloy = b.material({
  density: u.kgPerM3(2700), youngsModulus: u.GPa(68.9), poissonsRatio: 0.33,
  yieldStrength: u.MPa(276), friction: 0.42, restitution: 0.2, color: "#a8b5c2",
})

function model({ width }: Infer<typeof controls>) {
  const bar = b.rect(24, width).extrude(8).material(alloy)
  return b.assembly({ bar })
}

const axial = b.stress(model, {
  analysis: Analysis.LinearStatic,
  bar: p => p.bar,
  force: u.N(150),
  resolution: 12,
})
const engine = createEngine({ controls, model, stress: { axial } })

for (const width of [8, 4]) {
  engine.set({ width })
  const { mass } = engine.resolve()
  const { maxVonMises } = await engine.stress.axial.solve()
  console.log(width, mass / u.g(1), maxVonMises / u.MPa(1))
}
```

| Width | Mass | Peak von Mises stress |
| ---: | ---: | ---: |
| 8 mm | 4.1472 g | 2.34375 MPa |
| 4 mm | 2.0736 g | 4.68750 MPa |

## From a sketch to a mechanism

The [enclosure](examples/enclosure.ts) builds a frame with four mounting holes, two brackets, a sliding plate and a rubber handle. It loads a separate rectangular specimen with the slide's peak reaction and varies the specimen thickness.

```ts
import { createEnclosure, Lightweight } from "./examples/enclosure.ts"

const engine = createEnclosure()
engine.set({ width: 120, travel: 30 })

const assembly = engine.resolve()
const motion = await engine.physics.run()
const stress = await engine.stress.stop.solve()
const best = await engine.optimize(Lightweight)

console.log(assembly.bodies.cover.mass, motion.peakReactionForce, stress.safetyFactor)
engine.set(best.settings)
```

### Builder reference

| Operation | Meaning |
| --- | --- |
| `b.inputs({ width: b.mm(80).range(40, 200) })` | Declare millimetre controls. `Infer<typeof controls>` gives the model's settings type. |
| `b.rect(w,h)`, `b.circle(r)`, `b.poly(points)` | Create a centred rectangle, a centred disk or a closed polygon in XY. |
| `.round(r)`, `.add(b)`, `.cut(b)`, `.intersect(b)` | Round a plain rectangle before placement or combine profiles before extrusion. |
| `.at(x,y)`, `.flipX()`, `.flipY()` | Translate or reflect one profile. |
| `.symX()`, `.symY()`, `.symXY()`, `.grid(nx,ny,sx,sy)` | Duplicate a profile. Grid spans measure the distance between first and last centres. |
| `.extrude(depth).material(mat)` | Extrude along +Z. Every solid needs a material for mass calculation. |
| `.at(x,y,z)`, `.on(plate.top)`, `.flipX()` | Position a solid. `on` sets the base elevation. |
| `.expose({ mounts })` | Retain a typed reference to a sketch operation as `part.refs.mounts`. |
| `b.assembly({ frame, cover })` | Object keys identify parts. Each top-level part is one body. Nested assemblies form rigid groups. |
| `.resolve(p => [Mate.fix(p.frame), …])` | Declare geometric mates. `flush` and `coplanar` use planes from child bounds and the nearest normal orientation. |
| `.joints(p => ({ … }))` | Define named `b.joint.fixed` and `b.joint.slide` connections at the root. Slides accept signed coordinate axes, limits, damping and a spring. |
| `b.physics(model, options)` | Run one slide on a grounded guide. Gravity is a world vector, e.g. `Axis.NegZ.scale(u.mPerS2(9.81))`. |
| `b.stress(model, options)` | Load an uncut rectangular extrusion along local X using `u.N(150)` or a registered physics study's `.peakLoads`. |
| `b.optimize({ controls, vary, minimize, require })` | Search bounded control ranges with Nelder–Mead. `require` returns Boolean checks. The result is the best feasible point evaluated. |

### Units and results

Sketch coordinates, solid placement, slide limits and settings use **plain millimetres**. Material properties, loads, times, spring free lengths and solver outputs use **SI**. The constructors in [Units.ts](src/Units.ts) convert once. Compare a displacement with `u.mm(0.25)` or divide by `u.mm(1)` for display. TypeScript checks branded quantities at function boundaries. Ordinary JavaScript arithmetic returns numbers.

- `engine.resolve()` returns mass in kg, the typed part graph, body translations in metres, rotations as [w, x, y, z], residual and geometric degrees of freedom before applying dynamics joints.
- `engine.physics.run()` returns the final position and velocity, spring and stop forces, release time, step count and peak reaction. `until` runs at outer step boundaries. Constant loads execute in native batches with the original substeps. A rigid stop's force depends on substep size.
- `engine.stress[name].solve()` returns peak element stress in Pa, maximum displacement in metres, yield margin, solver diagnostics and a copy of the nodal stress field. `resolution` counts cells along X. Stress is a separate static calculation.
- `engine.optimize(spec)` evaluates fresh trial scenes without changing the active controls. Apply the returned candidate with `engine.set(best.settings)`. No feasible candidate in the budget raises an error.

Changing a control invalidates the current scene. Unchanged settings reuse the cached assembly and study results. A peak-load study runs its physics dependency automatically. The Promise API executes the current native work on the calling thread.

### Boundaries

Source-feature IDs survive parameter changes at the same assembly path. They do not identify persistent surfaces after arbitrary 3D booleans. The native bridge accepts up to 128 bodies, 1,024 mates, 1,024 joints, 96 profile levels and 8,192 expanded edges per scene. It rejects unsupported nested connections and cut profiles in bar studies.

Use [C++](../cpp) for custom tetrahedral meshes and tagged loads. General 3D booleans, automatic CAD meshing, self-collision, gas flow and nonlinear rubber mechanics are outside this API.
