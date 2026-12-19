import assert from "node:assert/strict"
import {test} from "node:test"
import createEngine from "../../examples/08-engine.ts"
import createDisk from "../../examples/06-burst-disk.ts"
import {exhaustSound,exhaustStream,runModes,maximumSpeed} from "../../sdk/index.ts"
import {ventSound} from "../../sdk/ExhaustSound.ts"
import {CYCLE_DEG} from "../../sdk/EngineCycle.ts"
import {session} from "../../sdk/viewer.ts"

const BASE64="base64", WAV_HEADER=44, HZ=48000, BAR=1e5
const TWO_CYCLES=2, ONE_STEP=0, DELTA_MS=10
const FRAME_LIMIT=200, GEOMETRY_ERROR=1e-12
const AUDIO_BYTES=Float32Array.BYTES_PER_ELEMENT, MS_PER_SECOND=1000, PCM_LIMIT=0.301
const REAL_TIME=1, SLOW=0.001, NEAR_EXHAUST_DEG=540, WALL_MS=100
const INSPECTION_RATE=0.0001, AUDIO_CHUNK_MS=10, MICRO_INTERVAL_MS=INSPECTION_RATE*AUDIO_CHUNK_MS
const DISK_INTERVAL_MS=0.02, VENT_AT_MS=0.36, QUIET_HEAT=100
const DISK_RECORDING_MS=1.6, AUDIBLE_PEAK=0.01, ROUNDING_SAMPLES=1e-8
const TRANSIENT_TAIL_MS=12
const WAV_SAMPLE_BYTES=2, WAV_SCALE=2**15-1, PCM_TOLERANCE=1/WAV_SCALE
const NO_JET=0, ESTIMATED_JET=1
const chamberStride=9, traceWidth=2
const DISPLAY_HZ=60, DISPLAY_MS=MS_PER_SECOND/DISPLAY_HZ, BURST_WINDOW_MS=0.6

function decodePCM(encoded:string|undefined) {
  assert.ok(encoded)
  const bytes=Buffer.from(encoded,BASE64)
  assert.equal(bytes.length%AUDIO_BYTES,0)
  return Array.from({length:bytes.length/AUDIO_BYTES},(_,i)=>bytes.readFloatLE(i*AUDIO_BYTES))
}

test("live sound retains all solver pulses across uneven frame boundaries and slow motion",async()=>{
  async function hear(rate:number,frames:number) {
    const model=createEngine()
    model.set({exhaust:ESTIMATED_JET})
    if (rate===SLOW) model.set({crankAngleDeg:NEAR_EXHAUST_DEG})
    const firstPulse=model.cycle().find(s=>s.exhaustKg>0)!
    const update=session(model)
    const scene=await update({autoStudy:true})
    assert.ok("motion" in scene && scene.motion && "live" in scene.motion)
    assert.equal(scene.motion.audioHz,HZ)
    const pcm:number[]=[]
    for (let i=0;i<frames;i++) {
      const result=await update({advanceMs:WALL_MS*rate/frames,audioRate:rate})
      assert.ok("sample" in result && !result.done)
      pcm.push(...decodePCM(result.sample.audioPCM))
    }
    assert.equal(pcm.length,HZ*WALL_MS/MS_PER_SECOND)
    assert.ok(pcm.every(p=>Math.abs(p)<PCM_LIMIT))
    assert.equal(pcm.findIndex(p=>p!==0),Math.floor(firstPulse.ms*HZ/(rate*MS_PER_SECOND)))
    return pcm
  }
  for (const rate of [REAL_TIME,SLOW]) {
    const coarse=await hear(rate,5), fine=await hear(rate,17)
    assert.ok(coarse.every((value,i)=>Math.abs(value-fine[i])<1e-7))
  }
})

