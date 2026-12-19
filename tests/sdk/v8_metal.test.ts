import assert from "node:assert/strict"
import {test} from "node:test"
import create from "../../examples/09-v8.ts"
import {CYCLE_DEG,engineGas} from "../../sdk/EngineCycle.ts"
import {manifoldBackends} from "../../sdk/Manifold.ts"
import {native} from "../../sdk/Native.ts"
import {firingOrder,v8StepDeg,v8Steps} from "../../sdk/V8Cycle.ts"
import {session} from "../../sdk/viewer.ts"

const cpu=manifoldBackends.indexOf("cpu"),metal=manifoldBackends.indexOf("metal")
const drive={initialRpm:4403,throttlePct:97,loadNm:15}
// End between crank steps and between 48 kHz microphone samples.
const request={advanceMs:3.783,audioRate:1}
const Manifold=native.Manifold

function metalTest(name:string,run:()=>Promise<void>|void) {
  test(name,async t=>{
    const split=process.env.FORGE_V8_SPLIT
    delete process.env.FORGE_V8_SPLIT
    try {
      await run()
    } catch (error) {
      if (!(error instanceof Error) || !/Metal unavailable for 3D exhaust/.test(error.message)) throw error
      t.skip(error.message)
    } finally {
      native.Manifold=Manifold
      if (split!==undefined) process.env.FORGE_V8_SPLIT=split
    }
  })
}

metalTest("Live Metal batches the full V8 grid and stops at the requested crank boundary",async()=>{
  let grid:InstanceType<typeof Manifold>|undefined, splitCalls=0
  native.Manifold=class extends Manifold {
    constructor(...args:ConstructorParameters<typeof Manifold>) {
      super(...args)
      grid=this
    }
    override stepPacked(dt:number,charges:Float64Array) {
      ++splitCalls
      return super.stepPacked(dt,charges)
    }
  }
  const update=session(create())
  const scene=await update({autoStudy:true,values:{...drive,manifoldBackend:metal}},false)
  assert.ok("motion" in scene && scene.motion && "live" in scene.motion && scene.motion.live)
  assert.ok(grid && grid.backend()==="metal")
  assert.equal(grid.cells(),1610)
  const first=scene.motion.samples[0], before=grid.profile()
  const result=await update(request)
  assert.ok("sample" in result && !result.done)
  const {sample,steps}=result, after=grid.profile()
  const submissions=after.submissions-before.submissions
  assert.ok(steps>64 && submissions>0 && submissions*8<=steps,`${steps} crank steps, ${submissions} submissions`)
  assert.equal(splitCalls,0)
  assert.ok(after.substeps-before.substeps>steps)
  assert.equal(sample.angleDeg,first.angleDeg!+steps*v8StepDeg)
  assert.ok(sample.ms>=request.advanceMs && sample.ms-sample.intervalMs!<request.advanceMs)
  assert.equal(sample.chamberTrace?.length,2*(steps+1))
  assert.notDeepEqual(sample.poses,first.poses)
  assert.equal(sample.audioSourcesPCM?.length,2)
  for (const signal of sample.audioSourcesPCM!) {
    const pcm=Buffer.from(signal,"base64")
    assert.equal(pcm.length,Math.floor(request.advanceMs*48)*Float32Array.BYTES_PER_ELEMENT)
    assert.ok(pcm.some(Boolean))
  }
  const single=await update({advanceMs:0})
  assert.ok("sample" in single && single.steps===1)
  assert.equal(single.sample.angleDeg,sample.angleDeg!+v8StepDeg)
})

metalTest("Metal batches match every single crank step across a cycle boundary and checkpoint",()=>{
  const model=create()
  model.set({...drive,manifoldBackend:metal})
  const spec=model.specification(), start=CYCLE_DEG-17
  const single=v8Steps(spec,start)
  let batch=v8Steps(spec,start)
  assert.ok(batch.batched() && single.batched())
  assert.deepEqual(batch.next(),single.next())
  for (const deadline of [2.174,5.531]) {
    batch.setTargetMs(deadline)
    let first=true
    for (;;) {
      const step=batch.next()
      assert.ok(!step.done)
      // Includes the pressure and volume-flow traces at both tailpipes.
      assert.deepEqual(step,single.next())
      if (first) assert.throws(()=>batch.checkpoint(),/Drain the requested V8 batch/)
      first=false
      if (step.value.ms>=deadline) break
    }
    const saved=batch.checkpoint()
    assert.deepEqual(saved.state,single.checkpoint().state)
    batch=v8Steps(spec,start,Infinity,undefined,saved)
    assert.deepEqual(batch.next().value,saved.frame)
  }
})

