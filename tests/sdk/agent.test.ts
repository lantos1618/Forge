import assert from "node:assert/strict"
import { spawn } from "node:child_process"
import { once } from "node:events"
import { mkdtemp, rm, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { createInterface } from "node:readline"
import { test, type TestContext } from "node:test"
import { fileURLToPath } from "node:url"
import { AirChannel, Axis, airCell, u, type MechanismState } from "../../sdk/index.ts"

const CLI = fileURLToPath(new URL("../../sdk/agent.ts", import.meta.url))
const MODEL = new URL("../../examples/02-enclosure.ts", import.meta.url)
const BUILDERS = new URL("../../sdk/index.ts", import.meta.url)
const LEVER = fileURLToPath(new URL("../../examples/04-lever.ts", import.meta.url))
const QEV = fileURLToPath(new URL("../../examples/07-qev.ts", import.meta.url))
const DYNAMIC_STUDIES = {
  engine: new URL("../../examples/08-engine.ts", import.meta.url),
  "burst-disk": new URL("../../examples/06-burst-disk.ts", import.meta.url),
}
const FILL_MS = 18, VENT_MS = 2, REFILL_MS = 1
const CPU = "cpu", COUPLED = "coupled"
const MASS_RELATIVE_TOLERANCE = {cpu:1e-10, metal:1e-6, coupled:1e-6} as const
const VALVE_CYCLE = [{ms:FILL_MS}, {supply:false}, {ms:VENT_MS}, {supply:true}, {ms:REFILL_MS}]
const GRAB = { grab: { body:"lever", point:[0,90,30] } }, DRAG = { drag:[60,70,30] }, RELEASE = { release:true }
const HOLD_MS = 600, RETURN_MS = 300, SAMPLE_MS = 5, RETURN_TOLERANCE_M = 1e-5
const FREE_MOVE = [{grab:{body:"cube",point:[0,0,25]}},{drag:[0,0,8]},{ms:200}]
const HIT_Z_MM = -10, FREE_Z_MM = -17, CONTACT_TOLERANCE_MM = 0.2, Z = 2
const CYCLE = [GRAB, DRAG, { ms: HOLD_MS }, RELEASE, { ms: RETURN_MS }]
const DEADLINE = { timeout: 15_000 }
const EOL = "\n"
const OVERSIZED = 65_537
const FIRST_FACET = 84, FACET_BYTES = 50
const TO_MM = 1_000
const CELL_GRID = {width:7, depth:5, spacing:u.m(0.5),
  first:[u.m(1),u.m(2),u.m(3)], axes:[Axis.Y,Axis.Z,Axis.X]} as const
const CELL_XYZ = [1,2,3] as const
const CELL_SAMPLE = [102000,-3,5,7,1.25]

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

test("agents compare independent reactive and inert wave histories", DEADLINE, async t=>{
  const {send,input,next,finish}=start(t,"--jobs","1")
  send({id:0,op:"wave",cells:200})
  send({id:1,op:"wave",cells:200,reactive:false})
  input.end()
  const on=await next(), off=await next()
  assert.ok(on.ok && off.ok)
  assert.deepEqual(on.result.frames[0], off.result.frames[0])
  assert.ok(on.result.frames.at(-1).front>off.result.frames.at(-1).front)
  await finish()
})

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
  assert.equal(description.mechanism, undefined)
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
  assert.equal(description.mechanism.coils[0].name,"returnSpring")
  assert.equal(description.mechanism.coils[0].method,"beam")
  assert.deepEqual(description.mechanism.bodies, [
    {name:"frame",fixed:true}, {name:"carriage",fixed:false}, {name:"lever",fixed:false},
  ])
  assert.deepEqual(description.mechanism.joints, [
    {name:"pivot",kind:"hinge",a:"frame",b:"lever"},
    {name:"guide",kind:"slide",a:"frame",b:"carriage"},
  ])
  assert.ok(description.operations.includes("mechanism"))
  assert.ok(!description.operations.includes("trace"))
  const run = await next()
  assert.ok(run.ok, run.error)
  const { duration, samples } = run.result
  assert.equal(samples.length, 1 + (HOLD_MS + RETURN_MS)/SAMPLE_MS)
  assert.equal(samples[0].time, 0)
  assert.deepEqual(samples[0].contacts, [])
  const held = samples[HOLD_MS/SAMPLE_MS]
  assert.equal(held.time, HOLD_MS/1_000)
  assert.ok(held.joints.pivot.position < 0 && held.joints.guide.position > 0)
  assert.ok(held.joints.guide.springForce < 0)
  assert.ok(held.coils.returnSpring.stress>0)
  assert.ok(samples.at(-1).coils.returnSpring.peakStress>=held.coils.returnSpring.stress)
  assert.ok(held.bodies.carriage.translation[0] > 0)
  assert.equal(held.bodies.lever.rotation.length, 4)
  assert.ok(samples.some((sample: MechanismState) => sample.contacts.some(({a,b}) =>
    [a,b].some(path => path.join("/") === "lever/pin") && [a,b].some(path => path.join("/") === "carriage"))))
  assert.equal(duration, (HOLD_MS + RETURN_MS)/1_000)
  assert.equal(samples.at(-1).time, duration)
  assert.ok(Math.abs(samples.at(-1).joints.guide.position) < RETURN_TOLERANCE_M)
  const missed = await next()
  assert.ok(missed.ok, missed.error)
  for (const sample of missed.result.samples) {
    assert.deepEqual(sample.contacts, [])
    assert.ok(Math.abs(sample.joints.guide.position) < RETURN_TOLERANCE_M)
  }
  await finish()
})

