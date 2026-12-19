import assert from "node:assert/strict"
import {test} from "node:test"
import create from "../../examples/09-v8.ts"
import {manifold,manifoldBackends} from "../../sdk/Manifold.ts"
import {native} from "../../sdk/Native.ts"
import {firingOrder,v8StepDeg,v8Steps} from "../../sdk/V8Cycle.ts"
import {tailDiameter} from "../../sdk/V8Pipes.ts"
import {CYCLE_DEG} from "../../sdk/EngineCycle.ts"
import {outletRecording} from "../../sdk/ExhaustSound.ts"
import {runModes} from "../../sdk/StudyPlayback.ts"
import {session} from "../../sdk/viewer.ts"

const cylinders=firingOrder.length, paPerBar=1e5, audioRate=1, cycles=1
// A tick ending between PCM samples exercises the filter and timing state on rewind.
const request={advanceMs:1.971,audioRate}, edited={throttlePct:90,loadNm:110}
const highBore=100, metresPerMM=1e-3, keyframeMs=40, secondsPerMs=1e-3
const samplesHz=48000, wavHeader=44, bytesPerSample=Int16Array.BYTES_PER_ELEMENT
const encoding="base64", floatBytes=Float32Array.BYTES_PER_ELEMENT, pcmPeak=32767
const banks=2, chunks=4, fullThrottle=100, coupled=0, preview=1, coarse=2
const grids=[coupled,coarse], gridName=(mode:number)=>mode===coarse ? " (3D coarse)" : ""
const cpu=manifoldBackends.indexOf("cpu"), metal=manifoldBackends.indexOf("metal")
const driveAtMs={atMs:keyframeMs,...edited}
const live={autoStudy:true}, bake={runMode:runModes.baked,cycles}
const cases={
  pressure:"V8 chamber placement and primary mic follow the moving pistons in Live and Baked",
  rewind:"the V8 timeline restores the eight charges and both pipe monitors before a drive edit",
  audio:"V8 bakes preserve the monitor and both camera sources through the viewer",
  restriction:"V8 header pressure feeds back into cylinder work and shared shaft speed",
  switch:"V8 exhaust switches between full, preview and coarse grids with the correct backend and audio",
}

function compareBlock(pcm:string,wav:string,frame:number) {
  const block=Buffer.from(pcm,encoding), recording=Buffer.from(wav,encoding)
  assert.ok(block.length && block.length%floatBytes===0)
  for (let i=0;i<block.length/floatBytes;i++) {
    const actual=block.readFloatLE(i*floatBytes)
    const expected=recording.readInt16LE(wavHeader+(frame+i)*bytesPerSample)/pcmPeak
    assert.ok(Math.abs(actual-expected)<=1/pcmPeak)
  }
  return block.length/floatBytes
}

test(cases.pressure,()=>{
  const study=create()
  study.set({manifoldBackend:cpu})
  const stream=study.live()!
  const take=study.recording({cycles})
  assert.match(take.samples[0].resolution,/ · CPU$/)
  const clearance=study.specification().clearanceM
  assert.equal(take.samples.length,cycles*CYCLE_DEG/v8StepDeg+1)
  assert.ok(!take.stalled && take.samples.some(sample=>sample.spark))
  for (const expected of take.samples) {
    const next=stream.frames.next()
    assert.ok(!next.done)
    if (!expected.spark && expected.ms) continue
    assert.deepEqual(next.value.chambers,expected.chambers)
    assert.deepEqual(next.value.poses,expected.poses)
    assert.equal(expected.chambers.length,cylinders)
    assert.ok(new Set(expected.chambers.map(c=>c.pressurePa)).size>1)
    for (const [i,c] of expected.chambers.entries()) {
      assert.equal(c.pressurePa,expected.cylinders[i].pressureBar*paPerBar)
      assert.equal(c.temperatureK,expected.cylinders[i].temperatureK)
      assert.equal(c.lengthM,clearance+expected.cylinders[i].mm*metresPerMM)
    }
    assert.equal(expected.gas.at(-1),expected.chambers[0].pressurePa)
  }
  const endSeconds=take.samples.at(-1)!.ms*secondsPerMs
  const bytes=wavHeader+bytesPerSample*Math.floor(endSeconds*samplesHz)
  assert.ok("audioSourcesWav" in take && take.audioSourcesWav.length===banks)
  const tracks=[take.audioWav,...take.audioSourcesWav]
  assert.equal(new Set(tracks).size,tracks.length)
  for (const track of tracks) {
    const wav=Buffer.from(track,encoding)
    assert.equal(wav.length,bytes)
    assert.ok(wav.subarray(wavHeader).some(Boolean))
  }
  // Removing gauge pressure silences the direct monitor alone. Removing
  // volume velocity silences both camera emitters and preserves the monitor.
  const silence=Buffer.alloc(bytes-wavHeader)
  const traces=take.samples.map(({ms,intervalMs,tailPa,tailM3s})=>({ms,intervalMs,tailPa,tailM3s}))
  const zero=(v:Float64Array)=>new Float64Array(v.length)
  const noPressure=outletRecording(traces.map(s=>({...s,tailPa:s.tailPa?.map(zero)})),banks)
  const noVolume=outletRecording(traces.map(s=>({...s,tailM3s:s.tailM3s?.map(zero)})),banks)
  assert.deepEqual(noPressure.audioSourcesWav,take.audioSourcesWav)
  assert.equal(noVolume.audioWav,take.audioWav)
  for (const track of [noPressure.audioWav,...noVolume.audioSourcesWav])
    assert.deepEqual(Buffer.from(track,encoding).subarray(wavHeader),silence)
})

