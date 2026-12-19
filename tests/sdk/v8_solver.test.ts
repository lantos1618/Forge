import assert from "node:assert/strict"
import { test } from "node:test"
import { CYCLE_DEG, RAD_PER_RPM, linkage } from "../../sdk/EngineCycle.ts"
import { bankTiltDeg, cylinderPhaseDeg, firingOrder, v8Cycle, v8Steps, v8Valve, type V8Frame } from "../../sdk/V8Cycle.ts"
import { v8Pipes } from "../../sdk/V8Geometry.ts"
import { v8Stream, v8Sound, type V8Audio } from "../../sdk/V8Sound.ts"

const TURN=CYCLE_DEG/2, TDC=TURN, QUARTER=TURN/4, BANK=2, COUNT=8, FULL=1
const IDLE={boreM:0.095,strokeM:0.088,rodM:0.15,clearanceM:0.01,
  pistonKg:0.524,rodKg:0.726,inertiaKgM2:0.145,initialRpm:950,loadNm:170,
  throttle:0.13,heatJ:680,advanceDeg:16,camDurationDeg:220,valve:v8Valve}
const FIRING_ANGLE=TDC-IDLE.advanceDeg, START=405, DRAG=30, NEW_BORE=0.1
const MASS_EPS=1e-17, ENERGY_EPS=1e-7, LEVEL_EPS=3e-6, ANGLE_EPS=1e-10
const HEADER=44, PCM_MAX=32767, SECOND_MS=1000, BLOCK_MS=500, WARMUP_MS=500
const BANK_ORDERS=[1.5,2.5], FIRING_ORDER=COUNT/BANK, RPM_PER_HZ=60
const MIN_ORDER_FRACTION=0.03, HIGH_RPM=3740, AUDIO_CYCLES=12, FULL_CYCLES=40
const SPLIT_MS=43.1234, CLIP_MS=105.59, EARLIEST_MS=2, MIN_DELAY_MS=4
const PULSE_KG=5e-7, MAX_OUTPUT=0.6, STALL="Unexpected V8 stall"
const close=(a:number,b:number,eps=ENERGY_EPS)=>assert.ok(Math.abs(a-b)<eps,`${a} vs ${b}`)

test("paired pistons share a journal and all eight charges ignite in cross-plane order",()=>{
  const turn=v8Cycle(IDLE,FIRING_ANGLE)
  const sparks=turn.filter(f=>f.spark)
  assert.deepEqual(sparks.map(f=>f.firingCylinder),firingOrder)
  const pins=new Set<number>()
  for (const [i,s] of sparks.entries()) {
    assert.equal(s.angleDeg,FIRING_ANGLE+i*QUARTER)
    const c=s.cylinders[s.firingCylinder-1]
    assert.equal(c.angleDeg,FIRING_ANGLE)
    assert.equal(c.spark,1)
    assert.equal(c.angleDeg,cylinderPhaseDeg(s.angleDeg,c.id))
    assert.equal(s.cylinders.filter(c=>c.spark).length,1)
    const mate=c.id%2 ? c.id+1 : c.id-1
    const pin=(c.angleDeg+bankTiltDeg(c.id))%TURN
    assert.equal(pin,(s.cylinders[mate-1].angleDeg+bankTiltDeg(mate)+TURN)%TURN)
    pins.add((pin-s.angleDeg%CYCLE_DEG+CYCLE_DEG)%TURN)
  }
  assert.equal(pins.size,COUNT/BANK)
})

test("V8 accumulates mass, energy and shaft work with the common inertia counted once",()=>{
  const frames=v8Cycle({...IDLE,throttle:FULL},START)
  const [first]=frames
  for (const [n,s] of frames.entries()) {
    let inertia=IDLE.inertiaKgM2, torque=0
    for (const [i,c] of s.cylinders.entries()) {
      assert.ok(c.massKg>0 && c.temperatureK>0 && c.pressureBar>0)
      if (n) close(c.massKg-frames[n-1].cylinders[i].massKg,c.intakeKg-c.exhaustKg,MASS_EPS)
      const k=linkage(IDLE,c.angleDeg)
      inertia+=k.inertia-IDLE.inertiaKgM2
      torque+=c.torqueNm
      close(c.velocity,k.slope*s.rpm*RAD_PER_RPM,ANGLE_EPS)
    }
    close(torque,s.torqueNm)
    close(s.kineticJ,inertia*(s.rpm*RAD_PER_RPM)**2/2)
    close(s.kineticJ-first.kineticJ,s.shaftWorkJ-s.loadWorkJ)
    close(s.internalJ-first.internalJ,s.heatJ+s.enthalpyJ-s.gasWorkJ)
    if (n) close(s.ms-frames[n-1].ms,s.intervalMs)
  }
  const end=frames.at(-1)!
  assert.ok(end.rpm>first.rpm && end.heatJ>0 && end.loadWorkJ>0)
})