test("live PCM follows the requested clock through substep rate changes and checkpoint restore",async()=>{
  const update=session(createEngine())
  await update({autoStudy:true,values:{crankAngleDeg:NEAR_EXHAUST_DEG}})
  const first=await update({advanceMs:MICRO_INTERVAL_MS,audioRate:REAL_TIME})
  assert.ok("sample" in first && first.checkpoint)
  assert.equal(first.sample.audioStartMs,0)
  assert.equal(first.sample.audioEndMs,MICRO_INTERVAL_MS)
  assert.equal(first.sample.audioPCM,"") // Shorter than a single audio sample.
  assert.deepEqual(first.sample.chamberTrace?.slice(-traceWidth),[first.sample.ms,first.sample.gas?.at(-1)])
  const slow={advanceMs:MICRO_INTERVAL_MS,audioRate:INSPECTION_RATE}
  const next=await update(slow)
  assert.ok("sample" in next && !next.checkpoint)
  assert.equal(next.sample.ms,first.sample.ms)
  assert.deepEqual(next.sample.chamberTrace,[first.sample.ms,first.sample.gas?.at(-1)])
  assert.equal(next.sample.audioStartMs,first.sample.audioEndMs)
  assert.equal(next.sample.audioEndMs,MICRO_INTERVAL_MS+slow.advanceMs)
  assert.ok(next.sample.audioEndMs<next.sample.ms)
  assert.equal(decodePCM(next.sample.audioPCM).length,HZ*AUDIO_CHUNK_MS/MS_PER_SECOND)
  await update({advanceMs:DELTA_MS,audioRate:REAL_TIME})
  await update({resumeFrom:first.checkpoint.id})
  const replay=await update(slow)
  assert.ok("sample" in replay)
  assert.deepEqual(replay.sample,next.sample)
})

test("chamber microphone retains solved pressures across display stride and live blocks",async()=>{
  const engine=createEngine()
  engine.set({cycles:1})
  const record=engine.recording
  engine.recording=()=>record({displayStride:chamberStride})
  const reference=engine.recording().samples
  const points=reference.flatMap(({ms,pressureBar})=>[ms,pressureBar*BAR])
  const update=session(engine)
  const scene=await update({autoStudy:true})
  assert.ok("motion" in scene && scene.motion && "housing" in scene.motion && scene.motion.housing)
  const {barrel,head}=engine.resolve().parts.frame.parts
  const shell=scene.motion.housing
  assert.equal(shell.lengthMM,barrel.depth)
  assert.equal(shell.radiusMM,engine.settings.bore/2)
  assert.equal(shell.youngPa,barrel.mat!.youngsModulus)
  assert.equal(shell.capMaterial?.youngPa,head.mat!.youngsModulus)
  assert.equal(shell.capMaterial?.densityKgM3,head.mat!.density)
  const result=await update({advanceMs:DELTA_MS,audioRate:REAL_TIME})
  assert.ok("sample" in result && result.steps>1)
  assert.deepEqual(result.sample.chamberTrace,points.slice(0,traceWidth*(result.steps+1)))
  const replay=await update({solved:true,values:{runMode:runModes.baked}})
  assert.ok("motion" in replay && replay.motion && "chamberTrace" in replay.motion)
  assert.ok(replay.motion.samples.length<reference.length)
  assert.deepEqual(replay.motion.chamberTrace,points)
  assert.deepEqual(replay.motion.housing,shell)
})

test("sealed disk can be measured inside while the direct vent signal remains silent",async()=>{
  const update=session(createDisk())
  await update({autoStudy:true,values:{mesh:0,heatJ:QUIET_HEAT}})
  const result=await update({advanceMs:DISK_INTERVAL_MS,audioRate:SLOW})
  assert.ok("sample" in result && result.sample.chamberTrace)
  assert.ok(result.sample.chamberTrace.at(-1)!>result.sample.chamberTrace[1])
  assert.ok(decodePCM(result.sample.audioPCM).every(sample=>sample===0))
  const next=await update({advanceMs:DISK_INTERVAL_MS,audioRate:SLOW})
  assert.ok("sample" in next && decodePCM(next.sample.audioPhysicalPCM).every(sample=>sample===0))
})

