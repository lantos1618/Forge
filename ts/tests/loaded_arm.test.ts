import assert from "node:assert/strict"
import {test} from "node:test"
import createArm, {aluminium, model} from "../examples/loaded-arm.ts"
import {Analysis, b, definePlugin, type MeshPart, runModes, u} from "../src/index.ts"
import {session} from "../viewer.ts"

const XYZ=3, FULL=0, LONG=1, CROSS=2, ARM="arm", FORMAT="base64"
const LENGTH_TOLERANCE=1e-8, TEST_RESOLUTION=36, QUAD_VERTICES=6
const CUSTOM_LOAD=237, LOAD_LEVELS=11
const STRESS_TO_MPA=1e-6
const LIVE_ANALYSIS="Linear static · On demand", BAKED_ANALYSIS="Linear static · Load sweep"
const DEFAULT_MESH="48 × 8 × 6 cells · 13,824 Tet4 · 3,087 nodes"
const TEST_MESH="36 × 6 × 5 cells · 6,480 Tet4 · 1,554 nodes"
const close=(actual:number, expected:number, tolerance=LENGTH_TOLERANCE)=>
  assert.ok(Math.abs(actual-expected)<tolerance,`${actual} differs from ${expected}`)

test("the arm uses nodal bending results, and force, dimensions and resolution invalidate the solve",async()=>{
  const arm=createArm()
  const original=await arm.stress.tip.solve()
  const {nx,ny,nz,field,displacements,axialStress,nodes}=original
  assert.equal((await arm.live())?.frames.next().value?.resolution,DEFAULT_MESH)
  assert.equal(nx,arm.settings.resolution)
  assert.equal(nodes,(nx+1)*(ny+1)*(nz+1))
  assert.equal(field.length,nodes)
  assert.equal(displacements.length,nodes*XYZ)
  assert.equal(axialStress.length,nodes)
  assert.ok(original.passed && original.maxVonMises<aluminium.yieldStrength)
  const index=(x:number,y:number,z:number)=>x+(nx+1)*(y+(ny+1)*z)
  const y=Math.floor(ny/2), x=Math.floor(nx/4)
  const top=index(x,y,nz), bottom=index(x,y,0)
  assert.ok(axialStress[top]>0 && axialStress[bottom]<0)
  const tip=XYZ*index(nx,y,0)+2
  const dz=displacements[tip]
  assert.ok(dz<0)
  axialStress.fill(0)
  displacements.fill(0)
  const fresh=await arm.stress.tip.solve()
  assert.equal(fresh.displacements[tip],dz)
  assert.ok(fresh.axialStress[top]>0)
  arm.set({loadN:arm.settings.loadN/2})
  const half=await arm.stress.tip.solve()
  close(half.displacements[tip],dz/2)
  close(half.maxVonMises/original.maxVonMises,0.5)
  arm.set({resolution:TEST_RESOLUTION,thickness:arm.settings.thickness+1})
  const thick=await arm.stress.tip.solve()
  assert.equal(thick.nx,TEST_RESOLUTION)
  assert.ok(thick.maxDisplacement<half.maxDisplacement)
  arm.set({loadN:0})
  assert.equal((await arm.stress.tip.solve()).maxDisplacement,0)
  if (false) {
    b.stress(model,{analysis:Analysis.LinearStatic,bar:p=>p.arm,
      // @ts-expect-error A reactive force must return newtons.
      force:s=>u.mm(s.loadN)})
    b.stress(model,{analysis:Analysis.LinearStatic,bar:p=>p.arm,
      // @ts-expect-error Callback settings come from the model.
      force:s=>u.N(s.missing)})
  }
})

test("section colours read interior Tet4 nodes, while physical geometry stays whole at actual scale",async()=>{
  const arm=createArm()
  arm.set({resolution:TEST_RESOLUTION})
  const {nx,ny,nz,field,maxVonMises}=await arm.stress.tip.solve()
  const {samples}=await arm.recording()
  const end=samples.at(-1)!, half=samples[(samples.length-1)/2]
  const original=samples[0].replacement.triangles
  assert.ok(samples[0].replacement.stressRatios!.every(v=>v===0))
  assert.equal(end.loadN,arm.settings.loadN)
  assert.equal(end.peakStress,maxVonMises)
  assert.ok(end.mm>0)
  assert.equal(half.mm,end.mm/2)
  const physical=end.physical().triangles
  for (let i=0;i<original.length;i++)
    close(end.replacement.triangles[i]-original[i],(physical[i]-original[i])*arm.settings.displacementScale,1e-7)
  for (const section of [FULL,LONG,CROSS]) {
    arm.set({section})
    const frame=(await arm.recording()).samples.at(-1)!
    const {triangles,stressRatios}=frame.replacement
    const xCount=section===CROSS ? Math.floor(nx/2) : nx
    const yStart=section===LONG ? Math.floor(ny/2) : 0
    const yCount=ny-yStart
    const positiveX=QUAD_VERTICES*yCount*nz
    assert.equal(triangles.length,2*QUAD_VERTICES*XYZ*(xCount*yCount+xCount*nz+yCount*nz))
    assert.ok(stressRatios && stressRatios.length===triangles.length/XYZ)
    assert.equal(stressRatios[0],Math.fround(field[(nx+1)*yStart]/frame.yieldStress))
    assert.equal(stressRatios[positiveX],Math.fround(field[xCount+(nx+1)*yStart]/frame.yieldStress))
    assert.equal(frame.mm,end.mm)
    assert.deepEqual(frame.physical().triangles,physical)
  }
})