test("resizing, grabbing and holding preserve the shared crank energy ledger",()=>{
  const spec={...IDLE}, grip={targetDeg:START}
  const solver=v8Steps(spec,START,Infinity,grip)
  function step() {
    const next=solver.next()
    if (next.done) assert.fail(STALL)
    return next.value
  }
  const first=step()
  spec.boreM=NEW_BORE
  let last=step()
  assert.ok(last.resizeGasJ<0)
  for (let i=0;i<CYCLE_DEG && last.rpm;i++) last=step()
  close(last.kineticJ,0)
  close(last.kineticJ-first.kineticJ,last.shaftWorkJ-last.loadWorkJ+last.gripWorkJ+last.resizeKineticJ)
  close(last.internalJ-first.internalJ,last.heatJ+last.enthalpyJ-last.gasWorkJ+last.resizeGasJ)
  const held=step()
  assert.equal(held.angleDeg,last.angleDeg)
  assert.ok(held.ms>last.ms)
  grip.targetDeg+=DRAG
  assert.ok(step().rpm>0)
})

function nextFrame(solver:ReturnType<typeof v8Steps>) {
  const next=solver.next()
  if (next.done) assert.fail(STALL)
  return next.value
}

const pipes={...v8Pipes(IDLE,64),pitchM:0.01475}
test("Auto honors the headless override while explicit runs and rewinds keep their backend",()=>{
  const original=process.env.FORGE_MANIFOLD_BACKEND
  const spec={...IDLE,manifold:pipes}
  try {
    process.env.FORGE_MANIFOLD_BACKEND="cpu"
    const solver=v8Steps(spec,START)
    assert.equal(solver.backend,"cpu")
    nextFrame(solver)
    nextFrame(solver)
    const checkpoint=solver.checkpoint(), profile=solver.profile!()
    assert.ok(profile.substeps>0 && profile.wallMs>0)
    assert.equal(profile.gpuMs,0)
    process.env.FORGE_MANIFOLD_BACKEND="metal"
    assert.equal(v8Steps({...IDLE,manifold:{...pipes,backend:"cpu"}}).backend,"cpu")
    const restored=v8Steps(spec,START,Infinity,undefined,checkpoint)
    assert.equal(restored.backend,"cpu")
    nextFrame(restored)
    assert.deepEqual(nextFrame(restored),nextFrame(solver))
    assert.ok(solver.profile!().substeps>profile.substeps)
    process.env.FORGE_MANIFOLD_BACKEND="invalid"
    assert.throws(()=>v8Steps(spec),/FORGE_MANIFOLD_BACKEND/)
    const preview=v8Steps(IDLE)
    assert.equal(preview.backend,undefined)
    assert.equal(preview.profile,undefined)
  } finally {
    if (original===undefined) delete process.env.FORGE_MANIFOLD_BACKEND
    else process.env.FORGE_MANIFOLD_BACKEND=original
  }
})

test("explicit Metal solves the coupled grid or reports an unavailable device",t=>{
  let solver
  try {
    solver=v8Steps({...IDLE,manifold:{...pipes,backend:"metal"}},START)
  } catch (error) {
    if (!(error instanceof Error) || !/Metal unavailable for 3D exhaust/.test(error.message)) throw error
    return t.skip(error.message)
  }
  assert.equal(solver.backend,"metal")
  nextFrame(solver)
  assert.equal(nextFrame(solver).tailPa?.length,BANK)
  const profile=solver.profile!()
  assert.ok(profile.submissions>0 && profile.substeps>0)
  const restored=v8Steps({...IDLE,manifold:pipes},START,Infinity,undefined,solver.checkpoint())
  assert.equal(restored.backend,"metal")
  nextFrame(restored)
  assert.deepEqual(nextFrame(restored),nextFrame(solver))
})

