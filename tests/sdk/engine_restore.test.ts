import assert from "node:assert/strict"
import {test} from "node:test"
import create from "../../examples/08-engine.ts"
import {CYCLE_DEG,engineSteps,exhaustStartDeg} from "../../sdk/EngineCycle.ts"
import {session} from "../../sdk/viewer.ts"

const crankAngleDeg=exhaustStartDeg, midExhaust=32, sampleCount=100
const pulse=0, estimated=1, air=2, audioRate=1, advanceMs=1.137
const ambient=100000, compression=290, expansion=420, heatOff=0
const dragDeg=15, stopRpm=0

function next<T>(frames:Iterator<T>) {
  const frame=frames.next()
  assert.ok(!frame.done)
  return frame.value
}

test("a 3D exhaust checkpoint reproduces every field, permits independent forks and accounts for rebore work",()=>{
  const model=create()
  model.set({crankAngleDeg})
  const live=model.live()!
  assert.throws(()=>live.checkpoint())
  const first=next(live.frames), initial=live.checkpoint()
  assert.deepEqual(next(initial.restore().frames),first)
  for (let i=1;i<midExhaust;++i) next(live.frames)
  const start=next(live.frames), saved=live.checkpoint()
  assert.ok(start.probePa && start.outletPa!>ambient && start.exhaustKg>0)
  assert.ok(saved.bytes>start.probePa.byteLength)
  const expected=Array.from({length:sampleCount},()=>next(live.frames))
  const branch=saved.restore()
  assert.deepEqual(next(branch.frames),start)
  const copy=branch.checkpoint!().restore()
  next(copy.frames).probePa!.fill(0)
  for (const frame of expected) assert.deepEqual(next(branch.frames),frame)
  const edited=saved.restore()
  assert.deepEqual(next(edited.frames),start)
  model.set({bore:model.controls.bore.min})
  const changed=next(edited.frames)
  assert.equal(changed.probePa?.[0],start.probePa.at(-1))
  assert.ok("resizeGasJ" in changed && Number(changed.resizeGasJ)>0)
  assert.notEqual(changed.pressureBar,expected[0].pressureBar)
  assert.ok(changed.ms>start.ms)
})

test("restoring after a spark setting change keeps the trapped charge's latched ignition",()=>{
  const model=create()
  model.set({crankAngleDeg:compression,exhaust:estimated})
  const live=model.live()!
  const start=next(live.frames)
  model.set({heatJ:heatOff})
  next(live.frames)
  const saved=live.checkpoint()
  const expected=Array.from({length:expansion-compression},()=>next(live.frames))
  assert.ok(expected.at(-1)!.heatJ>start.heatJ)
  const branch=saved.restore()
  next(branch.frames)
  for (const frame of expected) assert.deepEqual(next(branch.frames),frame)
})

test("a stopped crank restores handle slip, energy and direction of the next pull",()=>{
  const model=create()
  model.set({exhaust:estimated})
  const spec=model.specification(), start=model.settings.crankAngleDeg
  const grip={targetDeg:start}
  const solver=engineSteps(spec,start,Infinity,grip)
  let held=next(solver)
  for (let i=0;i<CYCLE_DEG && held.rpm>stopRpm;++i) held=next(solver)
  assert.equal(held.rpm,stopRpm)
  const restored=engineSteps(spec,start,Infinity,grip,solver.checkpoint())
  assert.deepEqual(next(restored),held)
  assert.deepEqual(next(restored),next(solver))
  grip.targetDeg+=dragDeg
  const pulled=next(solver)
  assert.ok(pulled.rpm>stopRpm)
  assert.deepEqual(next(restored),pulled)
})

test("branching at a fractional audio boundary reproduces the PCM and physical output in each mode",async()=>{
  for (const exhaust of [pulse,estimated,air]) {
    const engine=create(), update=session(engine)
    await update({autoStudy:true,values:{crankAngleDeg,exhaust}})
    const request={advanceMs,audioRate}
    const first=await update(request)
    assert.ok("sample" in first && first.checkpoint)
    const expected=await update(request)
    assert.ok("sample" in expected && expected.sample.audioPCM)
    const resumeFrom=first.checkpoint.id
    await update({resumeFrom})
    const repeated=await update(request)
    assert.ok("sample" in repeated)
    assert.deepEqual(repeated.sample,expected.sample)
    await update({resumeFrom,values:{loadMilliNm:engine.controls.loadMilliNm.max}})
    const changed=await update(request)
    assert.ok("sample" in changed)
    assert.ok(changed.sample.ms>first.sample.ms)
    assert.ok("rpm" in changed.sample && "rpm" in expected.sample)
    assert.notEqual(changed.sample.rpm,expected.sample.rpm)
  }
})