metalTest("A hand turn can reverse, stop and restart a batched Metal V8",async()=>{
  let splitCalls=0
  native.Manifold=class extends Manifold {
    override stepPacked(dt:number,charges:Float64Array) {
      ++splitCalls
      return super.stepPacked(dt,charges)
    }
  }
  const update=session(create())
  await update({autoStudy:true,values:{...drive,manifoldBackend:metal}},false)
  const running=await update(request)
  assert.ok("sample" in running && running.sample.rpm!>0)
  assert.match(running.sample.resolution!,/batched · Metal$/)
  const start=running.sample.angleDeg!
  const reverse=await update({...request,crankDeg:start-10,crankRpm:-30})
  assert.ok("sample" in reverse && !reverse.done && reverse.sample.angleDeg!<start)
  assert.match(reverse.sample.resolution!,/batched · Metal$/)
  assert.ok(Math.abs(reverse.sample.rpm!+30)<1e-8)
  assert.equal(reverse.sample.audioSourcesPCM?.length,2)
  const held=await update({...request,crankDeg:reverse.sample.angleDeg,crankRpm:0})
  assert.ok("sample" in held && held.sample.rpm===0 && held.sample.angleDeg===reverse.sample.angleDeg)
  const forward=await update({...request,crankDeg:start+10,crankRpm:60})
  assert.ok("sample" in forward && forward.sample.angleDeg!>start && Math.abs(forward.sample.rpm!-60)<1e-8)
  const pulled=await update({...request,crankDeg:start-200,crankRpm:-1200})
  assert.ok("sample" in pulled && pulled.sample.rpm!<0)
  const released=await update({...request,crankDeg:null})
  assert.ok("sample" in released && !released.done && released.sample.rpm!<0)
  assert.ok(released.sample.angleDeg!<pulled.sample.angleDeg!)
  assert.match(released.sample.resolution!,/batched · Metal$/)
  assert.equal(splitCalls,0)
  // Angle-only clients still use the original torque-limited constraint.
  const handle=await update({advanceMs:0,crankDeg:released.sample.angleDeg})
  assert.ok("sample" in handle && !handle.done)
  assert.match(handle.sample.resolution!,/batched · Metal$/)
  assert.equal(splitCalls,0)
})

metalTest("the Metal angle handle slips to rest, holds and can be driven or released",()=>{
  const model=create()
  model.set({manifoldBackend:metal})
  const spec=model.specification(), start=405, grip:{targetDeg:number|null}={targetDeg:start}
  const solver=v8Steps(spec,start,Infinity,grip)
  function step(s=solver) {
    const frame=s.next()
    assert.ok(!frame.done && s.batched())
    return frame.value
  }
  const first=step()
  assert.ok(first.rpm>0)
  solver.setTargetMs(20)
  let frame=first, stop:number|undefined
  while (frame.ms<20) {
    frame=step()
    assert.ok(frame.grabbed && Math.abs(frame.gripNm)<=1200.01)
    if (frame.rpm===0) stop ??=frame.angleDeg
  }
  assert.ok(stop!==undefined && stop>start)
  const held=step()
  assert.equal(held.angleDeg,stop)
  assert.equal(held.rpm,0)
  const saved=solver.checkpoint()
  assert.equal(saved.state.sliding,false)
  assert.equal(saved.state.slipDeg,stop-start)
  grip.targetDeg=start+20
  assert.ok(step().rpm>0)
  grip.targetDeg=null
  const restored=v8Steps(spec,start,Infinity,grip,saved)
  assert.deepEqual(step(restored),held)
  const released=step(restored)
  assert.ok(!released.grabbed && released.ms>held.ms)
  assert.equal(released.gripNm,0)
  assert.equal(released.angleDeg,stop)
})

metalTest("an unusually slow crank step uses chunked Metal air once and rejoins the batch solver",()=>{
  const model=create()
  model.set({manifoldBackend:metal})
  const grip:{targetDeg:number;driveRpm?:number}={targetDeg:30,driveRpm:4}
  const solver=v8Steps(model.specification(),0,Infinity,grip)
  solver.next()
  const slow=solver.next()
  assert.ok(!slow.done && solver.batched())
  delete grip.driveRpm
  // At 4 rpm one full degree takes 41.67 ms, beyond the 40 ms batch limit.
  const long=solver.next()
  assert.ok(!long.done && !solver.batched())
  assert.ok(long.value.intervalMs>40 && long.value.rpm>4)
  assert.equal(long.value.angleDeg,slow.value.angleDeg+v8StepDeg)
  const resumed=solver.next()
  assert.ok(!resumed.done && solver.batched())
  assert.equal(resumed.value.angleDeg,long.value.angleDeg+v8StepDeg)
})