test("a measured hand turn drives both banks backwards through zero at the actual signed speed",()=>{
  const spec={...IDLE,manifold:{...pipes,backend:"cpu" as const}}
  const grip={targetDeg:0,driveRpm:0}, solver=v8Steps(spec,0,Infinity,grip)
  const initial=nextFrame(solver)
  let frame=nextFrame(solver)
  assert.equal(frame.rpm,0)
  close(frame.detentLossJ,initial.kineticJ)
  close(frame.gripNm,-frame.torqueNm)
  grip.targetDeg=-2.5
  grip.driveRpm=-30
  for (let i=0;i<10 && frame.angleDeg>grip.targetDeg;i++) {
    const prior=frame
    if (i===3) spec.boreM=NEW_BORE
    frame=nextFrame(solver)
    assert.ok(frame.ms>prior.ms && frame.intervalMs<=2+ANGLE_EPS)
    assert.ok(frame.angleDeg<prior.angleDeg && frame.angleDeg>=grip.targetDeg)
    close(frame.rpm,grip.driveRpm)
    close((frame.angleDeg-prior.angleDeg)/frame.intervalMs*SECOND_MS*RPM_PER_HZ/TURN,frame.rpm)
    assert.ok(frame.loadWorkJ>=prior.loadWorkJ && frame.loadTorqueNm<0)
    assert.equal(frame.heatJ,0)
    assert.equal(frame.spark,0)
    for (const c of frame.cylinders) {
      assert.ok(c.angleDeg>=0 && c.angleDeg<CYCLE_DEG)
      close(c.velocity,linkage(spec,c.angleDeg).slope*frame.rpm*RAD_PER_RPM,ANGLE_EPS)
      close(c.massKg-prior.cylinders[c.id-1].massKg,c.intakeKg-c.exhaustKg,MASS_EPS)
    }
    close(frame.kineticJ-initial.kineticJ,
      frame.shaftWorkJ+frame.gripWorkJ+frame.resizeKineticJ-frame.loadWorkJ-frame.detentLossJ)
    close(frame.internalJ-initial.internalJ,frame.heatJ+frame.enthalpyJ-frame.gasWorkJ+frame.resizeGasJ)
  }
  assert.equal(frame.angleDeg,grip.targetDeg)
  assert.ok(frame.tailPa?.every(p=>p.some(value=>value!==0)))
  assert.notEqual(frame.resizeGasJ,0)
  const holding=nextFrame(solver)
  assert.equal(holding.angleDeg,frame.angleDeg)
  assert.equal(holding.rpm,0)
  assert.ok(holding.ms>frame.ms && holding.exhaustKg!==0)
  close(holding.gripNm,-holding.torqueNm)
})

test("a released reverse crank coasts, stops, restores and can be pulled forward again",()=>{
  const grip:{targetDeg:number|null,driveRpm:number}={targetDeg:-TURN,driveRpm:-15}
  const solver=v8Steps(IDLE,0,Infinity,grip)
  nextFrame(solver)
  const pulled=nextFrame(solver)
  assert.ok(pulled.angleDeg<0 && !Number.isInteger(pulled.angleDeg))
  const restored=v8Steps(IDLE,0,Infinity,grip,solver.checkpoint())
  assert.deepEqual(nextFrame(restored),pulled)
  grip.targetDeg=null
  let last=nextFrame(solver)
  assert.ok(!last.grabbed && last.rpm<0 && last.angleDeg<pulled.angleDeg)
  assert.deepEqual(nextFrame(restored),last)
  for (let i=0;i<TURN && last.rpm!==0;i++) last=nextFrame(solver)
  assert.equal(last.rpm,0)
  assert.equal(nextFrame(solver).angleDeg,last.angleDeg)
  grip.targetDeg=last.angleDeg+DRAG
  grip.driveRpm=IDLE.initialRpm
  assert.ok(nextFrame(solver).rpm>0)
  grip.targetDeg=null
  for (let i=0;i<CYCLE_DEG;i++) last=nextFrame(solver)
  assert.ok(last.rpm>0 && last.heatJ>0)
})

test("releasing a very slow grip near a torque reversal stops without terminating Live",()=>{
  const grip:{targetDeg:number|null,driveRpm:number}={targetDeg:QUARTER,driveRpm:0.1}
  const solver=v8Steps(IDLE,1,Infinity,grip)
  let frame=nextFrame(solver)
  for (let i=0;i<5;i++) frame=nextFrame(solver)
  assert.ok(frame.rpm>0 && frame.torqueNm<0)
  grip.targetDeg=null
  const stopped=nextFrame(solver)
  assert.equal(stopped.rpm,0)
  assert.equal(stopped.angleDeg,frame.angleDeg)
  close(stopped.detentLossJ-frame.detentLossJ,frame.kineticJ)
  assert.ok(nextFrame(solver).ms>stopped.ms)
})

