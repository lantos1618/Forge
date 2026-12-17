import assert from "node:assert/strict"
import { spawn } from "node:child_process"
import { once } from "node:events"
import { mkdtemp, rm, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { createInterface } from "node:readline"
import { test, type TestContext } from "node:test"
import { fileURLToPath } from "node:url"

const CLI = fileURLToPath(new URL("../agent.ts", import.meta.url))
const MODEL = new URL("../examples/enclosure.ts", import.meta.url)
const LEVER = fileURLToPath(new URL("../examples/lever.ts", import.meta.url))
const GRAB = { grab: [0, 90] }, DRAG = { drag: [60, 70] }, RELEASE = { release: true }
const HOLD_MS = 600, RETURN_MS = 300, SAMPLE_MS = 5, CONTACT_TOLERANCE = 1e-8
const CYCLE = [GRAB, DRAG, { ms: HOLD_MS }, RELEASE, { ms: RETURN_MS }]
const DEADLINE = { timeout: 15_000 }
const EOL = "\n"
const OVERSIZED = 65_537
const FIRST_FACET = 84, FACET_BYTES = 50
const TO_MM = 1_000

function start(t: TestContext, ...args: string[]) {
  const child = spawn(process.execPath, [CLI, ...args])
  t.after(() => { if (child.exitCode === null) child.kill() })
  const closed = once(child, "close")
  const input = child.stdin
  let diagnostics = ""
  child.stderr.setEncoding("utf8").on("data", text => { diagnostics += text })
  const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]()
  const send = (job: object) => input.write(JSON.stringify(job) + EOL)
  async function next() {
    const line = await lines.next()
    assert.equal(line.done, false, diagnostics)
    return JSON.parse(line.value)
  }
  async function finish() {
    const [status] = await closed
    assert.equal(status, 0, diagnostics)
    assert.equal((await lines.next()).done, true)
    return diagnostics
  }
  return { send, next, finish, input, closed }
}

test("agent streams before EOF, resets inputs and recovers from invalid and oversized rows", DEADLINE, async t => {
  const { input, send, next, finish } = start(t, "--jobs", "1")
  send({ id: "a", op: "resolve", values: { width: 120 } })
  const wide = await next()
  assert.equal(wide.id, "a")
  assert.equal(wide.result.bodies.cover.rotation.length, 4)
  assert.ok(Math.abs(wide.result.bodies.cover.translation[2]*TO_MM - 3) < 1e-5)
  input.write("not JSON\n" + "x".repeat(OVERSIZED) + "\r\n")
  send({ id: 1, op: "resolve", values: { width: 999 } })
  send({ id: 2, op: "stress", study: "constructor" })
  send({ id: 3, op: "unknown" })
  send({ id: "absent", op: "mechanism", actions: CYCLE })
  input.end(JSON.stringify({ id: 4, op: "resolve" }))
  for (const expected of [null, null, 1, 2, 3, "absent"]) {
    const row = await next()
    assert.equal(row.id, expected)
    assert.equal(row.ok, false)
    assert.ok(row.error)
  }
  const base = await next()
  assert.equal(base.id, 4)
  assert.ok(base.result.mass < wide.result.mass)
  await finish()
})

test("two native workers handle studies, packed meshes and plugin bytes", DEADLINE, async t => {
  const { send, next, finish, input } = start(t, "--jobs", "2")
  const jobs = [
    { op: "describe" }, { op: "physics" }, { op: "stress", study: "stop" },
    { op: "mesh" }, { op: "tool", tool: "stl", part: 0 }, { op: "trace", maxSamples: 2 },
  ]
  jobs.forEach((job, id) => send({ id, ...job }))
  input.end()
  const results: ReturnType<typeof JSON.parse>[] = []
  for (const _ of jobs) {
    const reply = await next()
    assert.equal(reply.ok, true, reply.error)
    assert.equal(results[reply.id], undefined)
    results[reply.id] = reply.result
  }
  await finish()
  const [description, motion, stress, mesh, output, trace] = results
  assert.ok(description.operations.includes("trace"))
  assert.equal(description.hasMechanism, false)
  assert.ok(!description.operations.includes("mechanism"))
  const { samples, ...traced } = trace
  assert.deepEqual(traced, motion)
  assert.equal(samples.length, 2)
  assert.equal(samples[0].time, 0)
  assert.equal(samples[1].time, motion.duration)
  assert.deepEqual(description.studies, ["stop"])
  assert.equal(description.parts[0].index, 0)
  assert.ok(description.tools.some((tool: { id: string }) => tool.id === "stl"))
  assert.equal(stress.force, motion.peakReactionForce)
  assert.equal(motion.position*TO_MM, 20)
  const triangles = Buffer.from(mesh.parts[0].triangles, "base64")
  const count = triangles.length / (9 * Float32Array.BYTES_PER_ELEMENT)
  assert.ok(count > 0)
  assert.equal(Buffer.from(output.data, "base64").length, FIRST_FACET + FACET_BYTES*count)
})

