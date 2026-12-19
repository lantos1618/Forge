import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import { test } from "node:test"
import { fileURLToPath } from "node:url"
import createWave, { controls, model } from "../../examples/10-detonation-wave.ts"
import { composeStudy, createEngine, PanelPlacement, PlaybackControl, PlaybackWidget, runModes, WaveVolume,
  samplePressure, waveBackends, waveClock, waveGrids, wavePressure, waveSystem, type StudyVolume } from "../../sdk/index.ts"
import { session } from "../../sdk/viewer.ts"

const grids=waveGrids.slice(0,4), aspect=4, channels=2, frameCount=101, intervalMs=22, endTime=2.2
const step={advanceMs:0}, planar=0, inert=0
const cpu=waveBackends.indexOf("cpu"), enabled=1, centre=[0.5,0.5,0.5] as const
const noMetal=/Metal wave solver requested but no compatible device is available/

test("wave selection is explicit and CPU snapshots preserve double precision",()=>{
  const gas=new WaveVolume(grids[0],true,true,"cpu")
  assert.equal(gas.backend(),"cpu")
  assert.ok(gas.snapshot() instanceof Float64Array)
  assert.equal(gas.lastGpuMs(),0)
  // @ts-expect-error JS clients can pass an unsupported backend.
  assert.throws(()=>new WaveVolume(grids[0],true,true,"invalid"),/auto, cpu or metal/)
  assert.throws(()=>new WaveVolume(324,true,true,"cpu"),/64–320/)
})

test("explicit Metal restores the same native state without switching backends",t=>{
  const mode=waveSystem({backend:"metal"})
  assert.throws(()=>composeStudy({...waveClock,intervalMs:1},mode).live(),RangeError)
  let live
  try {
    live=composeStudy(waveClock,mode).live()
  } catch (error) {
    if (!(error instanceof Error) || !noMetal.test(error.message)) throw error
    return t.skip(error.message)
  }
  for (let i=0;i<5;i++) live.frames.next()
  const checkpoint=live.checkpoint()
  const auto=new WaveVolume(grids[0],true,true)
  assert.equal(auto.backend(),"metal")
  assert.ok(auto.snapshot() instanceof Float32Array)
  const expected=live.frames.next(), restored=checkpoint.restore()
  restored.frames.next()
  const replay=restored.frames.next()
  assert.ok(!expected.done && !replay.done)
  assert.match(replay.value.analysis!,/Metal/)
  assert.deepEqual(replay.value.volumeData,expected.value.volumeData)
})

test("wave grid choices produce independent XYZ cells and fresh/reacted fields",async()=>{
  const design=createWave()
  assert.equal(design.settings.backend,waveBackends.indexOf("auto"))
  assert.equal(design.settings.beam,enabled)
  design.set({beam:0})
  assert.deepEqual(design.controls.axialCells.options,waveGrids.map(String))
  assert.equal(waveGrids.at(-1),320)
  for (const [axialCells,nx] of grids.entries()) {
    design.set({axialCells,backend:cpu})
    const {volume,frames}=await design.live()!
    const side=nx/aspect, row=nx*channels
    assert.deepEqual(volume?.shape,[nx,side,side])
    const first=frames.next(), second=frames.next()
    assert.ok(!first.done && !second.done)
    const data=second.value.volumeData
    assert.ok(data)
    assert.match(second.value.analysis!,/CPU/)
    assert.equal(data.length,row*side*side)
    assert.notDeepEqual(data,first.value.volumeData)
    const line=(y:number,z:number)=>data.subarray(row*(y+side*z),row*(y+side*z+1))
    assert.notDeepEqual(line(0,0),line(side-1,0))
    assert.notDeepEqual(line(0,0),line(0,side-1))
    let peak=0, sum=0
    for (let i=0;i<data.length;i+=channels) {
      assert.ok(data[i]>0 && data[i+1]>=0 && data[i+1]<=1)
      peak=Math.max(peak,data[i])
      sum+=data[i+1]
    }
    assert.equal(second.value.peakPressure,peak)
    assert.equal(second.value.meanReacted,sum/(nx*side*side))
  }
  design.set({axialCells:0,front:planar})
  const {frames}=await design.live()!
  frames.next()
  const flat=frames.next()
  assert.ok(!flat.done)
  const {volumeData}=flat.value, row=channels*grids[0]
  assert.ok(volumeData?.every((v,i)=>v===volumeData[i%row]))
})

