import assert from "node:assert/strict"
import { test } from "node:test"
import { strFromU8, unzipSync } from "fflate"
import { Controls, createEnclosure, enclosure, SlideSim } from "../../examples/02-enclosure.ts"
import { threeMF } from "../../plugins/index.ts"
import { b, createEngine, definePlugin, runModes, type Infer } from "../../sdk/index.ts"
import { session } from "../../sdk/viewer.ts"

const MODEL = "3D/3dmodel.model"
const RELS = "_rels/.rels"
const TYPES = "[Content_Types].xml"
const PLATE = 1
const BASE64 = "base64"
const MM = 1_000
const XYZ = 3
const TRAVEL = 15
const EPSILON_MM = 1e-4
const SLIDE_STEP_MS = 1, SINGLE_STEP = 0
const SLIDE_NAMES = ["cover"], SLIDE_AXIS = [1,0,0]
const MODES = ["Live", "Baked"]
const RUN_MODE = "runMode"
const report = definePlugin({
  id: "report", label: "Left edge in mm", scope: "part",
  run: ({ part }) => String(Math.min(...part.triangles.filter((_, i) => i % XYZ === 0)) * MM),
})

test("slide UI opens live, exports the current step and bakes only on request", async () => {
  const engine = createEnclosure()
  const update = session(engine, [report])
  const query = { tool: report.id, part: PLATE, sample: 0 }
  let traces = 0, solves = 0
  const {trace,run} = engine.physics
  engine.physics.trace = limit => { ++traces; return trace(limit) }
  engine.physics.run = () => { ++solves; return run() }
  assert.deepEqual(engine.controls.runMode.options, MODES)
  assert.equal(engine.settings.runMode, runModes.live)
  assert.equal(runModes.baked, runModes.recorded)
  const scene = await update({autoStudy:true, solved:false})
  assert.ok("motion" in scene && scene.motion && "live" in scene.motion && scene.motion.live)
  assert.deepEqual(scene.motion.names, SLIDE_NAMES)
  assert.deepEqual(scene.motion.axis, SLIDE_AXIS)
  assert.equal(scene.motion.samples.length, 1)
  assert.equal(scene.motion.samples[0].ms, 0)
  const start = await update(query)
  assert.ok("message" in start)
  const step = await update({advanceMs:SINGLE_STEP})
  assert.ok("sample" in step && !step.done)
  assert.equal(step.sample.ms, SLIDE_STEP_MS)
  const current = await update(query)
  assert.ok("message" in current)
  assert.ok(Math.abs(Number(current.message) - Number(start.message) - step.sample.mm) < EPSILON_MM)
  assert.equal(traces, 0)
  assert.equal(solves, 0)
  const baked = await update({solved:true, timeline:true, values:{runMode:runModes.baked}})
  assert.ok("motion" in baked && baked.motion?.samples)
  assert.deepEqual(baked.motion.samples[1], step.sample)
  assert.equal(traces, 1)
  await assert.rejects(update({advanceMs:SINGLE_STEP}), RangeError)
  const resumed = await update({solved:true, timeline:true, values:{runMode:runModes.live}})
  assert.ok("motion" in resumed && resumed.motion && "live" in resumed.motion && resumed.motion.live)
  assert.equal(resumed.motion.samples[0].ms, 0)
  assert.equal(traces, 1)
})

test("custom slides without a run mode open live and keep playback settings out of CAD inputs", async () => {
  const defaults = createEnclosure().settings
  const controls = b.inputs({travel:Controls.travel})
  const model = (values: Infer<typeof controls>) => enclosure({...defaults,...values})
  const engine = createEngine({controls, model, physics:b.physics(model,SlideSim)})
  const update = session(engine)
  let traces = 0, solves = 0
  const {trace,run} = engine.physics
  engine.physics.trace = limit => { ++traces; return trace(limit) }
  engine.physics.run = () => { ++solves; return run() }
  const opened = await update({autoStudy:true,solved:false})
  assert.ok("motion" in opened && opened.motion && "live" in opened.motion && opened.motion.live)
  assert.deepEqual(opened.controls.find(c => c.key === RUN_MODE)?.options, MODES)
  const step = await update({advanceMs:SINGLE_STEP})
  assert.ok("sample" in step && step.sample.ms === SLIDE_STEP_MS)
  const timeline = {solved:true,timeline:true}
  await assert.rejects(update({...timeline,values:{runMode:MODES.length}}), RangeError)
  await assert.rejects(update({...timeline,values:{runMode:runModes.baked,travel:-1}}), RangeError)
  const edited = await update({...timeline,values:{travel:TRAVEL}})
  assert.ok("motion" in edited && edited.motion && "live" in edited.motion && edited.motion.live)
  assert.equal(traces, 0)
  assert.equal(solves, 0)
  const baked = await update({...timeline,values:{runMode:runModes.baked}})
  assert.ok("motion" in baked && baked.motion?.samples && baked.motion.samples.length > 1)
  assert.equal(traces, 1)
  assert.deepEqual(engine.settings, {travel:TRAVEL})
  const reset = await update({...timeline,reset:true})
  assert.ok("motion" in reset && reset.motion && "live" in reset.motion && reset.motion.live)
  assert.equal(traces, 1)
  await update({solved:true})
  assert.equal(solves, 1)
})

