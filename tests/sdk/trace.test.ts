import assert from "node:assert/strict"
import { test } from "node:test"
import { b, createEngine, Integrator, u, type SampledTrace } from "../../sdk/index.ts"
import { Controls, createEnclosure, enclosure } from "../../examples/02-enclosure.ts"

const STEP = u.ms(1)
const RELEASE_TICK = 4
const END_TICK = 1_500
const SMALL_BUDGETS = [2, 8, 32, 511]
const BAD_BUDGETS = [0, 1, 2.5, 8193, Infinity, NaN]
const NEW_TRAVEL = 15
const TEST_DRIVE = u.N(10)
const SUBSTEPS = 4

test("a live slide computes only requested steps and runs beyond the bake window", () => {
  let checks = 0
  const physics = b.physics(enclosure, {
    integrator: Integrator.XPBD, step: STEP, substeps: SUBSTEPS,
    scenario(sim) {
      sim.joints.coverSlide.drive({ force: TEST_DRIVE, until: () => { ++checks; return false } })
      sim.record({ duration: STEP })
    },
  })
  const live = createEngine({ controls: Controls, model: enclosure, physics }).physics.frames()
  assert.equal(checks, 0)
  for (let tick = 0; tick <= RELEASE_TICK; tick++) {
    const instant = live.next()
    assert.ok(!instant.done)
    assert.equal(instant.value.time, tick * STEP)
    assert.equal(checks, tick + 1)
  }
  assert.throws(() => createEngine({ controls: Controls, model: enclosure }).physics.frames(), /physics/)
})

test("live and baked slides agree at every tick and own independent native state", async () => {
  const engine = createEnclosure()
  const live = engine.physics.frames()
  const first = live.next()
  await engine.stress.stop.solve()
  const {samples} = await engine.physics.trace()
  assert.deepEqual(first.value, samples[0])
  const parallel = engine.physics.frames()
  engine.set({travel: NEW_TRAVEL})
  const changed = await engine.physics.trace()
  assert.notEqual(changed.position, samples.at(-1)!.position)
  for (let i = 1; i <= END_TICK; i++) {
    assert.deepEqual(live.next().value, samples[i])
    assert.deepEqual(parallel.next().value, samples[i-1])
  }
  assert.equal(live.next().value.time, (END_TICK + 1) * STEP)
})

test("full native trace captures acceleration and rebound at the drive release", async () => {
  const engine = createEnclosure()
  const plain = await engine.physics.run()
  const { samples, ...summary }: SampledTrace = await engine.physics.trace()
  assert.deepEqual(summary, plain)
  assert.equal(await engine.physics.run(), plain)
  assert.equal(samples.length, END_TICK + 1)
  assert.equal(samples[0].position, 0)
  assert.equal(samples[0].time, 0)
  assert.equal(samples.at(-1)!.time, plain.duration)
  assert.equal(samples.at(-1)!.position, plain.position)
  assert.equal(samples[RELEASE_TICK].time, plain.releasedAt)
  assert.ok(samples[RELEASE_TICK-1].velocity > 0)
  assert.ok(samples[RELEASE_TICK].velocity < 0)
  assert.equal(samples[RELEASE_TICK].peakReactionForce, plain.peakReactionForce)
  for (const [tick, state] of samples.entries()) assert.equal(state.time, tick * STEP)
})

test("bounded samples match native ticks exactly, including the shorter last interval", async () => {
  const engine = createEnclosure()
  const { samples: full, ...summary } = await engine.physics.trace(8192)
  for (const maxSamples of SMALL_BUDGETS) {
    const { samples, ...result } = await engine.physics.trace(maxSamples)
    const stride = Math.ceil(summary.steps / (maxSamples - 1))
    assert.deepEqual(result, summary)
    assert.ok(samples.length <= maxSamples)
    assert.deepEqual(samples, full.filter((_, i) => i % stride === 0 || i === END_TICK))
  }
  const cached = await engine.physics.run()
  assert.deepEqual(cached, summary)
  assert.equal((await engine.stress.stop.solve()).force, summary.peakReactionForce)
  for (const limit of BAD_BUDGETS) await assert.rejects(engine.physics.trace(limit), /maxSamples/)
  assert.equal(await engine.physics.run(), cached)
  engine.set({ travel: 15 })
  const shorter = await engine.physics.trace(2)
  assert.equal(shorter.position, u.mm(15))
  assert.notEqual(shorter.peakReactionForce, summary.peakReactionForce)
  await assert.rejects(createEngine({ controls: Controls, model: enclosure }).physics.trace(), /physics/)
})
