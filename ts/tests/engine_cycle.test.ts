import assert from "node:assert/strict"
import { test } from "node:test"
import createEngineStudy from "../examples/engine.ts"
import { CYCLE_DEG, engineCycle, linkage, valveAt, standardValve, exhaustStartDeg } from "../src/EngineCycle.ts"
import { direction } from "../src/CoilMesh.ts"
import { runModes, definePlugin, type MeshPart } from "../src/index.ts"
import { session } from "../viewer.ts"

const ROUND_OFF=1e-10, CAD_TOLERANCE=3e-8, GAMMA=1.4
const HALF_TURN=180, FULL_TURN=360, XYZ=3, MS=1e-3
const OFF=0, ON=1, VECTOR_STRIDE=2*XYZ, ENGINE_VECTORS=6, SPEED_TOLERANCE=0.002
const angularSpeed=Math.PI/30
const close=(a:number,b:number,tolerance=ROUND_OFF)=>assert.ok(Math.abs(a-b)<tolerance,`${a} differs from ${b}`)

test("slider crank closes around both pins throughout a cycle and piston travel equals stroke",()=>{
  const study=createEngineStudy()
  for (const stroke of [24,28,32]) {
    study.set({stroke})
    const spec=study.specification()
    close(linkage(spec,0).descent,0)
    close(linkage(spec,HALF_TURN).descent,spec.strokeM)
    for (let deg=0;deg<=CYCLE_DEG;++deg) {
      const k=linkage(spec,deg)
      close(Math.hypot(k.crankX,k.crankZ),spec.strokeM/2)
      close(k.crankX+spec.rodM*Math.sin(k.rodAngle),0)
      close(k.crankZ+spec.rodM*Math.cos(k.rodAngle),k.wristZ)
      close(k.volume,Math.PI*spec.boreM**2*(spec.clearanceM+k.descent)/4)
    }
  }
})

test("cycle conserves energy across gas exchange and updates speed from work",()=>{
  const study=createEngineStudy(), spec=study.specification()
  const cycle=study.cycle(), start=cycle[0], end=cycle.at(-1)!
  assert.equal(start.ms,0)
  assert.equal(start.angleDeg,study.settings.crankAngleDeg)
  assert.equal(end.angleDeg-start.angleDeg,CYCLE_DEG)
  assert.equal(cycle.length,CYCLE_DEG+1)
  for (const [i,s] of cycle.entries()) {
    if (i) {
      assert.ok(s.ms>cycle[i-1].ms)
      close(s.massKg-cycle[i-1].massKg,s.intakeKg-s.exhaustKg,1e-17)
    }
    assert.ok(s.massKg>0 && s.pressureBar>0 && s.temperatureK>0 && s.rpm>0)
    close(s.internalJ-start.internalJ,s.heatJ+s.enthalpyJ-s.gasWorkJ)
    close(s.kineticJ-start.kineticJ,s.shaftWorkJ-s.loadWorkJ)
    const k=linkage(spec,s.angleDeg)
    close(s.velocity,k.slope*s.rpm*angularSpeed)
    close(s.kineticJ,k.inertia*(s.rpm*angularSpeed)**2/2)
  }
  close(end.heatJ,spec.heatJ)
  // A new charge carries residual gas and finite-rate pumping losses.
  assert.notEqual(end.massKg,start.massKg)
  close(end.mm,start.mm)
  assert.ok(end.loadWorkJ>0 && end.shaftWorkJ>0 && end.shaftWorkJ<spec.heatJ)
  assert.ok(cycle.some(s=>s.torqueNm<0) && cycle.some(s=>s.torqueNm>0))
})

