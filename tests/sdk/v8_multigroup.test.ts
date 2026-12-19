import assert from "node:assert/strict"
import {test} from "node:test"
import create, {pitchesMM} from "../../examples/09-v8.ts"
import {engineGas} from "../../sdk/EngineCycle.ts"
import {outletStream} from "../../sdk/ExhaustSound.ts"
import {manifoldBackends} from "../../sdk/Manifold.ts"
import {v8Steps, type V8Frame, type V8Spec} from "../../sdk/V8Cycle.ts"

const groups=8, endMs=12.733
type Solver=ReturnType<typeof v8Steps>

function metalTest(name:string,run:(spec:V8Spec)=>void) {
  test(name,t=>{
    const {FORGE_V8_SPLIT,FORGE_V8_GROUPS}=process.env
    delete process.env.FORGE_V8_SPLIT
    try {
      const model=create()
      model.set({initialRpm:4403,throttlePct:97,loadNm:15,
        manifoldBackend:manifoldBackends.indexOf("metal"),airPitch:pitchesMM.indexOf(9.83)})
      run(model.specification())
    } catch (error) {
      if (!(error instanceof Error) || !/Metal unavailable for 3D exhaust/.test(error.message)) throw error
      t.skip(error.message)
    } finally {
      if (FORGE_V8_SPLIT!==undefined) process.env.FORGE_V8_SPLIT=FORGE_V8_SPLIT
      if (FORGE_V8_GROUPS===undefined) delete process.env.FORGE_V8_GROUPS
      else process.env.FORGE_V8_GROUPS=FORGE_V8_GROUPS
    }
  })
}

// Drain only the steps up to the first crossing. These deadlines fall
// between both crank steps and 48 kHz microphone samples.
function advance(solver:Solver,deadline:number,count:number) {
  assert.equal(solver.cells,5218)
  assert.equal(solver.backend,"metal")
  solver.setTargetMs(deadline)
  const frames:V8Frame[]=[]
  const before=solver.profile!()
  for (;;) {
    const next=solver.next()
    assert.ok(!next.done && solver.batched())
    const frame=next.value
    frames.push(frame)
    if (frame.ms>=deadline) {
      assert.ok(frame.ms-frame.intervalMs<deadline)
      break
    }
  }
  const after=solver.profile!()
  assert.ok("v8Groups" in after)
  assert.equal(after.v8Groups,count)
  assert.ok(after.substeps-before.substeps>frames.length)
  assert.ok(after.submissions>before.submissions)
  const dispatches=after.v8Dispatches-before.v8Dispatches
  if (count===1) assert.equal(dispatches,after.submissions-before.submissions)
  else assert.ok(dispatches>=2*(after.substeps-before.substeps))
  return frames
}

function checkTrace(name:string,actual:ArrayLike<number>,reference:ArrayLike<number>) {
  assert.equal(actual.length,reference.length)
  let error=0,energy=0
  for (let i=0;i<actual.length;i++) {
    error+=(actual[i]-reference[i])**2
    energy+=reference[i]**2
  }
  assert.ok(energy>0,`${name} is silent`)
  const relativeRms=Math.sqrt(error/energy)
  assert.ok(relativeRms<0.001,`${name} relative RMS error ${relativeRms}`)
}

metalTest("eight Metal threadgroups preserve full-grid pressure, both audio sources and V8 rewind",spec=>{
  function solve(count:number) {
    process.env.FORGE_V8_GROUPS=String(count)
    const solver=v8Steps(spec,405)
    solver.next()
    const first=advance(solver,4.235,count)
    const saved=solver.checkpoint()
    const second=advance(solver,endMs,count)
    if (count===groups) {
      const replay=v8Steps(spec,405,Infinity,undefined,saved)
      assert.deepEqual(replay.next().value,saved.frame)
      assert.deepEqual(advance(replay,endMs,count),second)
    }
    // Resample onto a common physical clock before comparing PCM. The
    // number of adaptive gas substeps in a crank interval may differ.
    const frames=first.concat(second)
    const block=outletStream(2).begin(0,endMs,1)
    for (const frame of frames) block.push(frame)
    const direct=block.finish()
    const ports=frames.flatMap(f=>f.cylinders.map(c=>c.outletPa-engineGas.AMBIENT))
    return {frames,ports,direct,sources:block.sources!()}
  }
  const reference=solve(1),actual=solve(groups)
  assert.equal(actual.frames.length,reference.frames.length)
  for (const [i,a] of actual.frames.entries()) {
    const b=reference.frames[i]
    assert.equal(a.angleDeg,b.angleDeg)
    assert.equal(a.firingCylinder,b.firingCylinder)
    assert.ok(Math.abs(a.rpm-b.rpm)<0.1,`${a.angleDeg}° shaft ${a.rpm} vs ${b.rpm} rpm`)
    for (const [j,c] of a.cylinders.entries())
      assert.ok(Math.abs(c.pressureBar/b.cylinders[j].pressureBar-1)<0.001,`${a.angleDeg}° C${j+1}`)
  }
  checkTrace("Valve gauge pressure",actual.ports,reference.ports)
  checkTrace("Tailpipe pressure PCM",actual.direct,reference.direct)
  for (const bank of [0,1]) checkTrace(`Bank ${bank+1} PCM`,actual.sources[bank],reference.sources[bank])
})

metalTest("Auto compares full-grid schedules on consecutive live batches without replaying time",spec=>{
  delete process.env.FORGE_V8_GROUPS
  const solver=v8Steps(spec,405)
  solver.next()
  const frames:V8Frame[]=[]
  for (let i=0;i<6;i++) frames.push(...advance(solver,i+1,i%2 ? 1 : 16))
  const profile=solver.profile!()
  assert.ok(profile.v8ParallelSubmissions>=3 && profile.submissions-profile.v8ParallelSubmissions>=3)
  process.env.FORGE_V8_GROUPS="1"
  const single=v8Steps(spec,405)
  single.next()
  const reference=advance(single,6,1)
  assert.deepEqual(frames.map(f=>f.angleDeg),reference.map(f=>f.angleDeg))
  checkTrace("Auto C1 gauge pressure",frames.map(f=>f.outletPa-engineGas.AMBIENT),
    reference.map(f=>f.outletPa-engineGas.AMBIENT))
})

metalTest("multi-group Metal V8 reverses through zero and coasts after release",spec=>{
  function turn(count:number) {
    process.env.FORGE_V8_GROUPS=String(count)
    const grip:{targetDeg:number|null;driveRpm:number}={targetDeg:-90,driveRpm:-1200}
    const solver=v8Steps(spec,3,Infinity,grip)
    solver.next()
    const driven=advance(solver,1.234,count).at(-1)!
    assert.ok(driven.grabbed && driven.angleDeg<0 && Math.abs(driven.rpm+1200)<1e-8)
    grip.targetDeg=null
    const coast=advance(solver,2.456,count).at(-1)!
    assert.ok(!coast.grabbed && coast.rpm<0 && coast.angleDeg<driven.angleDeg)
    return coast
  }
  const reference=turn(1),actual=turn(groups)
  assert.equal(actual.angleDeg,reference.angleDeg)
  assert.ok(Math.abs(actual.rpm-reference.rpm)<0.1)
  assert.ok(Math.abs(actual.outletPa-reference.outletPa)<10)
})