for (const exhaust of grids) test(cases.rewind+gridName(exhaust),async()=>{
  const model=create(), update=session(model)
  await update({...live,values:{exhaust}},false)
  const mark=await update(request)
  assert.ok("sample" in mark && mark.checkpoint)
  const resumeFrom=mark.checkpoint.id
  const expected=await update(request)
  assert.ok("sample" in expected && expected.sample.audioPCM && expected.sample.audioPhysicalPCM)
  assert.ok(Buffer.from(expected.sample.audioPCM,encoding).some(Boolean))
  const sources=expected.sample.audioSourcesPCM
  assert.equal(sources?.length,banks)
  for (const source of sources!) assert.ok(Buffer.from(source,encoding).some(Boolean))
  await update({resumeFrom},false)
  const replay=await update(request)
  assert.ok("sample" in replay)
  assert.deepEqual(replay.sample,expected.sample)
  await update({resumeFrom,values:{...edited,bore:highBore}},false)
  const changed=await update(request)
  assert.ok("sample" in changed && changed.sample.chambers?.length===cylinders)
  assert.ok(changed.sample.ms>mark.sample.ms)
  assert.notEqual(changed.sample.rpm,expected.sample.rpm)
  assert.ok(changed.sample.chambers.every(c=>c.radiusM===highBore*metresPerMM/2))
})

for (const exhaust of grids) test(cases.audio+gridName(exhaust),async()=>{
  const model=create(), update=session(model)
  const draft=await update({autoStudy:true,values:{...bake,exhaust,manifoldBackend:cpu}},false)
  assert.ok("motion" in draft && !draft.motion && !model.live())
  assert.throws(()=>model.recording({keyframes:[driveAtMs,driveAtMs]}),RangeError)
  const samples=model.recording({keyframes:[driveAtMs]}).samples
  assert.equal(samples[0].inputs?.throttlePct,model.settings.throttlePct)
  assert.deepEqual(samples.find(s=>s.ms>=keyframeMs)?.inputs,edited)
  assert.notEqual(model.settings.throttlePct,edited.throttlePct)
  const baked=await update({solved:true,timeline:true})
  assert.ok("motion" in baked && baked.motion && "audioWav" in baked.motion && baked.motion.audioWav)
  assert.ok(baked.motion.samples.length<samples.length)
  assert.equal(baked.motion.chamberTrace?.length,samples.length*2)
  assert.deepEqual(baked.motion.audioSourcesM,model.specification().manifold!.outlets.map(p=>p.center))
  const wav=baked.motion.audioSourcesWav
  assert.ok(wav && wav.length===banks)
  await update({...live,values:{runMode:runModes.live}},false)
  let frame=0
  for (let i=0;i<chunks;i++) {
    const next=await update(request)
    assert.ok("sample" in next && next.sample.audioPCM && next.sample.audioPhysicalPCM)
    const {audioPCM,audioPhysicalPCM,audioSourcesPCM}=next.sample
    assert.equal(audioPCM,audioPhysicalPCM)
    assert.ok(audioSourcesPCM && audioSourcesPCM.length===banks)
    const length=compareBlock(audioPCM,baked.motion.audioWav,frame)
    for (const [bank,source] of audioSourcesPCM.entries())
      assert.equal(compareBlock(source,wav[bank],frame),length)
    frame+=length
  }
})