metalTest("a signed Metal crank reaches fractional stops and restores its released momentum",()=>{
  const model=create()
  model.set({...drive,manifoldBackend:metal})
  const spec=model.specification(), grip:{targetDeg:number|null;driveRpm:number}={targetDeg:-2.375,driveRpm:-1200}
  const solver=v8Steps(spec,0,Infinity,grip)
  function step(s=solver) {
    const frame=s.next()
    assert.ok(!frame.done && s.batched())
    return frame.value
  }
  const start=step()
  step()
  step()
  const pulled=step()
  assert.equal(pulled.angleDeg,grip.targetDeg)
  assert.ok(pulled.grabbed && pulled.loadTorqueNm<0 && pulled.loadWorkJ>0)
  const delta=pulled.shaftWorkJ+pulled.gripWorkJ-pulled.loadWorkJ-pulled.detentLossJ
  assert.ok(Math.abs(pulled.kineticJ-start.kineticJ-delta)<0.02)
  const restored=v8Steps(spec,0,Infinity,grip,solver.checkpoint())
  assert.deepEqual(step(restored),pulled)
  const held=step()
  assert.equal(held.angleDeg,pulled.angleDeg)
  assert.equal(held.rpm,0)
  grip.targetDeg=null
  const released=step(restored)
  assert.ok(!released.grabbed && released.angleDeg<pulled.angleDeg && released.rpm<0)
})

metalTest("Metal restores crank, charges, pipes and both microphones before a live drive or bore edit",async()=>{
  const update=session(create())
  await update({autoStudy:true,values:{...drive,manifoldBackend:metal}},false)
  const mark=await update(request)
  assert.ok("sample" in mark && mark.checkpoint)
  const resumeFrom=mark.checkpoint.id
  const expected=await update(request)
  assert.ok("sample" in expected && expected.sample.audioPhysicalPCM && expected.sample.audioSourcesPCM)
  await update({resumeFrom},false)
  const replay=await update(request)
  assert.ok("sample" in replay)
  assert.deepEqual(replay.sample,expected.sample)

  await update({resumeFrom,values:{loadNm:450}},false)
  const braking=await update(request)
  assert.ok("sample" in braking && braking.sample.rpm!<expected.sample.rpm!)
  const edit=await update({solved:true,timeline:true,values:{bore:100}},false)
  assert.ok("liveEdit" in edit && edit.liveEdit && edit.geometry)
  const resized=await update(request)
  assert.ok("sample" in resized && resized.sample.ms>braking.sample.ms)
  assert.equal(resized.sample.chambers?.length,firingOrder.length)
  assert.ok(resized.sample.chambers!.every(c=>c.radiusM===0.05))
  assert.equal(resized.sample.angleDeg,braking.sample.angleDeg!+resized.steps*v8StepDeg)
})

metalTest("one keyframed V8 cycle on Metal agrees with the full CPU grid at equal crank angles",()=>{
  const model=create()
  // The load changes within a batch. Neither solver may apply it before the crossing.
  const key={atMs:7.111,loadNm:240}
  function bake(manifoldBackend:number) {
    model.set({...drive,manifoldBackend})
    const {samples,stalled}=model.recording({cycles:1,keyframes:[key]})
    assert.ok(!stalled && samples.length===1+CYCLE_DEG/v8StepDeg)
    assert.match(samples[0].resolution!,/1610 cells/)
    const crossing=samples.findIndex(s=>s.ms>=key.atMs)
    assert.equal(samples[crossing-1].inputs?.loadNm,drive.loadNm)
    assert.equal(samples[crossing].inputs?.loadNm,key.loadNm)
    return samples
  }
  const actual=bake(metal), reference=bake(cpu)
  const sparks=actual.filter(s=>s.spark).map(s=>s.firingCylinder)
  assert.deepEqual(sparks,reference.filter(s=>s.spark).map(s=>s.firingCylinder))
  assert.equal(sparks.length,firingOrder.length)
  let error=0,energy=0
  for (const [i,a] of actual.entries()) {
    const b=reference[i]
    assert.equal(a.angleDeg,b.angleDeg)
    assert.ok(Math.abs(a.rpm-b.rpm)<1,`${a.angleDeg}° shaft ${a.rpm} vs ${b.rpm} rpm`)
    for (const [j,c] of a.cylinders.entries()) {
      const expected=b.cylinders[j]
      assert.ok(Math.abs(c.pressureBar/expected.pressureBar-1)<0.002,
        `${a.angleDeg}° C${j+1} ${c.pressureBar} vs ${expected.pressureBar} bar`)
      error+=(c.outletPa-expected.outletPa)**2
      energy+=(expected.outletPa-engineGas.AMBIENT)**2
    }
  }
  const relativeRMS=Math.sqrt(error/energy)
  assert.ok(relativeRMS<0.005,`Valve gauge pressure relative RMS ${relativeRMS}`)
})
