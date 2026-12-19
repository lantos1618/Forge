import assert from "node:assert/strict"
import { readFile } from "node:fs/promises"
import { fileURLToPath } from "node:url"
import { test } from "node:test"
import createEngineStudy from "../../examples/08-engine.ts"
import createArm from "../../examples/01-loaded-arm.ts"
import { StudyKind } from "../../sdk/index.ts"
import { importPreview } from "../../sdk/SourcePreview.ts"
import { session } from "../../sdk/viewer.ts"

const enginePath=fileURLToPath(new URL("../../examples/08-engine.ts",import.meta.url))
const armPath=fileURLToPath(new URL("../../examples/01-loaded-arm.ts",import.meta.url))
const encoding="utf8", frameMs=3, step={advanceMs:0}, radius=2, mmToRadius=1/2000
const initialBore="bore:b.mm(30)", changedBore="bore:b.mm(32)"
const initialStroke="stroke:b.mm(28)", changedStroke="stroke:b.mm(26)"
const initialLoad="loadN:b.count(380", changedLoad="loadN:b.count(190"
const throttle=67, smallerBore=28, largerBore=32, unsupported=/rebuild/
const halfLoad=190, tolerance=1e-8

test("editor updates live CAD and retained solver inputs atomically across invalid drafts",async()=>{
  const text=await readFile(enginePath,encoding)
  const model=createEngineStudy(), update=session(model)
  const scene=await update({autoStudy:true,values:{throttlePct:throttle}})
  assert.ok("motion" in scene && scene.motion?.kind===StudyKind.Dynamic && scene.crankHandle)
  const start=await update({advanceMs:frameMs})
  assert.ok("sample" in start && start.steps>0 && start.solveMs>0)
  const preview=async (source:string)=>{
    const module=await importPreview(enginePath,enginePath,source)
    return update.preview(module.default())
  }
  const edit=await preview(text.replace(initialBore,changedBore))
  assert.notEqual(edit.geometry.grams,scene.grams)
  assert.equal(edit.controls.find(c=>c.key==="throttlePct")?.value,throttle)
  assert.equal(model.settings.bore,largerBore)
  const next=await update(step)
  assert.ok("sample" in next && next.sample.ms>start.sample.ms)
  assert.equal(next.sample.gas?.[radius],largerBore*mmToRadius)
  await assert.rejects(preview(text+"\nconst ="),SyntaxError)
  await assert.rejects(preview(text.replace(initialStroke,changedStroke)),unsupported)
  const more=await update(step)
  assert.ok("sample" in more && more.sample.ms>next.sample.ms)
  assert.equal(more.sample.gas?.[radius],largerBore*mmToRadius)
  const slider=await update({solved:true,timeline:true,values:{bore:smallerBore}})
  assert.ok("liveEdit" in slider && slider.geometry)
  const last=await update(step)
  assert.ok("sample" in last && last.sample.ms>more.sample.ms)
  assert.equal(last.sample.gas?.[radius],smallerBore*mmToRadius)
  assert.equal(await readFile(enginePath,encoding),text)
})

test("the editor recomputes static equilibrium without introducing a playback clock",async()=>{
  const text=await readFile(armPath,encoding)
  const update=session(createArm())
  const scene=await update({autoStudy:true})
  assert.ok("motion" in scene && scene.motion && "live" in scene.motion)
  const full=scene.motion.samples[0]
  assert.ok(full.solveMs && !full.cached)
  const module=await importPreview(armPath,armPath,text.replace(initialLoad,changedLoad))
  const preview=await update.preview(module.default())
  assert.equal(preview.motion?.kind,StudyKind.Equilibrium)
  const reduced=preview.motion?.samples[0]
  assert.ok(reduced?.solveMs && !reduced.cached)
  assert.equal(reduced.ms,0)
  assert.equal(reduced.loadN,halfLoad)
  assert.ok(Math.abs(reduced.mm*2-full.mm)<tolerance)
  assert.equal(reduced.resolution,full.resolution)
})
