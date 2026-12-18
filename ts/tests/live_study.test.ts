import assert from "node:assert/strict"
import {test} from "node:test"
import createEngine from "../examples/engine.ts"
import createDisk from "../examples/burst-disk.ts"
import {exhaustSound,exhaustStream,runModes,maximumSpeed} from "../src/index.ts"
import {CYCLE_DEG} from "../src/EngineCycle.ts"
import {session} from "../viewer.ts"

const BASE64="base64", WAV_HEADER=44, HZ=48000, BAR=1e5
const TWO_CYCLES=2, ONE_STEP=0, DELTA_MS=10
const FRAME_LIMIT=200, GEOMETRY_ERROR=1e-12
const AUDIO_BYTES=Float32Array.BYTES_PER_ELEMENT, MS_PER_SECOND=1000, PCM_LIMIT=0.301
const REAL_TIME=1, SLOW=0.001, NEAR_EXHAUST_DEG=540, WALL_MS=100
const NO_JET=0, ESTIMATED_JET=1

function decodePCM(encoded:string|undefined) {
  assert.ok(encoded)
  const bytes=Buffer.from(encoded,BASE64)
  assert.equal(bytes.length%AUDIO_BYTES,0)
  return Array.from({length:bytes.length/AUDIO_BYTES},(_,i)=>bytes.readFloatLE(i*AUDIO_BYTES))
}

test("live sound retains all solver pulses across uneven frame boundaries and slow motion",async()=>{
  async function hear(rate:number,frames:number) {
    const model=createEngine()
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

test("live audio is opt-in, drops tails on mute, and stops emitting after a stall",async()=>{
  const model=createEngine()
  const update=session(model)
  await update({autoStudy:true,values:{spark:0}})
  await assert.rejects(update({advanceMs:DELTA_MS,audioRate:NaN}),RangeError)
  await assert.rejects(update({advanceMs:DELTA_MS,audioRate:Number.MIN_VALUE}),RangeError)
  for (const audioRate of [undefined,0]) {
    const muted=await update({advanceMs:DELTA_MS,audioRate})
    assert.ok("sample" in muted && muted.sample.audioPCM===undefined)
  }
  const step=await update({advanceMs:ONE_STEP,audioRate:REAL_TIME})
  assert.ok("sample" in step && step.sample.audioPCM===undefined)
  for (let i=0;i<FRAME_LIMIT;i++) {
    const result=await update({advanceMs:DELTA_MS,audioRate:REAL_TIME})
    assert.ok("sample" in result)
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
  assert.equal(scene.motion.samples.length,1)
  assert.equal(scene.motion.audioWav,undefined)
  const reference=model.cycle()
  for (let i=1;i<FRAME_LIMIT;i++) {
    const frame=await update({advanceMs:ONE_STEP})
    assert.ok("sample" in frame && !frame.done)
    const {gas,pressureBar,ms,vectors}=frame.sample
    assert.ok(gas && vectors)
    assert.equal(ms,reference[i].ms)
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
  assert.equal(scene.motion.audioHz,undefined)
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

test("estimated jet noise changes the signal without altering gas exchange or shaft work",()=>{
  const engine=createEngine()
  engine.set({cycles:1,jetNoise:NO_JET})
  const dry=engine.recording()
  engine.set({jetNoise:ESTIMATED_JET})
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
