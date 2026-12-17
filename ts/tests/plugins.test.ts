import assert from "node:assert/strict"
import { test } from "node:test"
import { strFromU8, unzipSync } from "fflate"
import { createEnclosure } from "../examples/enclosure.ts"
import { threeMF } from "../plugins/index.ts"
import { definePlugin } from "../src/index.ts"
import { session } from "../viewer.ts"

const MODEL = "3D/3dmodel.model"
const RELS = "_rels/.rels"
const TYPES = "[Content_Types].xml"
const PLATE = 1
const BASE64 = "base64"
const MM = 1_000
const XYZ = 3
const TRAVEL = 15
const EPSILON_MM = 1e-4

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
  const report = definePlugin({
    id: "report", label: "Left edge in mm", scope: "part",
    run: ({ part }) => String(Math.min(...part.triangles.filter((_, i) => i % XYZ === 0)) * MM),
  })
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
  const recorded = await update({ solved: true, timeline: true })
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