test("1× disk audio follows solved time through rate changes, sub-sample blocks, rewind and bake",async()=>{
  const update=session(createDisk())
  const live=await update({autoStudy:true,values:{mesh:0}})
  assert.ok("motion" in live && live.motion && "live" in live.motion)
  assert.equal(live.motion.audioPhysicalHz,HZ)
  assert.equal(live.motion.audioTransient,true)
  assert.equal(live.motion.audioTailWav,undefined)
  assert.equal(live.motion.audioPhysicalWav,undefined)
  const rates=[SLOW,INSPECTION_RATE,REAL_TIME]
  const physical:number[]=[]
  let resumeFrom:number|undefined
  for (let i=1;i<=Math.round(DISK_RECORDING_MS/DISK_INTERVAL_MS);i++) {
    const tick={advanceMs:DISK_INTERVAL_MS,audioRate:rates[i%rates.length]}
    const result=await update(tick)
    assert.ok("sample" in result)
    const {audioPhysicalPCM,audioPhysicalStartMs}=result.sample
    assert.equal(audioPhysicalStartMs,physical.length*MS_PER_SECOND/HZ)
    assert.equal(typeof audioPhysicalPCM,"string")
    if (audioPhysicalPCM) physical.push(...decodePCM(audioPhysicalPCM))
    assert.equal(physical.length,Math.floor(i*DISK_INTERVAL_MS*HZ/MS_PER_SECOND+ROUNDING_SAMPLES))
    if (resumeFrom!==undefined) {
      await update({resumeFrom})
      const replay=await update(tick)
      assert.ok("sample" in replay)
      assert.equal(replay.sample.audioPhysicalStartMs,audioPhysicalStartMs)
      assert.equal(replay.sample.audioPhysicalPCM,audioPhysicalPCM)
      assert.equal(replay.sample.audioPCM,result.sample.audioPCM)
      resumeFrom=undefined
    }
    if (i===Math.round(VENT_AT_MS/DISK_INTERVAL_MS)) {
      assert.ok(result.checkpoint)
      resumeFrom=result.checkpoint.id
    }
  }
  assert.ok(Math.max(...physical.map(Math.abs))>AUDIBLE_PEAK)
  const baked=await update({solved:true,values:{runMode:runModes.baked}})
  assert.ok("motion" in baked && baked.motion && "audioPhysicalWav" in baked.motion)
  const {audioPhysicalWav,audioWav,audioScale,audioTailWav,audioTransient}=baked.motion
  assert.equal(audioTransient,true)
  assert.ok(audioPhysicalWav && audioWav && audioTailWav)
  assert.equal(audioScale,SLOW)
  const pcm=Buffer.from(audioPhysicalWav,BASE64).subarray(WAV_HEADER)
  assert.equal(pcm.length,physical.length*WAV_SAMPLE_BYTES)
  assert.equal(Buffer.from(audioWav,BASE64).length-WAV_HEADER,
    Math.round(DISK_RECORDING_MS*HZ/(MS_PER_SECOND*SLOW))*WAV_SAMPLE_BYTES)
  for (const [i,p] of physical.entries())
    assert.ok(Math.abs(p-pcm.readInt16LE(i*WAV_SAMPLE_BYTES)/WAV_SCALE)<PCM_TOLERANCE)
  // The separate tail is exactly the continuation of the monitor under
  // zero input, including the fractional frame left by the short take.
  const tail=Buffer.from(audioTailWav,BASE64).subarray(WAV_HEADER)
  assert.equal(tail.length,TRANSIENT_TAIL_MS*HZ/MS_PER_SECOND*WAV_SAMPLE_BYTES)
  assert.ok(tail.readInt16LE(0))
  assert.equal(tail.readInt16LE(tail.length-WAV_SAMPLE_BYTES),0)
  const end=baked.motion.samples.at(-1)!.ms
  assert.equal(end,DISK_RECORDING_MS)
  const direct=baked.motion.samples.map(({ms,intervalMs,exhaustKg})=>({ms,intervalMs,exhaustKg}))
  const padded=ventSound([...direct,{ms:end+TRANSIENT_TAIL_MS}],REAL_TIME)
  assert.deepEqual(Buffer.concat([pcm,tail]),Buffer.from(padded,BASE64).subarray(WAV_HEADER))
})

test("the capped Live disk at requested 1× feeds every wall-clock frame and preserves the solver timestamps",async()=>{
  const disk=createDisk(),update=session(disk)
  const scene=await update({autoStudy:true})
  assert.ok("motion" in scene && scene.motion && "housing" in scene.motion && scene.motion.housing)
  const {bottom,liner,shoulder}=disk.resolve().parts.chamber.parts
  assert.equal(scene.motion.housing.capMM,bottom.depth)
  assert.equal(scene.motion.housing.lengthMM,shoulder.top-liner.bottom)
  const cap=disk.live()!.maxAdvanceMs
  let end=0, heard=false
  for (let i=0;i<Math.ceil(BURST_WINDOW_MS/cap);i++) {
    const result=await update({advanceMs:DISPLAY_MS,audioRate:REAL_TIME})
    assert.ok("sample" in result && !result.done)
    assert.equal(result.sample.audioStartMs,end)
    end+=cap
    assert.equal(result.sample.audioEndMs,end)
    const pcm=decodePCM(result.sample.audioPCM)
    assert.equal(pcm.length,HZ/DISPLAY_HZ)
    heard ||= pcm.some(v=>v!==0)
  }
  assert.ok(heard)
})