test("motoring conserves the closed charge and loses shaft energy through the ports",()=>{
  const study=createEngineStudy()
  study.set({crankAngleDeg:0,heatJ:0,loadMilliNm:0})
  const cycle=study.cycle(), spec=study.specification()
  for (const s of cycle.slice(HALF_TURN,FULL_TURN+HALF_TURN)) {
    close(s.pressureBar,cycle[HALF_TURN].pressureBar*(cycle[HALF_TURN].volumeM3/s.volumeM3)**GAMMA)
    close(s.massKg,cycle[HALF_TURN].massKg)
  }
  assert.ok(cycle.at(-1)!.rpm<spec.initialRpm)
  assert.ok(cycle.at(-1)!.shaftWorkJ<0)
  assert.throws(()=>engineCycle({...spec,initialRpm:1}),/stalled/)
  assert.throws(()=>engineCycle({...spec,rodM:0}),RangeError)
  assert.throws(()=>engineCycle(spec,-1),RangeError)
})

test("spark fires once per recording at the selected advance, including the first sample",()=>{
  const study=createEngineStudy()
  for (const advanceDeg of [0,study.settings.advanceDeg,30]) {
    const firing=FULL_TURN-advanceDeg
    for (const crankAngleDeg of [0,firing,firing+1,CYCLE_DEG]) {
      study.set({advanceDeg,crankAngleDeg})
      const cycle=study.cycle()
      const events=cycle.filter(s=>s.spark===ON)
      assert.deepEqual(events.map(s=>s.angleDeg),[crankAngleDeg>firing ? firing+CYCLE_DEG : firing])
      if (crankAngleDeg===firing) {
        assert.equal(cycle[0].heatJ,0)
        assert.ok(cycle[1].heatJ>0)
        assert.equal(cycle.at(-1)!.spark,OFF)
      }
    }
  }
})

test("switching the spark off disables heating without clearing the heat setting",()=>{
  const study=createEngineStudy()
  const {heatJ}=study.settings
  study.set({spark:OFF,loadMilliNm:0})
  assert.equal(study.settings.heatJ,heatJ)
  const motoring=study.cycle()
  assert.ok(motoring.every(s=>s.spark===OFF && s.heatJ===0))
  assert.ok(motoring.at(-1)!.shaftWorkJ<0)
  study.set({spark:ON,heatJ:0})
  const dry=study.cycle()
  assert.equal(dry.filter(s=>s.spark===ON).length,1)
  assert.deepEqual(motoring,dry.map(s=>({...s,spark:OFF})))
  study.set({heatJ})
  close(study.cycle().at(-1)!.heatJ,heatJ)
})

test("exhaust opens with lift, retains pressure at BDC and responds to port area",()=>{
  const spec=createEngineStudy().specification(), cycle=engineCycle(spec)
  const bdc=cycle[exhaustStartDeg], window=cycle.slice(exhaustStartDeg+1)
  assert.equal(valveAt(spec,0).area,0)
  assert.equal(valveAt(spec,HALF_TURN).area,0)
  assert.ok(bdc.pressureBar>2)
  assert.ok(cycle.slice(0,exhaustStartDeg+1).every(s=>s.exhaustKg===0 && s.exhaustJetJ===0))
  assert.ok(window.every(s=>s.exhaustKg>0 && s.exhaustJetJ>0))
  assert.ok(window[0].pressureBar>bdc.pressureBar*0.99)
  const out=window.reduce((total,s)=>total+s.exhaustKg,0)
  close(out,bdc.massKg-window.at(-1)!.massKg,1e-17)
  assert.ok(Math.max(...window.map(s=>s.exhaustKg))<out/10)
  const restricted=engineCycle({...spec,valve:{...standardValve,discharge:standardValve.discharge/2}})
  const mid=exhaustStartDeg+HALF_TURN/2
  assert.ok(restricted[mid].pressureBar>cycle[mid].pressureBar)
  assert.throws(()=>engineCycle({...spec,valve:{...standardValve,liftM:0}}),RangeError)
})