test("airCell maps rotated grid positions to world SI and preserves world velocities", () => {
  const { width,depth } = CELL_GRID
  const field = new Float32Array(AirChannel.stride*width*width*depth)
  const [x,y,z] = CELL_XYZ
  field.set(CELL_SAMPLE,AirChannel.stride*(x+y*width+z*width**2))
  const air = {grid:CELL_GRID,field}
  assert.deepEqual(airCell(air,x,y,z), {
    position:[2.5,2.5,4], pressure:102000, velocity:[-3,5,7], density:1.25, solid:false,
  })
  assert.equal(airCell(air,0,0,0).solid,true)
  assert.throws(()=>airCell(air,width,y,z),RangeError)
  assert.throws(()=>airCell(air,x,y,depth),RangeError)
  assert.throws(()=>airCell(air,x,y/width,z),RangeError)
})

test("agent captures valve back pressure and free-air mass balance without sending the cell field", DEADLINE, async t => {
  const { send, next, finish, input } = start(t, "--model", QEV, "--jobs", "1")
  send({ id:"catalog", op:"describe" })
  send({ id:"invalid", op:"mechanism", actions:[{supply:"false"}, {ms:VENT_MS}] })
  send({ id:"cycle", op:"mechanism", actions:VALVE_CYCLE })
  input.end()
  const catalog = await next()
  assert.ok(catalog.ok, catalog.error)
  const valve = catalog.result.mechanism.quickExhaust
  assert.equal(valve.pilot,"pilot")
  assert.equal(valve.cylinder,"cylinder")
  const {width, depth, spacing} = valve.outlet
  assert.ok(width>0 && depth>0 && spacing>0)
  const invalid = await next()
  assert.equal(invalid.ok, false)
  assert.match(invalid.error, /boolean/)
  const cycle = await next()
  assert.ok(cycle.ok, cycle.error)
  const { samples } = cycle.result
  const charged = samples[Math.ceil(FILL_MS/SAMPLE_MS)], vented = samples.at(-2), refill = samples.at(-1)
  assert.equal(charged.quickExhaust.supplying, true)
  assert.ok(charged.joints.cylinder.pressure > samples[0].joints.cylinder.pressure)
  assert.equal(vented.quickExhaust.supplying, false)
  assert.ok(vented.joints.pilot.pressure < charged.joints.pilot.pressure)
  assert.ok(vented.joints.cylinder.pressure < charged.joints.cylinder.pressure)
  assert.ok(vented.bodies.sheet.translation[Z] > charged.bodies.sheet.translation[Z])
  assert.ok(vented.quickExhaust.exhaustFlow > 0 && vented.quickExhaust.peakVentFlow > 0)
  const air = vented.air
  assert.equal(air.grid.width,width)
  assert.equal(air.grid.depth,depth)
  assert.equal(air.grid.spacing,u.mm(spacing))
  assert.ok(air.peakSpeed>0 && air.outletPressure>0 && air.peakPressure>air.ambient)
  assert.ok(air.portMass>charged.air.portMass && air.mass>0 && air.initialMass>0)
  const massResidual = air.mass-air.initialMass-air.portMass+air.boundaryMass
  const backend: keyof typeof MASS_RELATIVE_TOLERANCE = air.backend
  assert.ok(Object.hasOwn(MASS_RELATIVE_TOLERANCE,backend))
  assert.ok(air.transportSteps>0 && !!air.device && air.gpuSeconds>=0)
  assert.equal(air.submissions>0,backend!==CPU)
  assert.equal(air.rigidSteps>0,backend===COUPLED)
  assert.equal(air.chamberSteps>0,backend===COUPLED)
  assert.ok(air.contactSteps>0)
  assert.ok(Math.abs(massResidual)<MASS_RELATIVE_TOLERANCE[backend]*air.initialMass)
  assert.ok(!("field" in air))
  assert.equal(refill.quickExhaust.supplying, true)
  assert.ok(refill.joints.cylinder.position < charged.joints.cylinder.position)
  assert.ok(refill.quickExhaust.inletFlow > 0 && refill.joints.pilot.pressure > vented.joints.pilot.pressure)
  await finish()
})