test("rocking a hand drive around the same ignition cannot burn a trapped charge twice",()=>{
  const start=FIRING_ANGLE-2, grip={targetDeg:FIRING_ANGLE+5,driveRpm:100}
  const solver=v8Steps(IDLE,start,Infinity,grip)
  function turn() {
    let frame=nextFrame(solver)
    for (let i=0;i<DRAG && frame.angleDeg!==grip.targetDeg;i++) frame=nextFrame(solver)
    assert.equal(frame.angleDeg,grip.targetDeg)
    return frame
  }
  const first=turn()
  assert.ok(first.heatJ>0)
  grip.targetDeg=start
  grip.driveRpm=-100
  close(turn().heatJ,first.heatJ)
  grip.targetDeg=first.angleDeg
  grip.driveRpm=100
  close(turn().heatJ,first.heatJ)
})

function render(m:V8Audio,frames:V8Frame[],start:number,end:number) {
  const block=m.begin(start,end-start,FULL)
  for (const f of frames) {
    if (f.ms<=start) continue
    if (f.ms>end) {block.cover!(f);break}
    block.push(f)
  }
  return block.finish()
}

test("the same exhaust propagates through split blocks, a checkpoint and a bake",()=>{
  const frames=v8Cycle(IDLE,START)
  const monitor=v8Stream(), once=render(monitor,frames,0,CLIP_MS)
  const baked=Buffer.from(v8Sound(frames),"base64")
  const fresh=v8Stream(), prefix=render(fresh,frames,0,SPLIT_MS)
  const clone=fresh.fork()
  const suffix=render(fresh,frames,SPLIT_MS,CLIP_MS)
  assert.deepEqual(suffix,render(clone,frames,SPLIT_MS,CLIP_MS))
  assert.equal(once.length,prefix.length+suffix.length)
  for (let i=0;i<once.length;i++) {
    close(once[i],i<prefix.length ? prefix[i] : suffix[i-prefix.length],LEVEL_EPS)
    close(once[i],baked.readInt16LE(HEADER+i*Int16Array.BYTES_PER_ELEMENT)/PCM_MAX,1/PCM_MAX)
  }
  const silent=frames.map(s=>({...s,cylinders:s.cylinders.map(c=>({...c,exhaustKg:0}))}))
  monitor.reset()
  assert.ok(render(monitor,silent,0,CLIP_MS).every(x=>x===0))
  // A pressure pulse travels down the primary, through the collector and
  // tailpipe, then from the outlet to the virtual listening position.
  const source=silent.find(s=>s.ms>=EARLIEST_MS)!
  source.cylinders[0].exhaustKg=PULSE_KG
  const pulse=render(v8Stream(),silent,0,CLIP_MS)
  assert.ok(pulse.findIndex(x=>Math.abs(x)>LEVEL_EPS)*SECOND_MS/monitor.hz>source.ms+MIN_DELAY_MS)
})

// Fraction of signal energy in a sinusoid at a prescribed shaft order.
function orderPower(pcm:Float32Array,hz:number,freq:number) {
  let sum=0,re=0,im=0
  const step=2*Math.PI*freq/hz
  for (let i=0;i<pcm.length;i++) {
    const x=pcm[i]
    assert.ok(Number.isFinite(x) && Math.abs(x)<MAX_OUTPUT)
    sum+=x*x
    re+=x*Math.cos(i*step)
    im+=x*Math.sin(i*step)
  }
  return 2*(re**2+im**2)/(pcm.length*sum)
}

test("idle and open-throttle exhaust spectra follow the measured shaft speed and bank spacing",()=>{
  for (const [spec,cycles] of [[IDLE,AUDIO_CYCLES],[{...IDLE,initialRpm:HIGH_RPM,throttle:FULL},FULL_CYCLES]] as const) {
    const frames=v8Cycle(spec,START,cycles)
    const m=v8Stream()
    const end=WARMUP_MS+BLOCK_MS
    render(m,frames,0,WARMUP_MS)
    const pcm=render(m,frames,WARMUP_MS,end)
    const a=frames.find(f=>f.ms>=WARMUP_MS)!,b=frames.find(f=>f.ms>=end)!
    const avgRpm=RPM_PER_HZ*SECOND_MS*(b.angleDeg-a.angleDeg)/(TURN*(b.ms-a.ms))
    // A cross-plane bank alternates intervals, producing half-orders.
    // Which one dominates depends on the speed and pipe resonances.
    const power=(order:number)=>orderPower(pcm,m.hz,order*avgRpm/RPM_PER_HZ)
    assert.ok(power(FIRING_ORDER)>MIN_ORDER_FRACTION)
    assert.ok(Math.max(...BANK_ORDERS.map(power))>MIN_ORDER_FRACTION)
  }
})
