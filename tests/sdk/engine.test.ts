import assert from "node:assert/strict"
import { test } from "node:test"
import { b, u, Mate, Axis, Analysis, Integrator, createEngine, type Infer } from "../../sdk/index.ts"
import { Aluminium6061, Controls, createEnclosure, enclosure, Lightweight,
         SlideSim, StopStress } from "../../examples/02-enclosure.ts"

const close = (actual: number, expected: number, tolerance: number) =>
  assert.ok(Math.abs(actual - expected) < tolerance, `${actual} vs ${expected}`)

test("C++ performs the assembly, geometry, motion, FEA and constrained search", async () => {
  const engine = createEnclosure()
  const design = engine.resolve()
  const frameGrams = (80 * 50 - 60 * 30 - 4 * Math.PI * 2 ** 2) * 3 * 0.0027
  assert.equal(design.degreesOfFreedom, 1)
  assert.ok(design.residual < 1e-9)
  close(design.bodies.frame.mass, u.g(frameGrams), 1e-11)
  close(design.bodies.cover.mass, u.g(15.470325648), 1e-11)
  close(design.bodies.cover.translation[2], u.mm(3), 1e-9)
  // Solving the stress study first must execute the peak-load dependency.
  const initial = await engine.stress.stop.solve()
  const motion = await engine.physics.run()
  assert.equal(initial.force, motion.peakReactionForce)
  close(motion.peakReactionForce, u.N(807.060842), 1e-5)
  assert.equal(motion.position, u.mm(20))
  assert.equal(motion.steps, 1500)
  assert.equal(motion.releasedAt, u.ms(4))
  close(initial.maxVonMises, initial.force / (u.mm(8) * u.mm(4)), 1)
  const candidate = await engine.optimize(Lightweight)
  assert.equal(engine.settings.stopThickness, 4)
  assert.equal(engine.resolve(), design)
  assert.ok(candidate.objective < design.mass)
  close(candidate.settings.stopThickness, 0.913792, 1e-5)
  engine.set(candidate.settings)
  const best = await engine.stress.stop.solve()
  assert.ok(best.passed)
  close(best.safetyFactor, 2.5, 1e-5)
  assert.ok(best.maxDisplacement <= u.mm(0.25))
})

test("input changes invalidate the dependent solver results together", async () => {
  const engine = createEnclosure()
  const prior = engine.resolve()
  const motion = await engine.physics.run()
  const stress = await engine.stress.stop.solve()
  stress.field.fill(0)
  assert.ok((await engine.stress.stop.solve()).field[0] > 0)
  assert.throws(() => engine.set({ width: 100, travel: -1 }))
  assert.throws(() => engine.set({ travel: NaN }))
  assert.equal(engine.settings.width, 80)
  engine.set({ width: 80 })
  assert.equal(engine.resolve(), prior)
  assert.equal(await engine.physics.run(), motion)
  engine.set({ width: 120, travel: 30 })
  const changed = engine.resolve()
  assert.ok(changed.mass > prior.mass)
  assert.deepEqual(changed.parts.frame.refs.mounts, prior.parts.frame.refs.mounts)
  assert.equal((await engine.physics.run()).position, u.mm(30))
  assert.notEqual((await engine.stress.stop.solve()).force, stress.force)
  if (false) {
    // @ts-expect-error Only declared settings can be updated.
    engine.set({ typo: 12 })
    // @ts-expect-error Values for geometry controls use millimetres.
    engine.set({ width: u.N(100) })
    // @ts-expect-error Study names come from the definition.
    await engine.stress.bracket.solve()
  }
})

test("analytical bar and genuine native errors at the Node boundary", async () => {
  const controls = b.inputs({ loadWidth: b.mm(8).range(1, 20) })
  function model({ loadWidth }: Infer<typeof controls>) {
    const profile = b.rect(24, loadWidth)
    return b.assembly({
      bar: profile.extrude(8).material(Aluminium6061),
      cut: profile.cut(b.circle(1)).extrude(8).material(Aluminium6061),
    })
  }
  const options = { analysis: Analysis.LinearStatic, resolution: 12, force: u.N(150) }
  const bar = b.stress(model, { ...options, bar: p => p.bar })
  const hole = b.stress(model, { ...options, bar: p => p.cut })
  const engine = createEngine({ controls, model, stress: { bar, hole } })
  const result = await engine.stress.bar.solve()
  assert.equal(result.elements, 1152)
  assert.equal(result.field.length, 325)
  close(result.maxVonMises, u.MPa(2.34375), 0.1)
  await assert.rejects(engine.stress.hole.solve(), /uncut rectangular/)
  assert.throws(() => createEngine({ controls: Controls, model: enclosure, stress: { stop: StopStress } }))
  await assert.rejects(engine.physics.run(), /physics/)
})

test("a guided mass at rest responds to its actual weight and reverses for the opposite axis", async () => {
  const controls = b.inputs({})
  const model = () => {
    const body = b.rect(10, 10).extrude(10).material(Aluminium6061)
    return b.assembly({ guide: body, moving: body.on(10) })
      .resolve(p => [Mate.fix(p.guide)])
      .joints(p => ({ slide: b.joint.slide(p.guide, p.moving, { axis: Axis.NegZ, limits: [0, 100] }) }))
  }
  const run = (sign: number) => {
    const physics = b.physics(model, {
      step: u.ms(1), substeps: 1, integrator: Integrator.XPBD,
      gravity: Axis.NegZ.scale(u.mPerS2(sign * 9.81)),
      scenario: sim => sim.record({ duration: u.ms(10) }),
    })
    return createEngine({ controls, model, physics }).physics.run()
  }
  close((await run(1)).velocity, 0.0981, 1e-10)
  close((await run(-1)).position, 0, 1e-10)
})

test("failed searches and thrown callbacks do not mutate or invalidate the active scene", async () => {
  const engine = createEnclosure()
  const original = engine.resolve()
  const spec = { ...Lightweight, maxEvaluations: 3 }
  await assert.rejects(engine.optimize({ ...spec, require: () => [false] }), /feasible/)
  await assert.rejects(engine.optimize({ ...spec, minimize() { throw new Error("objective failed") } }), /objective failed/)
  await assert.rejects(engine.optimize({ ...spec, minimize: () => NaN }), /finite/)
  assert.equal(engine.resolve(), original)
  assert.equal((await engine.stress.stop.solve()).passed, true)
  assert.equal(typeof SlideSim.peakLoads, "symbol")
})