test("world velocities match the moving front faces at the recorded shaft speed",()=>{
  const study=createEngineStudy()
  study.set({crankAngleDeg:0,cycles:1})
  const {samples}=study.recording()
  assert.deepEqual(samples.filter(s=>s.spark).map(s=>s.angleDeg),[FULL_TURN-study.settings.advanceDeg])
  for (let i=1;i<CYCLE_DEG;i++) {
    const {vectors,rpm,velocity}=samples[i]
    assert.equal(vectors.length,ENGINE_VECTORS*VECTOR_STRIDE)
    close(vectors[XYZ+2],-velocity)
    // Skip the opening/closing corners of the prescribed valve lift curve.
    if (i%HALF_TURN===0) continue
    const secondsPerDeg=1/(rpm*FULL_TURN/60)
    for (let j=0;j<vectors.length;j+=VECTOR_STRIDE) {
      assert.ok(vectors[j+1]<0)
      for (let k=j;k<j+XYZ;k++) {
        const derivative=(samples[i+1].vectors[k]-samples[i-1].vectors[k])/(2*secondsPerDeg)
        close(vectors[k+XYZ],derivative,SPEED_TOLERANCE)
      }
    }
  }
})

test("saved deltas map the actual cutaway mesh to an independently rebuilt study angle",()=>{
  const study=createEngineStudy()
  study.set({cycles:1})
  const original=study.mesh(), {bodies,samples}=study.recording()
  assert.ok(original.every(p=>p.triangles.length>0 && p.mass>0))
  assert.ok(samples.at(-1)!.ms*MS>0)
  for (const i of [0,118,212,410,601,CYCLE_DEG]) {
    const sample=samples[i]
    study.set({crankAngleDeg:sample.angleDeg%CYCLE_DEG})
    const direct=study.mesh()
    for (const [index,part] of original.entries()) {
      const pose=sample.poses[bodies.findIndex(k=>k===part.path[0])]
      assert.deepEqual(part.path,direct[index].path)
      for (const field of ["triangles","edges"] as const) {
        const vertices=part[field], expected=direct[index][field]
        assert.equal(vertices.length,expected.length)
        for (let j=0;j<vertices.length;j+=XYZ) {
          const r=direction(pose.rotation,[vertices[j],vertices[j+1],vertices[j+2]])
          for (let c=0;c<XYZ;c++) close(r[c]+pose.translation[c],expected[j+c],CAD_TOLERANCE)
        }
      }
    }
  }
})

test("native study auto-load, scrubbed plugin export, rollback, Design and Motion use the same poses",async()=>{
  const study=createEngineStudy()
  let snapshot:readonly MeshPart[]=[]
  const report=definePlugin({id:"snapshot",label:"Snapshot",scope:"assembly",run:({parts})=>{
    snapshot=parts
    return "done"
  }})
  const update=session(study,[report])
  const scene=await update({autoStudy:true,solved:false,values:{runMode:runModes.recorded,cycles:1}})
  assert.ok("parts" in scene && scene.hasPhysics && scene.motion && "bodies" in scene.motion)
  assert.equal(scene.motion.playbackScale,0.05)
  assert.equal(scene.motion.samples.length,CYCLE_DEG+1)
  const sample=HALF_TURN
  await assert.rejects(update({values:{stroke:-1},solved:true}))
  await update({tool:report.id,sample})
  const expected=createEngineStudy()
  expected.set({crankAngleDeg:(study.settings.crankAngleDeg+sample)%CYCLE_DEG})
  for (const [i,part] of expected.mesh().entries()) {
    assert.deepEqual(part.path,snapshot[i].path)
    for (const [j,v] of part.triangles.entries()) close(v,snapshot[i].triangles[j],CAD_TOLERANCE)
  }
  await assert.rejects(update({tool:report.id,sample:-1}),RangeError)
  const design=await update({solved:false})
  assert.ok("parts" in design && design.hasPhysics && !design.motion)
  await assert.rejects(update({tool:report.id,sample}),RangeError)
  const restarted=await update({solved:true,values:{crankAngleDeg:0}})
  assert.ok("parts" in restarted && restarted.motion && "bodies" in restarted.motion)
  close(restarted.motion.samples[0].mm,0)
})