for (const exhaust of grids) test(cases.restriction+gridName(exhaust),()=>{
  const engine=create()
  function solve(diameter:number) {
    engine.set({exhaust,tailDiameter:diameter,throttlePct:fullThrottle})
    const frames=engine.cycle()
    const meanPa=frames.reduce((total,s)=>total+s.cylinders[0].outletPa,0)/frames.length
    return {meanPa,start:frames[0],end:frames.at(-1)!}
  }
  const narrow=solve(tailDiameter.min), wide=solve(tailDiameter.max)
  assert.deepEqual(narrow.start.cylinders,wide.start.cylinders)
  assert.equal(narrow.end.angleDeg,wide.end.angleDeg)
  assert.ok(narrow.meanPa>wide.meanPa)
  assert.ok(narrow.end.shaftWorkJ<wide.end.shaftWorkJ)
  assert.ok(narrow.end.rpm<wide.end.rpm)
})

test("only the coupled V8 prefers Metal on Auto, with CPU fallback when unavailable",()=>{
  const {FORGE_V8_SPLIT,FORGE_MANIFOLD_BACKEND}=process.env
  try {
    delete process.env.FORGE_V8_SPLIT
    delete process.env.FORGE_MANIFOLD_BACKEND
    const spec=create().specification(), pipes=spec.manifold!
    const auto=v8Steps(spec)
    try {
      const explicit=v8Steps({...spec,manifold:{...pipes,backend:"metal"}})
      assert.equal(explicit.backend,"metal")
      assert.equal(auto.backend,"metal")
      assert.ok(auto.batched())
    } catch (error) {
      if (!(error instanceof Error) || !/Metal unavailable for 3D exhaust/.test(error.message)) throw error
      assert.equal(auto.backend,"cpu")
      assert.ok(!auto.batched())
    }
    // The original per-degree path still favors CPU on this small grid.
    assert.equal(manifold(pipes,cylinders).backend,"cpu")
    process.env.FORGE_V8_SPLIT="1"
    assert.equal(v8Steps(spec).backend,"cpu")
  } finally {
    for (const [key,value] of Object.entries({FORGE_V8_SPLIT,FORGE_MANIFOLD_BACKEND})) {
      if (value===undefined) delete process.env[key]
      else process.env[key]=value
    }
  }
})

test("Metal group choice is pinned to the full V8 grid and leaves the CPU and preview unchanged",()=>{
  const model=create()
  assert.deepEqual(model.controls.metalGroups.options,["Auto","1","8","16","19","32"])
  assert.ok(model.pinnedControls.includes("metalGroups"))
  const grid=model.specification().manifold!
  assert.equal(grid.v8Groups,undefined)
  model.set({metalGroups:4})
  assert.deepEqual(model.specification().manifold,{...grid,v8Groups:19})
  model.set({manifoldBackend:cpu})
  assert.equal(model.specification().manifold!.v8Groups,undefined)
  model.set({manifoldBackend:metal,exhaust:coarse})
  assert.equal(model.specification().manifold!.v8Groups,undefined)
  model.set({exhaust:preview})
  assert.equal(model.specification().manifold,undefined)
  model.set({exhaust:coupled})
  assert.equal(model.specification().manifold!.v8Groups,19)
})

test("an explicit Metal group count overrides the environment and survives V8 rewind",t=>{
  const Manifold=native.Manifold, previous=process.env.FORGE_V8_GROUPS
  if (process.env.FORGE_V8_SPLIT==="1") return t.skip("Batched solver disabled")
  const grids:InstanceType<typeof Manifold>[]=[]
  try {
    process.env.FORGE_V8_GROUPS="1"
    native.Manifold=class extends Manifold {
      constructor(...args:ConstructorParameters<typeof Manifold>) {super(...args);grids.push(this)}
    }
    const model=create()
    model.set({manifoldBackend:metal,metalGroups:2})
    const stream=model.live()!
    stream.frames.next()
    stream.frames.next()
    const saved=stream.checkpoint()
    model.set({metalGroups:1})
    const restored=saved.restore()
    restored.frames.next()
    restored.frames.next()
    assert.deepEqual(grids.map(g=>g.profile().v8Groups),[8,8])
  } catch (error) {
    if (!(error instanceof Error) || !/Metal unavailable for 3D exhaust/.test(error.message)) throw error
    t.skip(error.message)
  } finally {
    native.Manifold=Manifold
    if (previous===undefined) delete process.env.FORGE_V8_GROUPS
    else process.env.FORGE_V8_GROUPS=previous
  }
})

