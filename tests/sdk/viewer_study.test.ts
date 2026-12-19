import assert from "node:assert/strict"
import { test } from "node:test"
import createBurstDisk from "../../examples/06-burst-disk.ts"
import { definePlugin,runModes } from "../../sdk/index.ts"
import { session } from "../../sdk/viewer.ts"

const COVER="cover", FORMAT="base64", MM_PER_M=1e3, RATE=0.001
const snapshot=definePlugin({
  id:"mesh",label:"Part geometry",scope:"part",
  run:({part})=>{
    const {triangles}=part
    const packed=Buffer.from(triangles.buffer,triangles.byteOffset,triangles.byteLength).toString(FORMAT)
    // Plugins own their snapshots. A second export must be unaffected.
    triangles.fill(0)
    return packed
  },
})

test("the native disk timeline transfers the deformed cover, its diagnostics and exportable geometry",async()=>{
  const study=createBurstDisk(), update=session(study,[snapshot])
  const scene=await update({autoStudy:true,solved:false,values:{runMode:runModes.recorded}})
  assert.ok("parts" in scene && scene.hasPhysics && scene.motion && "playbackScale" in scene.motion)
  assert.match(scene.materialLabel!,/Illustrative aluminium/)
  const index=scene.parts.findIndex(p=>p.path[0]===COVER)
  assert.ok(index>=0)
  assert.equal(scene.motion.playbackScale,RATE)
  assert.deepEqual(scene.motion.readouts?.map(r=>r.field),
    ["pressureBar","temperatureK","maxZ","maxSpeed","peakStress","torn","sheared","openingArea"])
  assert.equal(scene.motion.readouts?.find(r=>r.field==="maxZ")?.scale,MM_PER_M)
  assert.equal(scene.motion.readouts?.find(r=>r.field==="peakStress")?.scale,1e-6)
  assert.equal(scene.motion.readouts?.find(r=>r.field==="openingArea")?.scale,MM_PER_M**2)
  assert.ok(scene.motion.audioWav && scene.motion.audioLabel)
  const reference=study.resolve().parts.chamber.parts
  assert.equal(scene.motion.housing?.capMM,reference.bottom.depth)
  assert.equal(scene.motion.housing?.youngPa,reference.liner.mat!.youngsModulus)
  assert.equal(scene.motion.audioScale,RATE)
  const frames=study.frames(), samples=scene.motion.samples
  const failed=frames.findIndex(s=>s.torn>0 && s.sheared>0)
  assert.ok(failed>0)
  assert.equal(samples.length,frames.length)
  for (const i of [0,failed,samples.length-1,failed]) {
    assert.equal(samples[i].ms,frames[i].ms)
    assert.equal(samples[i].pressureBar,frames[i].pressureBar)
    assert.equal(samples[i].mm,frames[i].maxZ*MM_PER_M)
    for (const {field} of scene.motion.readouts!) assert.ok(Number.isFinite(samples[i][field]))
    assert.ok(Math.abs(samples[i].maxSpeed!-frames[i].maxSpeed)<1e-5)
    const cover=samples[i].replacement
    assert.deepEqual(cover?.path,[COVER])
    assert.ok(cover?.triangles && cover.stressRatios)
    assert.equal(Buffer.from(cover.triangles,FORMAT).length,3*Buffer.from(cover.stressRatios,FORMAT).length)
    assert.deepEqual(await update({tool:snapshot.id,part:index,sample:i}),{message:cover.triangles})
    assert.deepEqual(await update({tool:snapshot.id,part:0,sample:i}),{message:scene.parts[0].triangles})
  }
  const design=await update({solved:false})
  assert.ok("parts" in design && !design.motion)
  assert.deepEqual(await update({tool:snapshot.id,part:index}),{message:scene.parts[index].triangles})
  await assert.rejects(update({tool:snapshot.id,part:index,sample:failed}),RangeError)
})