test("live wave streams one frame, restores the full field and matches an explicit bake",async()=>{
  const design=createWave(), update=session(design)
  const scene=await update({autoStudy:true})
  assert.ok("motion" in scene && scene.motion && "live" in scene.motion && scene.motion.live)
  assert.equal(scene.motion.dimensionless,true)
  assert.deepEqual(scene.motion.volume,{shape:[64,16,16],lowerMM:[-160,-40,0],upperMM:[160,40,80],pressureMax:3})
  assert.deepEqual(scene.playbackUI.controls,[PlaybackControl.Details])
  assert.ok(scene.playbackUI.panels?.some(p=>p.widget===PlaybackWidget.Slice && p.placement===PanelPlacement.Right))
  assert.equal(scene.motion.samples.length,1)
  const initial=scene.motion.samples[0]
  assert.ok(initial.volumeData)
  const native=(await design.live()!).frames.next()
  assert.ok(!native.done && native.value.volumeData)
  assert.deepEqual(Buffer.from(initial.volumeData,"base64"),Buffer.from(native.value.volumeData.buffer))
  const first=await update({advanceMs:1000}), next=await update(step)
  assert.ok("sample" in first && first.checkpoint && "sample" in next)
  assert.equal(first.steps,1)
  assert.equal(first.sample.ms,intervalMs)
  assert.notEqual(first.sample.volumeData,next.sample.volumeData)
  await update({resumeFrom:first.checkpoint.id})
  const replay=await update(step)
  assert.ok("sample" in replay)
  assert.deepEqual(replay.sample,next.sample)
  const draft=await update({autoStudy:true,values:{runMode:runModes.baked}})
  assert.ok("motion" in draft && !draft.motion)
  const baked=await update({solved:true,timeline:true})
  assert.ok("motion" in baked && baked.motion && "live" in baked.motion && !baked.motion.live)
  assert.equal(baked.motion.dimensionless,true)
  assert.deepEqual(baked.motion.volume,scene.motion.volume)
  assert.equal(baked.motion.samples.length,frameCount)
  // A reflected wave exceeds the default colour range. Keep the full
  // pressure in the output so the viewer can expand that frame's scale.
  const peak=Math.max(...baked.motion.samples.map(sample=>sample.peakPressure!))
  assert.ok(Number.isFinite(peak) && peak>scene.motion.volume.pressureMax)
  assert.deepEqual(baked.motion.samples.slice(0,3),[initial,first.sample,next.sample])
  const last=baked.motion.samples.at(-1)!
  assert.equal(last.ms,intervalMs*(frameCount-1))
  assert.ok(last.meanReacted!>initial.meanReacted!)
  const sparse=await update({solved:true,values:{displayStride:10,reaction:inert}},false)
  assert.ok("motion" in sparse && sparse.motion && "live" in sparse.motion)
  assert.equal(sparse.motion.samples.length,11)
  assert.ok(sparse.motion.samples.at(-1)!.meanReacted!<last.meanReacted!)
  assert.ok(sparse.motion.samples.every(sample=>!("volumeData" in sample)))
})

test("the viewer rejects inconsistent volume metadata, missing cells and invalid fractions",async()=>{
  const cell:StudyVolume={shape:[1,1,1],lowerMM:[0,0,0],upperMM:[1,1,1],pressureMax:2}
  function load(volume?:StudyVolume,volumeData?:Float32Array) {
    const live=()=>({volume,frames:[{ms:0,peakPressure:1,volumeData}].values()})
    const readouts=[{field:"peakPressure",label:"Peak pressure",digits:2}] as const
    return session(Object.assign(createEngine({controls,model}),{live,readouts}))({autoStudy:true})
  }
  const pair=new Float32Array([1,0])
  await assert.rejects(load({...cell,lowerMM:cell.upperMM},pair),RangeError)
  await assert.rejects(load({...cell,shape:[2,1,1]},pair),RangeError)
  await assert.rejects(load(cell),RangeError)
  await assert.rejects(load(undefined,pair),RangeError)
  await assert.rejects(load(cell,new Float32Array([1,1.1])),RangeError)
  await assert.rejects(load(cell,new Float32Array([NaN,0])),RangeError)
  await assert.rejects(load(cell,new Float32Array([0,1])),RangeError)
  await load(cell,new Float32Array([0,0]))
})