test("agent samples native lever contact and spring return, independently for each design", DEADLINE, async t => {
  const { send, next, finish, input } = start(t, "--model", LEVER, "--jobs", "1")
  send({ id: 1, op: "describe" })
  send({ id: 2, op: "mechanism", actions: CYCLE })
  send({ id: 3, op: "mechanism", actions: CYCLE, values: { clearance: 36 } })
  input.end()
  const description = (await next()).result
  assert.equal(description.hasMechanism, true)
  assert.ok(description.operations.includes("mechanism"))
  assert.ok(!description.operations.includes("trace"))
  const run = await next()
  assert.ok(run.ok, run.error)
  const { duration, samples } = run.result
  assert.equal(samples.length, 1 + (HOLD_MS + RETURN_MS)/SAMPLE_MS)
  assert.equal(samples[0].time, 0)
  assert.ok(samples[0].gap > 0)
  const held = samples[HOLD_MS/SAMPLE_MS]
  assert.equal(held.time, HOLD_MS/1_000)
  assert.ok(held.angle < 0 && held.travel > 0)
  assert.ok(Math.abs(held.gap) < CONTACT_TOLERANCE)
  assert.ok(held.contactForce > 0 && held.springForce < 0)
  assert.ok(held.contactTorque > 0 && held.grabTorque < 0)
  assert.equal(duration, (HOLD_MS + RETURN_MS)/1_000)
  assert.equal(samples.at(-1).time, duration)
  assert.equal(samples.at(-1).travel, 0)
  assert.equal(samples.at(-1).grabTorque, 0)
  const missed = await next()
  assert.ok(missed.ok, missed.error)
  for (const sample of missed.result.samples) {
    assert.equal(sample.contactForce, 0)
    assert.equal(sample.travel, 0)
  }
  await finish()
})

test("agent rejects malformed or excessive gestures and preserves the next request", DEADLINE, async t => {
  const { send, next, finish, input } = start(t, "--model", LEVER, "--jobs", "1")
  const wait = { ms: 1 }
  const invalid = [
    undefined, {}, [], [null], [GRAB], [DRAG, wait], [RELEASE, wait], [GRAB, GRAB, wait],
    [GRAB, { release: false }, wait], [{ grab: [0] }, wait], [{ grab: [0, "90"] }, wait],
    [GRAB, { drag: [1_001, 0] }, wait], [GRAB, { ms: 1, release: true }], [{ step: 1 }, wait],
    [{ ms: -1 }], [{ ms: 0 }], [{ ms: 0.5 }], [wait, { ms: 10_000 }], Array(129).fill(wait),
  ]
  invalid.forEach((actions, id) => send({ id, op: "mechanism", actions }))
  send({ id: "ready", op: "mechanism", actions: [{ ms: 7 }] })
  input.end()
  for (const id of invalid.keys()) {
    const row = await next()
    assert.equal(row.id, id)
    assert.equal(row.ok, false)
    assert.ok(row.error)
  }
  const ready = await next()
  assert.ok(ready.ok, ready.error)
  assert.deepEqual(ready.result.samples.map(({time}: {time: number}) => time), [0, 0.005, 0.007])
  assert.equal(ready.result.samples.at(-1).angle, 0)
  await finish()
})

test("a blocked plugin cannot hold back a different worker's reply", DEADLINE, async t => {
  const dir = await mkdtemp(join(tmpdir(), "forge-agent-"))
  t.after(() => rm(dir, { recursive: true, force: true }))
  const source = join(dir, "parallel.mjs"), gate = join(dir, "release")
  await writeFile(source, `
    import { existsSync } from "node:fs"
    import { setTimeout as wait } from "node:timers/promises"
    import { threadId } from "node:worker_threads"
    export { default } from ${JSON.stringify(MODEL.href)}
    console.log("loaded worker", threadId)
    export const plugins = [{
      id: "lane", label: "Thread", scope: "assembly",
      async run({ settings }) {
        if (settings.width === 100) while (!existsSync(${JSON.stringify(gate)})) await wait(10)
        return String(threadId)
      },
    }]
  `)
  const { send, next, input, finish } = start(t, "--jobs", "2", "--model", source)
  send({ id: "slow", op: "tool", tool: "lane", values: { width: 100 } })
  send({ id: "fast", op: "tool", tool: "lane" })
  const first = await next()
  assert.equal(first.id, "fast")
  await writeFile(gate, "")
  input.end()
  const second = await next()
  assert.equal(second.id, "slow")
  assert.notEqual(first.result.message, second.result.message)
  assert.match(await finish(), /loaded worker/)
})