test("live audio is opt-in, drops tails on mute, and stops emitting after a stall",async()=>{
  const model=createEngine()
  const update=session(model)
  await update({autoStudy:true,values:{spark:0}})
  await assert.rejects(update({advanceMs:DELTA_MS,audioRate:NaN}),RangeError)
  await assert.rejects(update({advanceMs:DELTA_MS,audioRate:Number.MIN_VALUE}),RangeError)
  for (const audioRate of [undefined,0]) {
    const muted=await update({advanceMs:DELTA_MS,audioRate})
    assert.ok("sample" in muted && muted.sample.audioPCM===undefined)
    assert.equal(muted.sample.audioPhysicalPCM,undefined)
  }
  const step=await update({advanceMs:ONE_STEP,audioRate:REAL_TIME})
  assert.ok("sample" in step && step.sample.audioPCM===undefined)
  assert.equal(step.sample.audioStartMs,undefined)
  assert.equal(step.sample.audioEndMs,undefined)
  assert.equal(step.sample.audioPhysicalPCM,undefined)
  assert.equal(step.sample.audioPhysicalStartMs,undefined)
  for (let i=0;i<FRAME_LIMIT;i++) {
    const result=await update({advanceMs:DELTA_MS,audioRate:REAL_TIME})
    assert.ok("sample" in result)
    if (!i) assert.equal(result.sample.audioPhysicalStartMs,step.sample.ms)
    if (result.done) break
  }
  const stopped=await update({advanceMs:DELTA_MS,audioRate:REAL_TIME})
  assert.ok("sample" in stopped && stopped.done && stopped.sample.audioPCM===undefined)
  const stream=exhaustStream()
  const block=stream.begin(0,DELTA_MS,REAL_TIME)
  block.push({ms:DELTA_MS,exhaustKg:1e-5})
  assert.ok(block.finish().every(p=>p===0))
  assert.ok(stream.begin(DELTA_MS,DELTA_MS*SLOW,SLOW).finish().some(p=>p!==0))
  stream.reset()
  assert.ok(stream.begin(0,DELTA_MS,REAL_TIME).finish().every(p=>p===0))
})

test("Live advances on request, agrees with the recording and crosses the original end",async()=>{
  const model=createEngine()
  const recorded=model.recording
  let renders=0
  model.recording=()=>{ ++renders; return recorded() }
  const update=session(model)
  const scene=await update({autoStudy:true,values:{cycles:TWO_CYCLES}})
  assert.ok("motion" in scene && scene.motion && "live" in scene.motion)
  assert.ok(scene.motion.live)
  assert.equal(scene.motion.playbackScale,REAL_TIME)
  assert.deepEqual(scene.motion.readouts?.map(r=>r.field),
    ["angleDeg","pressureBar","temperatureK","rpm","torqueNm","mm","velocity"])
  assert.equal(scene.motion.readouts?.find(r=>r.field==="pressureBar")?.unit,"bar abs")
  assert.equal(scene.motion.samples.length,1)
  assert.equal(scene.motion.audioWav,undefined)
  const reference=model.cycle()
  for (let i=1;i<FRAME_LIMIT;i++) {
    const frame=await update({advanceMs:ONE_STEP})
    assert.ok("sample" in frame && !frame.done)
    const {gas,pressureBar,ms,vectors}=frame.sample
    assert.ok(gas && vectors)
    assert.equal(ms,reference[i].ms)
    assert.equal(frame.sample.phaseLabel,reference[i].stroke+(reference[i].spark ? " · Spark" : ""))
    for (const {field} of scene.motion.readouts!) assert.ok(Number.isFinite(frame.sample[field]))
    assert.equal(pressureBar,reference[i].pressureBar)
    assert.equal(gas[3],reference[i].pressureBar*BAR)
    assert.ok(Math.abs(Math.PI*gas[2]**2*gas[1]-reference[i].volumeM3)<GEOMETRY_ERROR)
    assert.equal(frame.sample.maxSpeed, maximumSpeed(vectors))
  }
  await assert.rejects(update({advanceMs:NaN}),RangeError)
  let end=0
  for(let i=0;i<TWO_CYCLES;i++) {
    const next=await update({advanceMs:DELTA_MS*TWO_CYCLES})
    assert.ok("sample" in next && next.sample.ms>end && !next.done)
    end=next.sample.ms
  }
  assert.ok(end>reference.at(-1)!.ms)
  assert.equal(renders,0)
  const replay=await update({values:{runMode:runModes.recorded},solved:true})
  assert.ok("motion" in replay && replay.motion && "live" in replay.motion)
  assert.ok(!replay.motion.live && replay.motion.audioWav)
  assert.equal(replay.motion.audioHz,undefined)
  assert.equal(renders,1)
  assert.equal(replay.motion.samples.length,TWO_CYCLES*CYCLE_DEG+1)
  assert.equal(replay.motion.samples.filter(f=>f.spark).length,TWO_CYCLES)
  assert.deepEqual(replay.motion.readouts,scene.motion.readouts)
  assert.ok(replay.motion.samples.filter(f=>f.spark).every(f=>f.phaseLabel?.endsWith(" · Spark")))
  await assert.rejects(update({advanceMs:ONE_STEP}),RangeError)
  const back=await update({values:{runMode:runModes.live},solved:true})
  assert.ok("motion" in back && back.motion && "live" in back.motion && back.motion.live)
  assert.equal(back.motion.samples[0].ms,0)
  assert.equal(renders,1)
})