test("the CAD beam redirects gas and its bending changes the flow in Live, Baked and replay",async()=>{
  const design=createWave(), inspect=50
  design.set({backend:cpu,beam:0})
  const standalone=await design.recording()
  design.set({beam:2})
  const rigid=await design.recording()
  design.set({beam:enabled})
  const combined=await design.recording()
  const initial=combined.samples[0], loaded=combined.samples[inspect]
  assert.match(loaded.analysis!,/Flexible beam/)
  assert.match(loaded.phaseLabel!,/Two-way bending/)
  assert.match(loaded.resolution!,/1 mode/)
  assert.ok(loaded.volumeData && loaded.replacement?.stressRatios && combined.volume)
  const field=wavePressure(combined.volume,initial.volumeData!)
  assert.equal(field.units,"dimensionless")
  assert.throws(()=>samplePressure(field,centre),/No pressure/)
  assert.deepEqual(initial.volumeData,rigid.samples[0].volumeData)
  assert.ok(rigid.samples.every(s=>s.mm===0))
  assert.ok(loaded.peakStress!>0 && loaded.loadN!>0 && loaded.mm!<0)
  assert.ok(combined.samples.at(-1)!.mm!>0)
  assert.ok(!("beamMotion" in loaded))
  assert.notDeepEqual(loaded.replacement.triangles,initial.replacement?.triangles)
  assert.notDeepEqual(loaded.replacement.stressRatios,initial.replacement?.stressRatios)
  const fixed=rigid.samples[inspect].volumeData!, empty=standalone.samples[inspect].volumeData!
  // Compare pressures in gas outside both footprints, not just solid markers.
  const [nx,side]=field.shape
  let moved=0, blocked=0, feedback=0
  for (let i=0;i<fixed.length;i+=channels) {
    const p=loaded.volumeData[i]
    if ((p===0)!==(fixed[i]===0)) ++moved
    const y=Math.floor(i/channels/nx)%side
    if (y>=side/4 && y<3*side/4) continue
    blocked=Math.max(blocked,Math.abs(fixed[i]-empty[i]))
    feedback=Math.max(feedback,Math.abs(p-fixed[i]))
  }
  assert.ok(moved>0 && blocked>0.01 && feedback>0.001)
  const live=await design.live()!
  for (let step=0;step<inspect;step++) live.frames.next()
  const saved=live.checkpoint()
  for (const stream of [live,saved.restore()]) {
    if (stream!==live) stream.frames.next()
    const sample=stream.frames.next()
    assert.ok(!sample.done)
    assert.equal(sample.value.ms,loaded.ms)
    assert.deepEqual(sample.value.volumeData,loaded.volumeData)
    assert.deepEqual(sample.value.replacement,loaded.replacement)
    assert.equal(sample.value.peakStress,loaded.peakStress)
  }
  const scene=await session(design)({autoStudy:true})
  assert.ok("motion" in scene && scene.motion && "live" in scene.motion)
  const frame=scene.motion.samples[0]
  assert.ok(frame.volumeData && frame.replacement?.stressRatios)
})

test("headless wave playback and agent traces omit the bulk volume",async()=>{
  const update=session(createWave())
  const scene=await update({autoStudy:true},false), frame=await update(step,false)
  assert.ok("motion" in scene && scene.motion && "live" in scene.motion)
  assert.ok(!("volumeData" in scene.motion.samples[0]))
  assert.ok("sample" in frame && !("volumeData" in frame.sample))
  const cli=fileURLToPath(new URL("../../sdk/agent.ts",import.meta.url))
  const path=fileURLToPath(new URL("../../examples/10-detonation-wave.ts",import.meta.url))
  const maxSamples=frameCount
  const input=JSON.stringify({id:1,op:"trace",maxSamples,values:{beam:enabled,displayStride:10}})+"\n"
  const output=execFileSync(process.execPath,[cli,"--model",path,"--jobs","1"],{input,encoding:"utf8"})
  const {ok,result,error}=JSON.parse(output)
  assert.ok(ok,error)
  assert.equal(result.dimensionless,true)
  assert.equal(result.duration,endTime)
  assert.equal(result.samples.length,maxSamples)
  for (const sample of result.samples) {
    assert.ok(!("volumeData" in sample))
    assert.ok(!("replacement" in sample))
    assert.ok(Number.isFinite(sample.time) && Number.isFinite(sample.loadN) && sample.peakStress>=0)
    assert.ok(sample.peakPressure>0 && sample.meanReacted>=0 && sample.meanReacted<=1)
  }
  assert.ok(result.samples.some((s:{peakStress:number})=>s.peakStress>0))
})
