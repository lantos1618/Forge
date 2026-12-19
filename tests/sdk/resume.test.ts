import assert from "node:assert/strict"
import {test} from "node:test"
import createEngine from "../../examples/08-engine.ts"
import createDisk from "../../examples/06-burst-disk.ts"
import createEnclosure from "../../examples/02-enclosure.ts"
import {session} from "../../sdk/viewer.ts"
import {LiveHistory} from "../../sdk/LiveHistory.ts"
import {runModes} from "../../sdk/StudyPlayback.ts"

const step={advanceMs:0}, exhaust={crankAngleDeg:525}, interval={advanceMs:2.222,audioRate:1}
const changedThrottle=67, lowBrake=100, bigBore=32, bigRadiusM=0.016
const invalidThrottle=-1, newStroke=26, forceN=15, earlyStep=5, lastStep=24, sparkOff=0
const oversized=100*1024*1024, expired=/no longer available/
const updateLive={solved:true,timeline:true}

async function advance(update:ReturnType<typeof session>,tick:{advanceMs:number;audioRate?:number}=step) {
  const result=await update(tick)
  assert.ok("sample" in result && result.checkpoint)
  return {...result,checkpoint:result.checkpoint}
}

test("restoring mid-exhaust reproduces the next timed frame and PCM, and invalidates only the old future",async()=>{
  const model=createEngine(), update=session(model)
  const scene=await update({autoStudy:true,values:exhaust})
  assert.ok("motion" in scene && scene.checkpoint)
  const first=await advance(update,interval)
  const future=await advance(update,interval)
  assert.ok(future.sample.audioPCM)
  await update({...updateLive,values:{throttlePct:changedThrottle}})
  const resumeFrom=first.checkpoint.id
  await assert.rejects(update({resumeFrom,values:{throttlePct:invalidThrottle}}),RangeError)
  await assert.rejects(update({resumeFrom,values:{stroke:newStroke}}),RangeError)
  assert.equal(model.settings.throttlePct,changedThrottle)
  const accepted=await update({resumeFrom})
  assert.ok("restored" in accepted && accepted.restored===resumeFrom)
  assert.equal(model.settings.throttlePct,first.checkpoint.inputs.throttlePct)
  const same=await advance(update,interval)
  assert.deepEqual(same.sample,future.sample)
  assert.equal(same.steps,future.steps)
  assert.ok(same.checkpoint.id>future.checkpoint.id)
  await assert.rejects(update({resumeFrom:future.checkpoint.id}),expired)
  const resize=await update({resumeFrom,values:{bore:bigBore}})
  assert.ok("restored" in resize && resize.geometry)
  const branch=await advance(update,interval)
  assert.ok(branch.sample.ms>first.sample.ms)
  assert.equal(branch.sample.gas?.[2],bigRadiusM)
  assert.notEqual(branch.sample.pressureBar,future.sample.pressureBar)
  await update({resumeFrom:scene.checkpoint.id})
  assert.deepEqual((await advance(update,interval)).sample,first.sample)
  await update({reset:true,timeline:true,solved:true})
  await assert.rejects(update({resumeFrom}),expired)
})

test("a source default edit branches the running owner, using other inputs from the selected frame",async()=>{
  const engine=createEngine(), update=session(engine)
  await update({autoStudy:true})
  const past=await advance(update)
  const future=await advance(update)
  await update({...updateLive,values:{throttlePct:changedThrottle}})
  const unchanged=await update.preview(createEngine(),[],past.checkpoint.id)
  assert.equal(unchanged.restored,undefined)
  const candidate=createEngine()
  candidate.set({loadMilliNm:lowBrake})
  const edited=await update.preview(candidate,[],past.checkpoint.id)
  assert.equal(edited.restored,past.checkpoint.id)
  assert.equal(engine.settings.loadMilliNm,lowBrake)
  assert.equal(engine.settings.throttlePct,past.checkpoint.inputs.throttlePct)
  const branch=await advance(update)
  assert.ok(branch.sample.ms>past.sample.ms)
  assert.notDeepEqual(branch.sample,future.sample)
  await assert.rejects(update({resumeFrom:future.checkpoint.id}),expired)
})

test("a disk branch stops remaining heat without replaying the spark or resetting the disk",async()=>{
  const update=session(createDisk())
  await update({autoStudy:true})
  let start=await advance(update)
  for (let i=1;i<earlyStep;i++) start=await advance(update)
  const run=async()=>{
    let end=await advance(update)
    for (let i=earlyStep+1;i<lastStep;i++) end=await advance(update)
    return end.sample
  }
  const original=await run()
  await update({resumeFrom:start.checkpoint.id})
  assert.deepEqual(await run(),original)
  await update({resumeFrom:start.checkpoint.id,values:{spark:sparkOff}})
  const changed=await run()
  assert.equal(changed.ms,original.ms)
  assert.notEqual(changed.pressureBar,original.pressureBar)
  assert.notEqual(changed.replacement?.triangles,original.replacement?.triangles)
})

test("a guided slide resumes physical motion at the selected tick and baked frames cannot branch",async()=>{
  const update=session(createEnclosure())
  await update({autoStudy:true})
  const start=await advance(update), future=await advance(update)
  const resumeFrom=start.checkpoint.id
  await update({resumeFrom})
  assert.deepEqual((await advance(update)).sample,future.sample)
  await update({resumeFrom,values:{driveN:forceN}})
  const changed=await advance(update)
  assert.equal(changed.sample.ms,future.sample.ms)
  assert.notEqual(changed.sample.velocity,future.sample.velocity)
  await update({...updateLive,values:{runMode:runModes.baked}})
  await assert.rejects(update({resumeFrom}),RangeError)
})

test("solver storage evicts old frames, keeps the newest and never aliases a stale ticket",()=>{
  const history=new LiveHistory()
  const saved={ms:0,targetMs:0,inputs:{},state:{bytes:oversized,restore:()=>assert.fail()}}
  const first=history.save(saved), last=history.save(saved)
  assert.equal(last.oldest,last.id)
  assert.throws(()=>history.get(first.id),expired)
  assert.equal(history.get(last.id),saved)
  history.clear()
  assert.ok(history.save(saved).id>last.id)
})