test("Live fracture retains the current mesh for exports and advances past recorded time",async()=>{
  const disk=createDisk()
  const update=session(disk)
  const scene=await update({autoStudy:true,values:{mesh:0}})
  assert.ok("motion" in scene && scene.motion && "live" in scene.motion && scene.motion.live)
  assert.equal(scene.motion.audioHz,HZ)
  assert.ok(scene.motion.audioLabel)
  assert.deepEqual(scene.motion.readouts,disk.readouts)
  const first=scene.motion.samples[0]
  assert.ok(first.replacement?.triangles)
  const size=first.replacement.triangles.length
  const reference=disk.recording()
  for (let i=1;i<=reference.samples.length;i++) {
    const result=await update({advanceMs:ONE_STEP})
    assert.ok("sample" in result && !result.done)
    const sample=result.sample
    assert.ok(sample.replacement?.triangles && sample.replacement.triangles.length>=size)
    assert.equal(sample.replacement.grams,first.replacement.grams)
    if (i<reference.samples.length) {
      assert.equal(sample.pressureBar,reference.samples[i].pressureBar)
      assert.equal(sample.ms,reference.samples[i].ms)
      assert.equal(sample.replacement.triangles,Buffer.from(reference.samples[i].replacement.triangles.buffer).toString(BASE64))
    } else assert.ok(sample.ms>reference.samples.at(-1)!.ms)
  }
})

test("disk sound follows the solved vent, matches the bake and stays silent under a sealed cover",()=>{
  const disk=createDisk()
  disk.set({mesh:0})
  const {samples,audioWav,audioScale,audioPhysicalWav}=disk.recording()
  assert.equal(audioScale,SLOW)
  // Removing noise energy cannot change either clean render. Opting into
  // the legacy mix still produces a distinct sound for the same samples.
  const direct=samples.map(({ms,intervalMs,exhaustKg})=>({ms,intervalMs,exhaustKg}))
  assert.equal(ventSound(direct,audioScale),audioWav)
  assert.equal(ventSound(direct,REAL_TIME),audioPhysicalWav)
  assert.notEqual(ventSound(samples,REAL_TIME),audioPhysicalWav)
  const pcm=Buffer.from(audioWav,BASE64).subarray(WAV_HEADER)
  const framesPerMs=HZ/(MS_PER_SECOND*audioScale)
  assert.equal(pcm.length,WAV_SAMPLE_BYTES*Math.round(framesPerMs*samples.at(-1)!.ms))
  const monitor=disk.live()!.audio
  let count=0, heard=false
  for (const sample of samples.slice(1)) {
    const block=monitor.begin(sample.ms-sample.intervalMs,sample.intervalMs,audioScale)
    block.push(sample)
    for (const value of block.finish()) {
      assert.ok(Math.abs(value)<PCM_LIMIT)
      if (!sample.massOut) assert.equal(value,0)
      if (sample.flow>0 && value!==0) heard=true
      assert.ok(Math.abs(value-pcm.readInt16LE(WAV_SAMPLE_BYTES*count++)/WAV_SCALE)<PCM_TOLERANCE)
    }
  }
  assert.ok(heard)
  assert.equal(count*WAV_SAMPLE_BYTES,pcm.length)
  disk.set({heatJ:QUIET_HEAT})
  const sealed=disk.recording()
  assert.ok(sealed.samples.some(frame=>frame.pressureBar>1))
  assert.ok(sealed.samples.every(frame=>!frame.openingArea))
  assert.ok(Buffer.from(sealed.audioWav,BASE64).subarray(WAV_HEADER).every(byte=>!byte))
  assert.ok(Buffer.from(sealed.audioTailWav,BASE64).subarray(WAV_HEADER).every(byte=>!byte))
})