test("two workers discover a Z collision or pass freely from geometry alone", DEADLINE, async t => {
  const dir = await mkdtemp(join(tmpdir(), "forge-contact-"))
  t.after(() => rm(dir, { recursive: true, force: true }))
  const source = join(dir, "cube.mjs")
  await writeFile(source, `
    import { b, createEngine, Mate, u } from ${JSON.stringify(BUILDERS.href)}
    const mat = b.material({density:u.kgPerM3(2700), youngsModulus:u.GPa(69), poissonsRatio:0.33,
      yieldStrength:u.MPa(250), friction:0.1, restitution:0.1, color:"#333333"})
    const controls = b.inputs({offset:b.mm(0).range(0,42)})
    function model({offset}) {
      const pad = b.rect(32,32).extrude(10).material(mat).at(offset,0,0)
      const cube = b.rect(10,10).extrude(10).material(mat).at(0,0,20)
      return b.assembly({pad,cube}).resolve(p => [Mate.fix(p.pad)])
    }
    export default () => createEngine({model, controls, mechanism:() => ({})})
  `)
  const {send,next,finish,input} = start(t,"--model",source,"--jobs","2")
  for (const offset of [0,42]) send({id:offset,op:"mechanism",values:{offset},actions:FREE_MOVE})
  input.end()
  const results = new Map<number, MechanismState[]>()
  for (let i=0; i<2; i++) {
    const reply = await next()
    assert.ok(reply.ok, reply.error)
    results.set(reply.id, reply.result.samples)
  }
  await finish()
  const hit = results.get(0)!, free = results.get(42)!
  assert.deepEqual(hit[0].joints,{})
  assert.ok(hit.some(sample => sample.contacts.some(c => Math.abs(c.normal[Z])>0.99 &&
      Math.abs(c.point[Z]*TO_MM-10) < CONTACT_TOLERANCE_MM && Number.isFinite(c.depth))))
  assert.ok(free.every(sample => sample.contacts.length===0))
  assert.ok(Math.abs(hit.at(-1)!.bodies.cube.translation[Z]*TO_MM-HIT_Z_MM) < CONTACT_TOLERANCE_MM)
  assert.ok(Math.abs(free.at(-1)!.bodies.cube.translation[Z]*TO_MM-FREE_Z_MM) < CONTACT_TOLERANCE_MM)
})

test("agent rejects malformed or excessive gestures and preserves the next request", DEADLINE, async t => {
  const { send, next, finish, input } = start(t, "--model", LEVER, "--jobs", "1")
  const wait = { ms: 1 }
  const invalid = [
    [{supply:false}, wait],
    undefined, {}, [], [null], [GRAB], [DRAG, wait], [RELEASE, wait], [GRAB, GRAB, wait],
    [GRAB, { release: false }, wait], [{ grab: [0,90] }, wait],
    [{ grab: {body:"frame",point:[0,0,0]} }, wait], [{ grab: {body:"missing",point:[0,0,0]} }, wait],
    [{ grab: {body:"lever",point:[0,90]} }, wait], [{ grab: {body:"lever",point:[0,90,"30"]} }, wait],
    [{ grab: { ...GRAB.grab, extra:1 } }, wait], [GRAB, {drag:[0,0]}, wait],
    [GRAB, { drag: [0,0,-1_001] }, wait], [GRAB, { ms: 1, release: true }], [{ step: 1 }, wait],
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
  assert.equal(ready.result.samples.at(-1).joints.pivot.position, 0)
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

for (const [study,path] of Object.entries(DYNAMIC_STUDIES)) {
  test("agent inspects "+study+" diagnostics without sending mesh or pose buffers",DEADLINE,async t=>{
    const file=fileURLToPath(path)
    const {input,send,next,finish}=start(t,"--jobs","1","--model",file)
    send({id:0,op:"describe"})
    send({id:1,op:"trace",maxSamples:1})
    send({id:2,op:"trace",maxSamples:17})
    input.end()
    const info=await next()
    assert.ok(info.result.operations.includes("trace"))
    assert.ok(!info.result.operations.includes("physics"))
    assert.equal((await next()).ok,false)
    const trace=await next()
    assert.ok(trace.ok,trace.error)
    const {duration,samples}=trace.result
    assert.ok(samples.length<=17 && samples.length>2)
    assert.equal(samples[0].time,0)
    assert.equal(samples.at(-1).time,duration)
    assert.ok(samples.some((s:{pressureBar:number})=>s.pressureBar>1))
    for (const sample of samples) {
      assert.ok(!("poses" in sample || "replacement" in sample))
      if (study==="engine") assert.ok(sample.rpm>0)
      else assert.ok(Number.isFinite(sample.peakStress))
    }
    await finish()
  })
}