test("live arm solves a single equilibrium for the requested load and geometry",async()=>{
  const arm=createArm()
  assert.equal(arm.settings.runMode,runModes.live)
  arm.set({loadN:CUSTOM_LOAD,resolution:TEST_RESOLUTION})
  async function solve() {
    const live=await arm.live()
    assert.ok(live)
    const frame=live.frames.next()
    assert.ok(!frame.done && live.frames.next().done)
    assert.equal(frame.value.ms,0)
    assert.equal(frame.value.loadN,arm.settings.loadN)
    assert.equal(frame.value.peakStress,(await arm.stress.tip.solve()).maxVonMises)
    return frame.value
  }
  const initial=await solve()
  assert.ok(initial.mm>0 && initial.peakStress>0)
  arm.set({thickness:arm.settings.thickness+1})
  assert.ok((await solve()).mm<initial.mm)
  arm.set({loadN:0})
  const unloaded=await solve()
  assert.equal(unloaded.mm,0)
  assert.ok(unloaded.replacement.stressRatios!.every(ratio=>ratio===0))
  arm.set({runMode:runModes.baked})
  assert.equal(await arm.live(),undefined)
})

test("the viewer updates live loads, exports physical geometry and records only on request",async()=>{
  const arm=createArm()
  const record=arm.recording
  let recordings=0
  arm.recording=()=>{ ++recordings; return record() }
  let exported:MeshPart|undefined
  const capture=definePlugin({id:"physical",label:"Capture",scope:"part",run:({part})=>{
    exported=part
    return ARM
  }})
  const update=session(arm,[capture])
  const scene=await update({autoStudy:true,values:{section:CROSS,resolution:TEST_RESOLUTION}})
  assert.ok("parts" in scene && scene.motion && "playbackScale" in scene.motion)
  assert.ok(scene.motion.live)
  assert.equal(scene.motion.readouts?.find(r=>r.field==="peakStress")?.scale,STRESS_TO_MPA)
  assert.equal(scene.motion.samples.length,1)
  await assert.rejects(update({advanceMs:0}),RangeError)
  assert.equal(scene.materialLabel,arm.materialLabel)
  const sample=0, frame=scene.motion.samples[sample]
  assert.equal(frame.analysis,LIVE_ANALYSIS)
  assert.equal(frame.resolution,TEST_MESH)
  assert.equal(frame.loadN,arm.settings.loadN)
  assert.ok(!("pressureBar" in frame || "vectors" in frame || "physical" in frame))
  const packed=frame.replacement
  assert.ok(packed?.stressRatios && packed.triangles)
  assert.equal(Buffer.byteLength(packed.stressRatios,FORMAT)*XYZ,Buffer.byteLength(packed.triangles,FORMAT))
  const part=scene.parts.findIndex(p=>p.path[0]===ARM)
  const edited=await update({solved:true,values:{loadN:CUSTOM_LOAD}})
  assert.ok("motion" in edited && edited.motion && "live" in edited.motion && edited.motion.live)
  const current=edited.motion.samples[sample]
  assert.equal(current.loadN,CUSTOM_LOAD)
  assert.equal(current.resolution,frame.resolution)
  assert.notEqual(current.mm,frame.mm)
  await update({tool:capture.id,part,sample})
  assert.ok(exported)
  const displayed=exported.triangles
  const headless=session(arm,[capture])
  await headless({tool:capture.id,part,solved:true})
  assert.deepEqual(exported.triangles,displayed)
  assert.equal(recordings,0)
  const baked=await update({solved:true,values:{runMode:runModes.baked}})
  assert.ok("motion" in baked && baked.motion && "live" in baked.motion && !baked.motion.live)
  assert.deepEqual(baked.motion.readouts,scene.motion.readouts)
  assert.equal(recordings,1)
  assert.equal(baked.motion.samples.length,LOAD_LEVELS)
  assert.ok(baked.motion.samples.every(frame=>frame.analysis===BAKED_ANALYSIS && frame.resolution===TEST_MESH))
  assert.equal(baked.motion.samples[0].loadN,0)
  assert.equal(baked.motion.samples.at(-1)!.mm,current.mm)
  assert.deepEqual(baked.motion.samples.at(-1)!.replacement,current.replacement)
  await update({tool:capture.id,part,solved:true})
  assert.deepEqual(exported.triangles,displayed)
  assert.deepEqual(exported.triangles,(await record()).samples.at(-1)!.physical().triangles)
  const back=await update({solved:true,values:{runMode:runModes.live}})
  assert.ok("motion" in back && back.motion && "live" in back.motion && back.motion.live)
  assert.equal(back.motion.samples.length,1)
  assert.equal(back.motion.samples[0].analysis,LIVE_ANALYSIS)
  assert.equal(recordings,1)
})