test("filtered disk sound spans sub-frame audio blocks at 0.0001× and a checkpoint replays the same signal",async()=>{
  const update=session(createDisk())
  await update({autoStudy:true})
  for (let i=0;i<Math.round(VENT_AT_MS/DISK_INTERVAL_MS);i++) await update({advanceMs:ONE_STEP})
  const tick={advanceMs:MICRO_INTERVAL_MS,audioRate:INSPECTION_RATE}
  const first=await update(tick), second=await update(tick)
  assert.ok("sample" in first && first.checkpoint && "sample" in second)
  assert.equal(first.sample.ms,second.sample.ms)
  for (const {sample} of [first,second]) {
    const chunk=decodePCM(sample.audioPCM)
    assert.equal(chunk.length,HZ*AUDIO_CHUNK_MS/MS_PER_SECOND)
    assert.ok(chunk.some(value=>value!==0))
  }
  assert.notEqual(second.sample.audioPCM,first.sample.audioPCM)
  await update({resumeFrom:first.checkpoint.id})
  const replay=await update(tick)
  assert.ok("sample" in replay)
  assert.equal(replay.sample.audioPCM,second.sample.audioPCM)
})

test("estimated jet noise changes the signal without altering gas exchange or shaft work",()=>{
  const engine=createEngine()
  engine.set({cycles:1,exhaust:NO_JET})
  const dry=engine.recording()
  engine.set({exhaust:ESTIMATED_JET})
  const wet=engine.recording()
  assert.notEqual(wet.audioWav,dry.audioWav)
  assert.deepEqual(wet.samples,dry.samples)
  assert.equal(dry.audioWav,exhaustSound(wet.samples,false))
  const live=engine.live()!
  const block=live.audio.begin(0,WALL_MS,REAL_TIME)
  for (const step of wet.samples) block.push(step)
  const pcm=block.finish()
  const wav=Buffer.from(wet.audioWav,BASE64)
  const peak=Math.max(...pcm.map(Math.abs))
  const maxInt=2**15-1
  const scaled=0.30*maxInt/peak
  assert.ok(peak>0 && peak<PCM_LIMIT)
  for (let i=0;i<(wav.length-WAV_HEADER)/Int16Array.BYTES_PER_ELEMENT;++i) {
    const sample=wav.readInt16LE(WAV_HEADER+i*Int16Array.BYTES_PER_ELEMENT)
    assert.ok(Math.abs(sample-pcm[i]*scaled)<1)
  }
})

test("recorded exhaust preview uses the solved mass history at physical speed",()=>{
  const engine=createEngine()
  const {samples,audioWav,stalled}=engine.recording()
  assert.equal(stalled,false)
  assert.ok(samples.some(s=>s.exhaustKg>0))
  assert.equal(samples.filter(s=>s.spark).length,engine.settings.cycles)
  const wav=Buffer.from(audioWav,BASE64)
  assert.equal(wav.toString("ascii",0,4),"RIFF")
  assert.equal(wav.readUInt32LE(24),HZ)
  assert.equal(wav.readUInt32LE(40),wav.length-WAV_HEADER)
  assert.ok(wav.subarray(WAV_HEADER).some(b=>b!==0))
  const noExhaust=exhaustSound(samples.map(({ms})=>({ms,exhaustKg:0})))
  assert.ok(Buffer.from(noExhaust,BASE64).subarray(WAV_HEADER).every(b=>b===0))
  engine.set({spark:0})
  const cold=engine.recording()
  assert.ok(cold.stalled)
  assert.ok(cold.samples.every(s=>s.spark===0))
  assert.notEqual(cold.audioWav,audioWav)
})

test("shaft load extracts energy across cycles and keeps the engine running under power",()=>{
  const engine=createEngine()
  const {samples}=engine.recording()
  const first=samples[0],last=samples.at(-1)!
  assert.ok(last.loadWorkJ>0)
  assert.ok(Math.abs(last.kineticJ-first.kineticJ-last.shaftWorkJ+last.loadWorkJ)<1e-8)
  assert.ok(last.rpm<first.rpm*TWO_CYCLES)
})
