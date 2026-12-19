import assert from "node:assert/strict"
import {test} from "node:test"
import create from "../../examples/08-engine.ts"
import {probeStream,probeSound,runModes} from "../../sdk/index.ts"
import {session} from "../../sdk/viewer.ts"

const estimated=1, air=2, ambientPa=100000, deg=540, oneCycle=1
const ms=1000, hz=48000, pcmHeader=44, pcmMax=32767, pcmError=1e-7
const base64="base64", openThrottle=100, restricted=25, zeroLoad=0
const intervalMs=16, slow=0.05, normal=1
const liveRequest={timeline:true,solved:true} as const
const fullStep=1, noAdvance=0

test("3D air back pressure changes discharge and the probe alone drives the WAV",()=>{
  const engine=create()
  assert.equal(engine.settings.exhaust,air)
  engine.set({crankAngleDeg:deg,cycles:oneCycle})
  const {samples,audioWav}=engine.recording()
  const pulse=samples.findIndex(s=>s.probePa && s.probePa.some(p=>p>1))
  assert.ok(pulse>0 && samples[pulse].outletPa!>ambientPa)
  assert.ok(samples.some(s=>s.probePa && !s.exhaustKg))
  assert.equal(audioWav,probeSound(samples.map(({ms,intervalMs,probePa})=>({ms,intervalMs,probePa}))))
  const quiet=probeSound(samples.map(({probePa,...s})=>s))
  assert.ok(Buffer.from(quiet,base64).subarray(pcmHeader).every(v=>v===0))
  assert.notEqual(quiet,audioWav)
  engine.set({exhaust:estimated})
  const fast=engine.cycle()
  assert.ok(fast.every(s=>s.probePa===undefined))
  assert.notEqual(fast[pulse].massKg,samples[pulse].massKg)
  assert.notEqual(fast.at(-1)!.shaftWorkJ,samples.at(-1)!.shaftWorkJ)
})

test("3D audio agrees across split crank steps, muted steps and 1x playback of the bake",async()=>{
  const engine=create()
  engine.set({crankAngleDeg:deg,cycles:oneCycle})
  const {samples,audioWav}=engine.recording()
  const wav=Buffer.from(audioWav,base64)
  const expected=probeStream().begin(0,intervalMs,normal)
  for (const s of samples) expected.push(s)
  const reference=expected.finish()
  for (const [i,p] of reference.entries())
    assert.ok(Math.abs(p*pcmMax-wav.readInt16LE(pcmHeader+i*Int16Array.BYTES_PER_ELEMENT))<1)
  async function live(rate:number,parts:number,sound=true) {
    const update=session(engine)
    const scene=await update({autoStudy:true})
    assert.ok("motion" in scene && scene.motion && "live" in scene.motion)
    assert.equal(scene.motion.audioPhysicalHz,hz)
    const pcm:number[]=[], physical:number[]=[]
    let pressure=0
    for (let i=0;i<parts;i++) {
      const result=await update({advanceMs:intervalMs*rate/parts,audioRate:sound ? rate : 0})
      assert.ok("sample" in result && !result.done)
      assert.ok(!("probePa" in result.sample))
      pressure=result.sample.pressureBar!
      if (!sound) {assert.equal(result.sample.audioPCM,undefined);continue}
      const bytes=Buffer.from(result.sample.audioPCM!,base64)
      for (let j=0;j<bytes.length;j+=Float32Array.BYTES_PER_ELEMENT) pcm.push(bytes.readFloatLE(j))
      assert.equal(result.sample.audioPhysicalStartMs,physical.length*ms/hz)
      const direct=Buffer.from(result.sample.audioPhysicalPCM!,base64)
      for (let j=0;j<direct.length;j+=Float32Array.BYTES_PER_ELEMENT) physical.push(direct.readFloatLE(j))
    }
    if (sound) {
      assert.equal(physical.length,Math.floor(intervalMs*rate*hz/ms))
      assert.ok(physical.every((p,i)=>Math.abs(p-reference[i])<pcmError))
    }
    return {pcm,pressure}
  }
  for (const rate of [normal,slow]) {
    const a=await live(rate,fullStep), b=await live(rate,23)
    assert.equal(a.pcm.length,intervalMs*hz/ms)
    assert.equal(a.pcm.length,b.pcm.length)
    assert.ok(a.pcm.some(p=>p>0))
    assert.ok(a.pcm.every((p,i)=>Math.abs(p-b.pcm[i])<pcmError))
    assert.equal(a.pressure,(await live(rate,fullStep,false)).pressure)
  }
})

test("live controls retain the 3D field, crank position and clock while the motor runs",async()=>{
  const engine=create(),update=session(engine)
  const first=await update({autoStudy:true,values:{crankAngleDeg:deg,cycles:oneCycle}})
  assert.ok("parts" in first && first.parts)
  assert.equal(first.controls.find(c=>c.key==="throttlePct")?.value,openThrottle)
  assert.equal(first.controls.find(c=>c.key==="throttlePct")?.live,true)
  const cam=first.controls.find(c=>c.key==="camLift")
  assert.ok(cam?.pinned && !cam.live)
  const before=await update({advanceMs:fullStep})
  assert.ok("sample" in before && before.sample.outletPa!>ambientPa)
  // Sending the current cam dimensions along with edited drive inputs is safe.
  const edit=await update({...liveRequest,values:{throttlePct:restricted,loadMilliNm:zeroLoad,camLift:cam.value}})
  assert.ok("liveEdit" in edit && edit.liveEdit)
  assert.ok(!("parts" in edit))
  const next=await update({advanceMs:noAdvance})
  assert.ok("sample" in next && next.sample.ms>before.sample.ms)
  assert.ok(next.sample.outletPa!>ambientPa)
  assert.equal(engine.settings.throttlePct,restricted)
  assert.equal(engine.settings.loadMilliNm,zeroLoad)
  const baked=await update({...liveRequest,values:{runMode:runModes.baked}})
  assert.ok("motion" in baked && baked.motion && "audioWav" in baked.motion && baked.motion.audioWav)
  const rebuilt=await update({...liveRequest,values:{throttlePct:openThrottle}})
  assert.ok("motion" in rebuilt && rebuilt.motion && "audioWav" in rebuilt.motion)
})