test(cases.switch,async()=>{
  const model=create(), update=session(model)
  assert.deepEqual(model.controls.exhaust.options,["3D coupled","1D preview","3D coarse · CPU"])
  assert.deepEqual(model.controls.manifoldBackend.options,["Auto","Metal","CPU","WebGPU"])
  assert.equal(model.settings.manifoldBackend,manifoldBackends.indexOf("auto"))
  assert.ok(model.pinnedControls.includes("manifoldBackend"))
  const first=await update(live,false)
  assert.ok("motion" in first && first.motion && "audioSourcesM" in first.motion)
  const full=model.specification().manifold!
  const resolution=first.motion.samples[0].resolution!
  const cells=Number(resolution.match(/(\d+) cells/)?.[1])
  assert.ok(cells>0 && cells<=2048)
  const override=process.env.FORGE_MANIFOLD_BACKEND?.trim().toLowerCase()
  if (override==="metal" || override==="cpu")
    assert.ok(resolution.endsWith(override==="metal" ? " · Metal" : " · CPU"))
  else assert.match(resolution,/ · (batched · Metal|CPU)$/)
  assert.equal(first.motion.audioSourcesM?.length,banks)
  const initial=first.motion.initialBatchMs
  assert.ok(initial && initial>0)
  // A faster host can request a bigger batch without losing either audio clock.
  const larger=await update({advanceMs:2*initial,audioRate})
  assert.ok("sample" in larger && larger.sample.ms>=2*initial)
  assert.equal(larger.advancedMs,larger.sample.ms)
  assert.equal(larger.sample.audioEndMs,2*initial)
  assert.equal(Buffer.from(larger.sample.audioPhysicalPCM!,encoding).length,
    Math.floor(2*initial*secondsPerMs*samplesHz)*floatBytes)
  const fast=await update({...live,values:{exhaust:preview,manifoldBackend:metal}},false)
  assert.ok("motion" in fast && fast.motion && !("audioSourcesM" in fast.motion))
  assert.ok(!("initialBatchMs" in fast.motion))
  assert.equal(model.specification().manifold,undefined)
  const dry=await update(request)
  assert.ok("sample" in dry && dry.sample.audioPCM && !dry.sample.audioSourcesPCM)
  assert.doesNotMatch(dry.sample.resolution!,/Metal|CPU/)
  assert.equal(dry.sample.outletPa,paPerBar)
  // A previously selected Metal backend applies only to the full grid.
  const grouped=await update({...live,values:{exhaust:coarse}},false)
  assert.ok("motion" in grouped && grouped.motion && "audioSourcesM" in grouped.motion)
  assert.equal(model.settings.manifoldBackend,metal)
  assert.deepEqual(model.specification().manifold,{...full,backend:"cpu",groupWidth:4})
  assert.deepEqual(grouped.motion.audioSourcesM,first.motion.audioSourcesM)
  assert.match(grouped.motion.audioLabel!,/3D coarse/)
  const frame=grouped.motion.samples[0]
  assert.match(frame.analysis!,/3D coarse/)
  const volumes=Number(frame.resolution!.match(/^(\d+) volumes · 14\.75 mm base · CPU$/)?.[1])
  assert.ok(volumes>0 && volumes<cells)
  await update({...live,values:{exhaust:coupled,manifoldBackend:cpu}},false)
  const restored=await update(request)
  assert.ok("sample" in restored && restored.sample.audioSourcesPCM?.length===banks)
  assert.match(restored.sample.resolution!,/ · CPU$/)
})

test("live hand input reverses a running V8, holds and restarts with both exhaust microphones",async()=>{
  const update=session(create())
  await update({...live,values:{crankAngleDeg:0}},false)
  const args={advanceMs:4,audioRate:1}
  const reverse=await update({...args,crankDeg:-9,crankRpm:-30})
  assert.ok("sample" in reverse && !reverse.done)
  assert.ok(reverse.sample.angleDeg!<0 && Math.abs(reverse.sample.rpm!+30)<1e-8)
  assert.ok(reverse.sample.audioSourcesPCM?.length===banks)
  const hold=await update({...args,crankDeg:reverse.sample.angleDeg,crankRpm:0})
  assert.ok("sample" in hold && !hold.done)
  assert.equal(hold.sample.angleDeg,reverse.sample.angleDeg)
  assert.equal(hold.sample.rpm,0)
  const forward=await update({...args,crankDeg:10,crankRpm:60})
  assert.ok("sample" in forward && forward.sample.angleDeg!>0 && Math.abs(forward.sample.rpm!-60)<1e-8)
  await assert.rejects(update({...args,crankDeg:10,crankRpm:NaN}),RangeError)
  const released=await update({...args,crankDeg:null})
  assert.ok("sample" in released && !released.done && released.sample.ms>forward.sample.ms)
})