test("3MF stores closed solids as independent build items in millimetres", () => {
  const parts = createEnclosure().mesh()
  const bytes = threeMF(parts)
  const archive = unzipSync(bytes)
  assert.match(strFromU8(archive[RELS]), /Target="\/3D\/3dmodel.model"/)
  assert.match(strFromU8(archive[TYPES]), /Extension="model"/)
  const model = strFromU8(archive[MODEL])
  assert.match(model, /unit="millimeter"/)
  for (const [index, part] of parts.entries()) {
    assert.ok(model.includes('<object id="' + (index + 1) + '" name="' + part.path.join(" / ") + '"'))
    assert.ok(model.includes('<item objectid="' + (index + 1) + '"/>'))
  }
  assert.equal(model.match(/<triangle /g)?.length,
    parts.reduce((sum, p) => sum + p.triangles.length / (XYZ * 3), 0))
  assert.match(model, /<vertex x="40"/)
  const [frame] = parts
  const named = threeMF([{ ...frame, path: ['A<&"B>\x00'] }])
  assert.match(strFromU8(unzipSync(named)[MODEL]), /A&lt;&amp;&quot;B&gt;�/)
  assert.throws(() => threeMF([]))
})

test("plugin dispatch respects the displayed pose, reset and failed input rollback", async () => {
  const engine = createEnclosure()
  const update = session(engine, [report])
  const query = { tool: report.id, part: PLATE }
  const left = async () => {
    const reply = await update(query)
    assert.ok("message" in reply)
    return Number(reply.message)
  }
  const initial = await left()
  const scene = await update({ solved: true, values: { travel: TRAVEL } })
  assert.ok("parts" in scene)
  assert.deepEqual(scene.motion?.names, ["cover"])
  assert.ok(Math.abs(await left() - initial - TRAVEL) < EPSILON_MM)
  await assert.rejects(update({ values: { travel: -1 } }))
  assert.equal(engine.settings.travel, TRAVEL)
  const file = await update({ tool: "part.3mf", part: PLATE })
  assert.ok("data" in file && file.data)
  const direct = await session(engine)({ tool: "part.3mf", part: PLATE, solved: true })
  assert.ok("data" in direct && direct.data)
  const xml = (value: string) => strFromU8(unzipSync(Buffer.from(value, BASE64))[MODEL])
  assert.equal(xml(file.data), xml(direct.data))
  assert.equal(xml(file.data).match(/<object /g)?.length, 1)
  const recorded = await update({ solved: true, timeline: true, values: {runMode:runModes.baked} })
  assert.ok("parts" in recorded && recorded.motion?.samples)
  const sample = 1
  const progress = recorded.motion.samples[sample].mm
  assert.ok(progress > 0 && progress < TRAVEL)
  const snapshot = await update({ ...query, sample })
  assert.ok("message" in snapshot)
  assert.ok(Math.abs(Number(snapshot.message) - initial - progress) < EPSILON_MM)
  await assert.rejects(update({ ...query, sample: -1 }), /sample/)
  await update({ reset: true })
  await assert.rejects(update({ ...query, sample }), /sample/)
  assert.equal(await left(), initial)
  await assert.rejects(update({ tool: report.id }), /Select a part/)
  await assert.rejects(update({ tool: "unknown" }), /Unknown tool/)
  assert.throws(() => session(engine, [report, report]), /unique ID/)
})
