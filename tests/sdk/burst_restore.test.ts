import assert from "node:assert/strict"
import {test} from "node:test"
import createDisk from "../../examples/06-burst-disk.ts"
import {burstSteps, burstDuration, burstHeat, type BurstFrame} from "../../sdk/BurstStudy.ts"

const cover={rings:8,thickness:0.0005,heat:burstHeat,duration:burstDuration}
const earlyFrame=5, afterPulse=24, roundoff=1e-10
const off=0, reducedHeat=burstHeat/2

function next<T>(frames:Iterator<T>) {
  const step=frames.next()
  assert.ok(!step.done)
  return step.value
}

test("burst snapshots reproduce every gas and sheet field across advancing cracks and rim failure",()=>{
  const solver=burstSteps(cover,true)
  const states=new Map<number,ReturnType<typeof solver.checkpoint>>()
  const frames:BurstFrame[]=[]
  let plastic=false, torn=false, released=false
  for (let i=0;i<=afterPulse;i++) {
    const frame=next(solver)
    frames.push(frame)
    if (!i || (!plastic && frame.plasticStrain) || (!torn && frame.torn) || (!released && frame.sheared))
      states.set(i,solver.checkpoint())
    plastic ||= frame.plasticStrain>0
    torn ||= frame.torn>0
    released ||= frame.sheared>0
  }
  assert.ok(plastic && torn && released)
  assert.ok(frames.at(-1)!.openingArea>0 && frames.at(-1)!.massOut>0)
  for (const [i,state] of states) {
    const branch=burstSteps(cover,true,state)
    for (const expected of frames.slice(i)) assert.deepEqual(next(branch),expected)
    assert.deepEqual(next(burstSteps(cover,true,state)),frames[i])
  }
})

test("a new pulse command changes only future heat, including after another checkpoint",()=>{
  const inputs={...cover}
  const solver=burstSteps(inputs,true)
  for (let i=0;i<earlyFrame;i++) next(solver)
  const start=next(solver)
  const saved=solver.checkpoint()
  const branch=burstSteps(inputs,true,saved)
  assert.deepEqual(next(branch),start)
  inputs.heat=reducedHeat
  const changed=next(branch)
  const again=burstSteps(inputs,true,branch.checkpoint())
  assert.deepEqual(next(again),changed)
  let current=changed
  for (let i=earlyFrame+1;i<afterPulse;i++) {
    current=next(branch)
    assert.deepEqual(next(again),current)
  }
  const expected=start.heatAdded+(burstHeat-start.heatAdded)*reducedHeat/burstHeat
  assert.ok(Math.abs(current.heatAdded-expected)<roundoff)
  assert.ok(Math.abs(current.energyResidual)<roundoff)
  inputs.heat=burstHeat
  assert.equal(next(branch).heatAdded,current.heatAdded)
})

test("restoring a live disk and switching off the spark changes the future without losing the saved pose",()=>{
  const model=createDisk(), live=model.live()!
  for (let i=0;i<earlyFrame;i++) next(live.frames)
  const start=next(live.frames), saved=live.checkpoint()
  assert.ok(start.heatAdded>0 && saved.bytes>0)
  let original=start
  for (let i=earlyFrame;i<afterPulse;i++) original=next(live.frames)
  assert.ok(original.torn && original.sheared && original.massOut)
  const branch=saved.restore()
  assert.deepEqual(next(branch.frames),start)
  model.set({spark:off,stress:off})
  for (let i=earlyFrame;i<afterPulse;i++) {
    const sample=next(branch.frames)
    assert.ok("heatAdded" in sample && sample.heatAdded===start.heatAdded)
    assert.equal(sample.replacement?.stressRatios,undefined)
    assert.ok("torn" in sample && sample.torn===0)
    if (i===afterPulse-1) {
      assert.equal(sample.ms,original.ms)
      assert.notEqual(sample.pressureBar,original.pressureBar)
      assert.notDeepEqual(sample.replacement?.triangles,original.replacement.triangles)
    }
  }
  assert.deepEqual(next(saved.restore().frames),start)
})
