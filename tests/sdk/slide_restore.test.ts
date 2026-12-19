import assert from "node:assert/strict"
import { test } from "node:test"
import { b, createEngine, u } from "../../sdk/index.ts"
import { Controls, createEnclosure, enclosure, SlideSim } from "../../examples/02-enclosure.ts"
import { session } from "../../sdk/viewer.ts"

const IMPACT_TICK = 4, SAMPLE_COUNT = 32, FIRST_STEP = 1
const REDUCED_DRIVE = 10, SINGLE_STEP = { advanceMs: 0 }

test("slide checkpoints retain each native state across impact and independent restores", async () => {
  const engine = createEnclosure()
  const { samples } = await engine.physics.trace()
  const original = engine.physics.frames()
  assert.throws(() => original.checkpoint())
  for (let tick = 0; tick <= IMPACT_TICK; ++tick) {
    assert.deepEqual(original.next().value, samples[tick])
    const saved = original.checkpoint()
    assert.ok(saved.bytes > 0)
    const fork = saved.restore()
    for (let i = tick; i < SAMPLE_COUNT; ++i) assert.deepEqual(fork.next().value, samples[i])
    assert.deepEqual(saved.restore().next().value, samples[tick])
  }
  const released = original.checkpoint()
  engine.set({ driveN: REDUCED_DRIVE })
  const branch = released.restore()
  for (let i = IMPACT_TICK; i < SAMPLE_COUNT; ++i) assert.deepEqual(branch.next().value, samples[i])
})

test("restoring does not run prior slide decisions again", () => {
  let checks = 0, releases = 0
  const physics = b.physics(enclosure, { ...SlideSim, scenario(sim) {
    const slide = sim.joints.coverSlide
    slide.drive({ force: u.N(Controls.driveN.value), until: state => {
      ++checks
      return state.peakReactionForce > 0
    } })
    sim.then(() => { ++releases; slide.release() })
    sim.record({ duration: u.s(1) })
  } })
  const live = createEngine({ controls: Controls, model: enclosure, physics }).physics.frames()
  for (let i = 0; i <= IMPACT_TICK; ++i) live.next()
  const branch = live.checkpoint().restore()
  for (let i = 0; i < SAMPLE_COUNT; ++i) branch.next()
  assert.equal(checks, IMPACT_TICK + 1)
  assert.equal(releases, 1)
})

test("editing the drive at a saved frame acts on its next step with prior momentum", async () => {
  const engine = createEnclosure()
  const update = session(engine)
  await update({ autoStudy: true })
  const first = await update(SINGLE_STEP)
  assert.ok("sample" in first && first.checkpoint !== undefined)
  const original = await update(SINGLE_STEP)
  assert.ok("sample" in original)
  await update({ advanceMs: SAMPLE_COUNT })
  const resumeFrom = first.checkpoint.id
  await update({ resumeFrom, values: { driveN: REDUCED_DRIVE } })
  const changed = await update(SINGLE_STEP)
  assert.ok("sample" in changed)
  assert.equal(changed.sample.ms, original.sample.ms)
  assert.ok(changed.sample.velocity! > first.sample.velocity!)
  assert.ok(changed.sample.velocity! < original.sample.velocity!)
  const { samples } = await engine.physics.trace()
  assert.ok(changed.sample.velocity! > samples[FIRST_STEP + 1].velocity)
  await update({ resumeFrom })
  const repeated = await update(SINGLE_STEP)
  assert.ok("sample" in repeated)
  assert.deepEqual(repeated.sample, original.sample)
})
