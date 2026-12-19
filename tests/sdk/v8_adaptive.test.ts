import assert from "node:assert/strict"
import {test} from "node:test"
import create, {pitchesMM} from "../../examples/09-v8.ts"
import {manifold,manifoldBackends} from "../../sdk/Manifold.ts"
import {v8Steps} from "../../sdk/V8Cycle.ts"
import {session} from "../../sdk/viewer.ts"

const uniform=0, adaptive=1, twoRates=2, coupled=0, preview=1, coarse=2
const settings={initialRpm:4403,throttlePct:97,loadNm:15,airPitch:pitchesMM.indexOf(9.83)}

test("Adaptive is opt-in for the coupled exhaust and leaves coarse and preview unchanged",()=>{
  const model=create()
  assert.deepEqual(model.controls.airMesh.options,["Uniform","Adaptive","Adaptive · 2 rates"])
  assert.ok(model.pinnedControls.includes("airMesh"))
  assert.equal(model.settings.airMesh,uniform)
  const original=model.specification().manifold!
  assert.throws(()=>manifold({...original,localTimeStepping:true},8),/adaptive exhaust mesh/)
  model.set({airMesh:adaptive})
  const grid=model.specification().manifold!
  assert.deepEqual(grid,{...original,mesh:"adaptive"})
  assert.throws(()=>manifold({...grid,groupWidth:4},8),/groupWidth/)
  model.set({airMesh:twoRates})
  const local=model.specification().manifold!
  assert.deepEqual(local,{...grid,localTimeStepping:true})
  model.set({exhaust:preview})
  assert.equal(model.specification().manifold,undefined)
  model.set({exhaust:coarse})
  assert.deepEqual(model.specification().manifold,{...original,groupWidth:4,backend:"cpu"})
  model.set({exhaust:coupled})
  assert.deepEqual(model.specification().manifold,local)
  model.set({airMesh:adaptive})
  assert.deepEqual(model.specification().manifold,grid)
})

for (const airMesh of [adaptive,twoRates]) for (const groups of [0,1,16]) test(
  `Adaptive ${airMesh===twoRates ? "two-rate" : "single-rate"} ${groups ? "Metal × "+groups : "CPU"} reports changing volumes and restores both exhaust mics`,async t=>{
  const backend=groups ? "metal" : "cpu"
  const model=create()
  model.set({...settings,airMesh,manifoldBackend:manifoldBackends.indexOf(backend),
    metalGroups:groups ? model.controls.metalGroups.options!.indexOf(String(groups)) : 0})
  const spec=model.specification()
  let solver
  try {
    solver=v8Steps(spec,model.settings.crankAngleDeg)
  } catch (error) {
    if (backend!=="metal" || !(error instanceof Error) || !/Metal unavailable for 3D exhaust/.test(error.message)) throw error
    return t.skip(error.message)
  }
  assert.equal(solver.backend,backend)
  solver.next()
  const update=session(model)
  const start=await update({autoStudy:true},false)
  assert.ok("motion" in start && start.motion && "audioSourcesM" in start.motion)
  const volumeLabel=airMesh===twoRates ? "volumes · 2 rates" : "adaptive volumes"
  const label=(cells=solver.cells)=>`${cells} ${volumeLabel} · 9.83 mm base · ${backend==="cpu" ? "CPU" : "Metal"}`
  assert.equal(start.motion.samples[0].resolution,label())
  const request={advanceMs:2,audioRate:1}
  let latest
  const firstBatch:number[]=[]
  for (const endMs of [2,4,6]) {
    solver.setTargetMs(endMs)
    for (;;) {
      const frame=solver.next()
      assert.ok(!frame.done)
      if (endMs===2) firstBatch.push(solver.cells!)
      if (frame.value.ms>=endMs) break
    }
    const result=await update(request)
    assert.ok("sample" in result && result.checkpoint)
    assert.equal(result.sample.resolution,label())
    latest=result.checkpoint.id
  }
  const stats=solver.profile!()
  if (groups && solver.batched()) {
    assert.equal(stats.v8Groups,groups)
    // A bake drains every degree. The recorded resolution must follow
    // the mesh during a batch, even before the next native submission.
    assert.ok(new Set(firstBatch).size>1)
    const oneStep=v8Steps(spec,model.settings.crankAngleDeg)
    oneStep.next()
    oneStep.next()
    assert.equal(firstBatch[0],oneStep.cells)
    if (airMesh===twoRates) {
      const take=model.recording({cycles:1})
      assert.ok(!take.stalled && "audioSourcesWav" in take && take.audioSourcesWav.length===2)
      assert.deepEqual(take.samples.slice(1,firstBatch.length+1).map(s=>s.resolution),firstBatch.map(label))
    }
  }
  assert.equal(stats.baseCells,5218)
  const voxels=solver.adaptiveField()!
  assert.equal(voxels.length,7*stats.baseCells)
  const owners=new Map<number,number>()
  for (let i=0;i<voxels.length;i+=7) {
    const owner=voxels[i+3]
    owners.set(owner,1+(owners.get(owner) ?? 0))
    assert.equal(voxels[i+5],voxels[owner*7+5])
    assert.ok(voxels[i+5]>0 && voxels[i+6]>=0)
  }
  assert.equal(owners.size,solver.cells)
  for (const [owner,count] of owners) assert.equal(voxels[owner*7+4],count)
  assert.ok(stats.meshChanges>0 && stats.minCells<stats.maxCells)
  assert.ok(stats.minCells<=solver.cells! && solver.cells!<=stats.maxCells)
  assert.ok(stats.activeCellSteps>0 && stats.activeCellSteps<stats.baseCells*stats.substeps)
  if (airMesh===twoRates) {
    assert.ok(stats.pairedSteps>0 && 2*stats.pairedSteps<=stats.substeps)
    assert.ok(stats.skippedCoarseSteps>0 && 2*stats.skippedCoarseSteps<=stats.coarseCellSteps)
    assert.ok(stats.coarseCellSteps<stats.activeCellSteps)
  } else {
    assert.equal(stats.pairedSteps,0)
    assert.equal(stats.skippedCoarseSteps,0)
  }
  const expected=await update(request)
  assert.ok("sample" in expected && expected.sample.audioSourcesPCM?.length===2)
  // Changing the design afterwards must not reinterpret a saved grid.
  model.set({airMesh:uniform})
  await update({resumeFrom:latest},false)
  const replay=await update(request)
  assert.ok("sample" in replay)
  assert.deepEqual(replay.sample,expected.sample)
})
