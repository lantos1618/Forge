# Model a part in TypeScript

Draw in millimetres. Give the part a material. Change one dimension and ask the native solver how its mass and stress changed.

[Builder reference](../docs/DSL.md) · [Streaming jobs](../docs/agents.md) · [C++ API](../engine) · [Benchmarks](../benchmarks/README.md)

## Give a model playback

Open **File → Playback template** in Forge. Press **⌘E** to inspect the [cart model](../examples/templates/playback.ts). Its `definePlayback` call declares live and baked providers, editable inputs and labelled measurements. The viewer supplies the controls and timeline. See [who owns playback](../docs/runtime.md#who-owns-playback) and the [typed contract](StudyPlayback.ts).

## Run it

From the repository root, use Node 24, npm, Make and a C++20 compiler. No global TypeScript install is required.

```sh
npm ci
npm test
npm run example
npm run bench
```

`npm test` builds the native addon, type-checks the public API and runs both builder and integration tests. Use `npm run build` to rebuild just the addon after C++ changes.

Use `npm run bench:v8` to [profile the live V8 worker](../docs/v8.md#profile-live-playback) with 3D exhaust and 1D preview.

## Studies

The numbered examples progress from a single loaded part to coupled mechanisms and engines. The **File** menu follows the same order.

| Source | Edit | Inspect |
| --- | --- | --- |
| [01-loaded-arm.ts](../examples/01-loaded-arm.ts) | Load, dimensions, section and magnification | [Internal stress](../docs/loaded-arm.md) and tip displacement |
| [02-enclosure.ts](../examples/02-enclosure.ts) | Cover dimensions, travel and drive force | [Guided slide](../docs/motion.md#guided-slide) and peak stop force |
| [03-flexure.ts](../examples/03-flexure.ts) | Strip length, thickness, width and segment count | Hinge torque and outer-fibre stress |
| [04-lever.ts](../examples/04-lever.ts) | Wire diameter, mean diameter, turns, free length, material and solution method | Current and peak stress on the helix |
| [05-pneumatic.ts](../examples/05-pneumatic.ts) | Absolute charge pressure, heat pulse, bore and coil | Travel, volume, gas temperature and force balance |
| [06-burst-disk.ts](../examples/06-burst-disk.ts) | Thickness, heat and pulse width | [Deformed cover](../docs/burst-disk.md), pressure, opening, stress and failure counts |
| [07-qev.ts](../examples/07-qev.ts) | Supply pressure, grid pitch, adaptive resolution and [exhaust geometry](../docs/exhaust.md) | 3D airflow, receiver back pressure and actuator travel |
| [08-engine.ts](../examples/08-engine.ts) | Live throttle, load and ignition, cam profiles, exhaust model, bore and stroke | [Four-stroke cycle](../docs/engine.md) with synchronised motion and audio. Set [`bakePlan`](../docs/engine.md#define-a-bake-in-code) or call `recording(overrides)`. |
| [09-v8.ts](../examples/09-v8.ts) | Throttle and brake schedule, ignition, cams, bore and pipe diameter | [Cross-plane V8](../docs/v8.md) with eight charges, a shared crank and coupled 3D exhausts. Includes a fast 1D preview. |
| [10-detonation-wave.ts](../examples/10-detonation-wave.ts) | Backend, grid resolution, front, reaction and pressure probe | [3D wave study](../docs/motion.md#detonation-wave) with Metal or CPU integration, pressure and mixture slices and an optional [coupled beam](../docs/DSL.md#composing-systems). |

Use `engine.controls` to inspect bounds and option labels. `b.choice` values are zero-based indices. The viewer's playback selection changes how quickly it advances the model. Calling `step(u.ms(10))` always advances ten simulated milliseconds.

## Drive the lever

On macOS, run `npm run view` and drag the orange grip to the right. Choose **File → Code** (⌘E) to edit [04-lever.ts](../examples/04-lever.ts). Compatible edits preview beside the model. ⌘S saves and ⌘R rebuilds from disk. See [runtime and state ownership](../docs/runtime.md). To repeat a drag from TypeScript, use the same engine headlessly.

```ts
import createLever from "./examples/04-lever.ts"
import { u } from "./sdk/index.ts"

const engine = createLever()
const mechanism = engine.mechanism!
mechanism.grab("lever", [0, 90, 30])
mechanism.drag([60, 70, 30])
mechanism.step(u.ms(600))
const held = mechanism.step(u.ms(30))
console.log(mechanism.description.coils[0].rate, held.coils.returnSpring.stress / u.MPa(1))
console.log(held.joints.guide.position / u.mm(1), held.joints.guide.springForce, held.contacts)
mechanism.release()
console.log(mechanism.step(u.ms(500)).joints.guide.position / u.mm(1))
```

The grab names the body you pull. Both points are world XYZ coordinates in mm. The first output gives stiffness in N/m and the estimated wire stress in MPa. The next gives held travel in mm, signed spring force in N and the contacts Forge detected from the solids. The last gives travel after release. See [interactive contact](../docs/DSL.md#interactive-contact) for supported shapes and units.

## A complete first study

Save this as `first.ts` and run `node first.ts` from the repository root after building. The bar starts 8 mm wide and 8 mm deep. Halving its width halves the mass and doubles the axial stress.

```ts
import { b, u, Analysis, createEngine, type Infer } from "./sdk/index.ts"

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
export default function createBar() {
  return createEngine({ controls, model, stress: { axial } })
}

const engine = createBar()
if (import.meta.main) for (const width of [8, 4]) {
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

## Open the same module in Forge

Use `npm run view -- first.ts` on macOS or `node sdk/agent.ts --model first.ts --jobs 4` for a headless session. An agent can send `{"id":"narrow","op":"stress","study":"axial","values":{"width":4}}` on stdin.

Add this export to the file to register a part tool in both interfaces. Reload the model, select a solid and choose **Tools → Part mass**.

```ts
import { definePlugin } from "./sdk/index.ts"

export const plugins = [
  definePlugin({
    id: "mass", label: "Part mass", scope: "part",
    run: ({ part }) => (part.mass / u.g(1)).toFixed(3) + " g",
  }),
]
```

## From a sketch to a mechanism

The [enclosure](../examples/02-enclosure.ts) builds a frame with four mounting holes, two brackets, a sliding plate and a rubber handle. It loads a separate rectangular specimen with the slide's peak reaction and varies the specimen thickness.

```ts
import { createEnclosure, Lightweight } from "./examples/02-enclosure.ts"

const engine = createEnclosure()
engine.set({ width: 120, travel: 30 })

const assembly = engine.resolve()
const motion = await engine.physics.run()
const stress = await engine.stress.stop.solve()
const best = await engine.optimize(Lightweight)

console.log(assembly.bodies.cover.mass, motion.peakReactionForce, stress.safetyFactor)
engine.set(best.settings)
```
