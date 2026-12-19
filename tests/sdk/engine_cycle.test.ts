import assert from "node:assert/strict"
import { test } from "node:test"
import createEngineStudy, { bakePlan, type EngineBake } from "../../examples/08-engine.ts"
import { CYCLE_DEG, engineCycle, linkage, valveAt, standardValve, exhaustStartDeg } from "../../sdk/EngineCycle.ts"
import { direction } from "../../sdk/CoilMesh.ts"
import { runModes, definePlugin, probeSound, type MeshPart, type Vec3 } from "../../sdk/index.ts"
import { session } from "../../sdk/viewer.ts"

const ROUND_OFF=1e-10, CAD_TOLERANCE=3e-8, GAMMA=1.4
const HALF_TURN=180, FULL_TURN=360, XYZ=3, MS=1e-3
const OFF=0, ON=1, VECTOR_STRIDE=2*XYZ, ENGINE_VECTORS=6, SPEED_TOLERANCE=0.002
const angularSpeed=Math.PI/30
const RESTRICTED_PCT=20, FULL_PCT=100, LATE_CLOSE=240, LIFT_MM=2, METRES_PER_MM=1e-3
const ESTIMATED=1, HEAT_PER_KG=1.2e6, STALL_ERROR="Unexpected stall"
const INTAKE_LOBE="intakeCam", EXHAUST_LOBE="exhaustCam", LOBE="lobe", ROLLER="roller"
const INTAKE_ROLLER="intakeFollower", EXHAUST_ROLLER="exhaustFollower"
const LOW_HEAT=8, LATE_SPARK=0, PRIMARY_ADVANCE=16, MID_BURN=FULL_TURN-PRIMARY_ADVANCE/2
const REAL_TIME=1, HALF_SPEED=0.5, STRIDE=8, TWO_CYCLES=2, RPM=3000
const BAKE_CYCLES="cycles", SAMPLE_PART="piston"
const BORE_KEY="bore", CROWN="crown", GAS_RADIUS=2
const COMPRESSION_ANGLE=270, GRIP_LIMIT_NM=10, DRAG_DEG=15
const BLOWDOWN_ANGLE=exhaustStartDeg+DRAG_DEG
const PULSE=0, AIR_3D=2, PROBE_X_MM=13, PROBE_ABOVE_HEAD_MM=6.25, SHORT_STROKE=24
const BAD_PROBES=[null, [], [0,0], [0,0,0,0], [0,NaN,0], [0,0,Infinity], [0,0,"0"], new Array(XYZ)]
const PROBE_FIELD="audioProbeM"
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

test("bore drives the CAD piston, displaced volume and solved power stroke",()=>{
  const study=createEngineStudy()
  const {min,max}=study.controls.bore
  function measure(bore:number) {
    study.set({bore,crankAngleDeg:0})
    const crown=study.mesh().find(p=>p.path[0]===SAMPLE_PART && p.path[1]===CROWN)!
    const x=crown.triangles.filter((_,i)=>i%XYZ===0)
    const samples=study.cycle()
    return {
      diameter:Math.max(...x)-Math.min(...x), mass:study.specification().pistonKg,
      displacement:samples[HALF_TURN].volumeM3-samples[0].volumeM3,
      peakPressure:Math.max(...samples.map(s=>s.pressureBar)),
      peakTorque:Math.max(...samples.map(s=>s.torqueNm)),
    }
  }
  const small=measure(min),large=measure(max)
  close(large.diameter-small.diameter,(max-min)*METRES_PER_MM,CAD_TOLERANCE)
  close(large.displacement/small.displacement,(max/min)**2)
  assert.ok(large.mass>small.mass)
  // Fixed heat per firing, larger cylinder and a larger piston area.
  assert.ok(large.peakPressure<small.peakPressure && large.peakTorque>small.peakTorque)
})

test("a live bore resize retains charge and crank speed and accounts for the imposed work",()=>{
  const study=createEngineStudy()
  assert.ok(study.liveGeometryControls.includes(BORE_KEY))
  study.set({crankAngleDeg:COMPRESSION_ANGLE})
  const {frames}=study.live()!
  const before=frames.next()
  if (before.done) assert.fail(STALL_ERROR)
  const first=before.value
  study.set({bore:study.controls.bore.max})
  const after=frames.next()
  if (after.done) assert.fail(STALL_ERROR)
  const second=after.value
  const spec=study.specification()
  assert.equal(second.angleDeg,first.angleDeg+1)
  assert.ok(second.ms>first.ms)
  close(second.gas[GAS_RADIUS],spec.boreM/2)
  close(second.volumeM3,linkage(spec,second.angleDeg).volume)
  assert.equal(second.massKg,first.massKg)
  close(second.pressureBar,first.pressureBar*(first.volumeM3/second.volumeM3)**GAMMA)
  close(second.internalJ-first.internalJ,second.resizeGasJ-second.gasWorkJ)
  close(second.kineticJ-second.shaftWorkJ+second.loadWorkJ,linkage(spec,first.angleDeg).inertia*(first.rpm*angularSpeed)**2/2)
  close(second.kineticJ-first.kineticJ,second.resizeKineticJ+second.shaftWorkJ-second.loadWorkJ)
})

test("only resolved air advertises the world position of the pressure probe in Live and Baked",async()=>{
  for (const exhaust of [AIR_3D,ESTIMATED,PULSE]) {
    const engine=createEngineStudy()
    engine.set({cycles:1,exhaust,stroke:SHORT_STROKE})
    const {head}=engine.resolve().parts.frame.parts
    const expected=[PROBE_X_MM*METRES_PER_MM,0,(head.top+PROBE_ABOVE_HEAD_MM)*METRES_PER_MM]
    const update=session(engine)
    for (const runMode of [runModes.live,runModes.baked]) {
      const scene=await update({solved:true,values:{runMode}})
      assert.ok("motion" in scene && scene.motion)
      if (exhaust===AIR_3D) {
        assert.ok(PROBE_FIELD in scene.motion)
        assert.deepEqual(scene.motion.audioProbeM,expected)
      } else assert.ok(!(PROBE_FIELD in scene.motion))
    }
  }
})

test("the worker rejects malformed pressure probe positions",async()=>{
  const engine=createEngineStudy()
  const live=engine.live
  for (const malformed of BAD_PROBES) {
    engine.live=()=>({...live()!,audioProbeM:malformed as unknown as Vec3})
    await assert.rejects(session(engine)({autoStudy:true}),RangeError)
  }
})

test("the exhaust pressure trace continues across a mid-blowdown bore resize",()=>{
  const study=createEngineStudy()
  study.set({crankAngleDeg:BLOWDOWN_ANGLE})
  const {frames}=study.live()!
  frames.next()
  const before=frames.next()
  if (before.done) assert.fail(STALL_ERROR)
  const previous=before.value.probePa?.at(-1)
  assert.ok(previous && previous>0)
  study.set({bore:study.controls.bore.min})
  const after=frames.next()
  if (after.done) assert.fail(STALL_ERROR)
  assert.equal(after.value.probePa?.[0],previous)
  assert.ok(after.value.resizeGasJ>0)
})

test("a bounded crank grip brakes, holds while gas evolves and restarts on a forward drag",()=>{
  const study=createEngineStudy()
  const {frames}=study.live()!
  function step() {
    const next=frames.next()
    if (next.done) assert.fail(STALL_ERROR)
    assert.ok(Math.abs(next.value.gripNm)<=GRIP_LIMIT_NM && Number.isFinite(next.value.ms))
    return next.value
  }
  assert.throws(()=>study.grabCrank(NaN),RangeError)
  const start=step()
  study.grabCrank(start.angleDeg)
  let stopped=step()
  assert.ok(stopped.gripNm<0 && stopped.rpm>0)
  for (let i=0;i<CYCLE_DEG && stopped.rpm>0;i++) stopped=step()
  assert.equal(stopped.rpm,0)
  close(stopped.kineticJ-start.kineticJ,stopped.shaftWorkJ+stopped.gripWorkJ-stopped.loadWorkJ)
  const held=step()
  assert.equal(held.angleDeg,stopped.angleDeg)
  assert.ok(held.ms>stopped.ms && held.exhaustKg>0 && held.pressureBar<stopped.pressureBar)
  study.grabCrank(start.angleDeg+DRAG_DEG)
  const pulled=step()
  assert.ok(pulled.gripNm>0 && pulled.rpm>0)
  assert.equal(pulled.angleDeg,held.angleDeg+1)
  study.grabCrank(null)
  const released=step()
  assert.equal(released.gripNm,0)
  assert.equal(released.gripWorkJ,pulled.gripWorkJ)
  close(released.kineticJ-start.kineticJ,released.shaftWorkJ+released.gripWorkJ-released.loadWorkJ)
  let resting=released
  for (let i=0;i<CYCLE_DEG && resting.rpm>0;i++) resting=step()
  assert.equal(resting.rpm,0)
  close(resting.kineticJ-start.kineticJ,resting.shaftWorkJ+resting.gripWorkJ-resting.loadWorkJ-resting.detentLossJ)
  study.grabCrank(resting.angleDeg+DRAG_DEG)
  assert.ok(step().rpm>0)
})

test("hand speed constrains the crank through zero with signed RPM, forward time and live 3D exhaust",()=>{
  const study=createEngineStudy()
  study.set({crankAngleDeg:0,exhaust:AIR_3D})
  const live=study.live()!
  function step(stream=live.frames) {
    const next=stream.next()
    if (next.done) assert.fail(STALL_ERROR)
    return next.value
  }
  const start=step()
  study.grabCrank(0,0)
  const held=step()
  assert.equal(held.rpm,0)
  assert.equal(held.angleDeg,0)
  close(held.detentLossJ,start.kineticJ)
  const target=-1.25, speed=-30
  study.grabCrank(target,speed)
  let last=held
  for (let i=0;i<10 && last.angleDeg>target;i++) {
    const next=step()
    assert.ok(next.ms>last.ms && next.angleDeg<last.angleDeg && next.angleDeg>=target)
    close(next.rpm,speed)
    close(next.angleDeg-last.angleDeg,(next.ms-last.ms)*MS*speed*FULL_TURN/60)
    assert.equal(next.stroke,"Exhaust")
    assert.ok(next.probePa?.length && next.pressureBar>0)
    close(next.internalJ-start.internalJ,next.enthalpyJ-next.gasWorkJ)
    close(next.kineticJ-start.kineticJ,next.shaftWorkJ+next.gripWorkJ-next.loadWorkJ-next.detentLossJ)
    last=next
  }
  assert.equal(last.angleDeg,target)
  const stopped=step()
  assert.equal(stopped.rpm,0)
  assert.equal(stopped.angleDeg,target)
  const branch=live.checkpoint().restore()
  assert.deepEqual(branch.frames.next().value,stopped)
  study.grabCrank(0,-speed)
  const forward=step()
  assert.ok(forward.angleDeg>target && forward.ms>stopped.ms)
  close(forward.rpm,-speed)
  assert.deepEqual(branch.frames.next().value,forward)
})

test("rocking a trapped charge across ignition cannot replay the spark or the heat release",()=>{
  const study=createEngineStudy()
  const ignition=FULL_TURN-PRIMARY_ADVANCE, start=ignition-1
  study.set({crankAngleDeg:start,advanceDeg:PRIMARY_ADVANCE,exhaust:ESTIMATED})
  const live=study.live()!
  let sparks=0
  function step() {
    const next=live.frames.next()
    if (next.done) assert.fail(STALL_ERROR)
    sparks+=next.value.spark
    return next.value
  }
  const first=step(), speed=120
  study.grabCrank(MID_BURN,speed)
  let hot=first
  for (let i=start;i<MID_BURN;++i) hot=step()
  assert.ok(hot.heatJ>0 && sparks===1)
  study.grabCrank(start,-speed)
  let back=hot
  for (let i=MID_BURN;i>start;--i) back=step()
  assert.equal(back.angleDeg,start)
  assert.ok(back.ms>hot.ms)
  close(back.heatJ,hot.heatJ)
  study.grabCrank(MID_BURN+1,speed)
  let again=back
  for (let i=start;i<MID_BURN;++i) again=step()
  assert.equal(sparks,1)
  close(again.heatJ,hot.heatJ)
  close(again.pressureBar,hot.pressureBar)
  assert.ok(step().heatJ>hot.heatJ)
})

test("releasing a reverse drag retains signed momentum without running the gas clock backwards",()=>{
  const study=createEngineStudy()
  study.set({crankAngleDeg:0,exhaust:ESTIMATED})
  const {frames}=study.live()!
  frames.next()
  study.grabCrank(-DRAG_DEG,-120)
  const hand=frames.next()
  assert.ok(!hand.done && hand.value.rpm<0)
  study.grabCrank(null)
  const free=frames.next()
  assert.ok(!free.done && !free.value.grabbed && free.value.rpm<0)
  assert.ok(free.value.angleDeg<hand.value.angleDeg && free.value.ms>hand.value.ms)
  close(free.value.gripWorkJ,hand.value.gripWorkJ)
  close(free.value.kineticJ-hand.value.kineticJ,
    free.value.shaftWorkJ-hand.value.shaftWorkJ-(free.value.loadWorkJ-hand.value.loadWorkJ))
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
  study.set({exhaust:ESTIMATED})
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
  const fired=study.cycle()
  // At no load the second charge can fall short of the requested heat.
  // Track fresh gas separately as residual gas can leave on intake.
  let fresh=0
  for (const s of fired) {
    fresh=s.intakeKg>=0 ? fresh+s.intakeKg : fresh*s.massKg/(s.massKg-s.intakeKg)
  }
  assert.ok(fresh>0)
  close(fired.at(-1)!.heatJ, Math.min(heatJ,fresh*HEAT_PER_KG))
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

test("throttle limits inducted air, available heat and shaft work without prescribing RPM",()=>{
  const study=createEngineStudy()
  study.set({crankAngleDeg:0,exhaust:ESTIMATED})
  const spec=study.specification(), full=engineCycle(spec)
  study.set({throttlePct:RESTRICTED_PCT})
  const low=study.cycle()
  study.set({throttlePct:0})
  const closed=study.cycle()
  for (const cycle of [closed,low,full]) close(cycle[0].rpm,spec.initialRpm)
  close(closed.at(-1)!.heatJ,0)
  assert.ok(closed.every(sample=>sample.intakeKg===0))
  assert.ok(full[HALF_TURN].massKg>low[HALF_TURN].massKg && low[HALF_TURN].massKg>closed[HALF_TURN].massKg)
  for (const field of ["heatJ","shaftWorkJ","rpm"] as const)
    assert.ok(full.at(-1)![field]>low.at(-1)![field] && low.at(-1)![field]>closed.at(-1)![field])
  assert.equal(spec.throttle,1)
  assert.throws(()=>engineCycle({...spec,throttle:-1}),RangeError)
})

test("live throttle and load take effect without losing the running crank or regenerating the study",()=>{
  const study=createEngineStudy()
  study.set({runMode:runModes.live,crankAngleDeg:0,exhaust:ESTIMATED})
  const {frames}=study.live()!
  function advance(count:number) {
    let result=frames.next()
    for (let i=1;i<count;++i) result=frames.next()
    if (result.done) assert.fail(STALL_ERROR)
    return result.value
  }
  const first=advance(CYCLE_DEG+1)
  assert.ok(first.loadTorqueNm>0 && first.heatJ>0)
  study.set({throttlePct:0,loadMilliNm:0})
  const next=advance(1)
  assert.equal(next.angleDeg,first.angleDeg+1)
  assert.ok(next.ms>first.ms)
  assert.equal(next.loadTorqueNm,0)
  const second=advance(CYCLE_DEG-1)
  close(second.heatJ,first.heatJ)
  close(second.loadWorkJ,first.loadWorkJ)
  study.set({throttlePct:FULL_PCT})
  const third=advance(CYCLE_DEG)
  assert.ok(third.heatJ>second.heatJ)
  assert.ok(third.rpm>second.rpm)
})

test("live ignition edits apply on the next trapped charge, even midway through a burn",()=>{
  const study=createEngineStudy()
  study.set({runMode:runModes.live,crankAngleDeg:0,exhaust:ESTIMATED,advanceDeg:PRIMARY_ADVANCE,loadMilliNm:0})
  const initialHeat=study.settings.heatJ
  const {frames}=study.live()!
  const sparks:number[]=[]
  for (const state of frames) {
    if (state.spark) sparks.push(state.angleDeg)
    if (state.angleDeg===MID_BURN) {
      assert.ok(state.heatJ>0 && state.heatJ<initialHeat)
      study.set({heatJ:LOW_HEAT,advanceDeg:LATE_SPARK,spark:OFF})
    }
    if (state.angleDeg===CYCLE_DEG) close(state.heatJ,initialHeat)
    if (state.angleDeg===CYCLE_DEG+FULL_TURN) study.set({spark:ON})
    if (state.angleDeg===TWO_CYCLES*CYCLE_DEG) close(state.heatJ,initialHeat)
    if (state.angleDeg===(TWO_CYCLES+1)*CYCLE_DEG) {
      close(state.heatJ,initialHeat+LOW_HEAT)
      break
    }
  }
  assert.deepEqual(sparks,[FULL_TURN-PRIMARY_ADVANCE,TWO_CYCLES*CYCLE_DEG+FULL_TURN-LATE_SPARK])
})

test("the engine bake script drives motion and the full-rate 3D pressure recording without editing the design",()=>{
  const study=createEngineStudy(), original=study.settings
  assert.equal(original.cycles,bakePlan.cycles)
  assert.equal(bakePlan.playbackScale,REAL_TIME)
  const options={cycles:TWO_CYCLES,crankAngleDeg:0,initialRpm:RPM}
  const steady=study.recording(options)
  const change=steady.samples[CYCLE_DEG].ms
  const scripted=study.recording({...options,playbackScale:HALF_SPEED,displayStride:STRIDE,
    keyframes:[{atMs:change,throttlePct:0},{atMs:change+1,loadMilliNm:0}]})
  const {samples,audioWav}=scripted
  assert.equal(scripted.playbackScale,HALF_SPEED)
  assert.equal(scripted.displayStride,STRIDE)
  assert.equal(samples.length,TWO_CYCLES*CYCLE_DEG+1)
  close(samples[0].rpm,RPM)
  assert.equal(samples[CYCLE_DEG].ms,change)
  assert.equal(samples[CYCLE_DEG-1].inputs?.throttlePct,original.throttlePct)
  assert.equal(samples[CYCLE_DEG].inputs?.throttlePct,0)
  assert.equal(samples.at(-1)?.inputs?.loadMilliNm,0)
  assert.ok(samples[CYCLE_DEG].loadTorqueNm>0)
  assert.ok(steady.samples.slice(CYCLE_DEG+1).some(s=>s.intakeKg>0))
  assert.ok(samples.slice(CYCLE_DEG+1).every(s=>s.intakeKg===0))
  assert.equal(samples.at(-1)!.loadTorqueNm,0)
  assert.notEqual(samples.at(-1)!.ms,steady.samples.at(-1)!.ms)
  assert.notEqual(audioWav,steady.audioWav)
  assert.equal(audioWav,probeSound(samples))
  assert.equal(study.settings,original)
})

test("invalid headless settings and ambiguous bake events are rejected before running",()=>{
  const study=createEngineStudy()
  const event={atMs:0,loadMilliNm:0}
  const invalid:Partial<EngineBake>[]=[
    {cycles:0},{cycles:study.controls.cycles.max+1},{initialRpm:0},{playbackScale:0},{displayStride:HALF_SPEED},
    {keyframes:[{atMs:0}]},{keyframes:[{atMs:-1,throttlePct:FULL_PCT}]},
    {keyframes:[event,event]},{keyframes:[{...event,throttlePct:FULL_PCT+1}]},
  ]
  for (const config of invalid) assert.throws(()=>study.recording(config),RangeError)
})

test("changing cam duration moves both port events and brings each lobe nose to its roller at peak lift",()=>{
  const study=createEngineStudy()
  study.set({crankAngleDeg:0,camDurationDeg:LATE_CLOSE,camLift:LIFT_MM})
  const spec=study.specification(), cycle=engineCycle(spec)
  const peak=LATE_CLOSE/2, exhaustOpen=CYCLE_DEG-LATE_CLOSE
  close(valveAt(spec,peak).lift,LIFT_MM*METRES_PER_MM)
  assert.ok(cycle.slice(HALF_TURN+1,LATE_CLOSE).some(s=>s.intakeKg<0))
  assert.ok(cycle[LATE_CLOSE].intakeKg!==0 && cycle[LATE_CLOSE+1].intakeKg===0)
  assert.ok(cycle[exhaustOpen].exhaustKg===0 && cycle[exhaustOpen+1].exhaustKg>0)
  assert.throws(()=>engineCycle({...spec,camDurationDeg:LATE_CLOSE+1}),RangeError)
  assert.throws(()=>engineCycle({...spec,advanceDeg:HALF_TURN}),RangeError)
  for (const [crankAngleDeg,cam,tappet] of [
    [peak,INTAKE_LOBE,INTAKE_ROLLER], [peak+exhaustOpen,EXHAUST_LOBE,EXHAUST_ROLLER],
  ] as const) {
    study.set({crankAngleDeg})
    const parts=study.mesh()
    const height=(body:string,part:string)=>parts.find(p=>p.path[0]===body && p.path[1]===part)!
      .triangles.filter((_,i)=>i%XYZ===2)
    close(Math.min(...height(cam,LOBE)),Math.max(...height(tappet,ROLLER)),CAD_TOLERANCE)
  }
})

test("world velocities match the moving front faces at the recorded shaft speed",()=>{
  const study=createEngineStudy()
  study.set({crankAngleDeg:0,cycles:1,exhaust:ESTIMATED})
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
  study.set({cycles:1,exhaust:ESTIMATED})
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

test("entering Baked waits for Bake, then motion and exports share a timeline with full-rate audio",async()=>{
  const study=createEngineStudy()
  const settings={runMode:runModes.baked,cycles:TWO_CYCLES,exhaust:ESTIMATED}
  const record=study.recording
  let calls=0
  study.recording=()=>{++calls;return record({displayStride:STRIDE})}
  const snapshot=definePlugin({id:"piston",label:"Piston",scope:"assembly",run:({parts})=>
    Buffer.from(parts.find(part=>part.path[0]===SAMPLE_PART)!.triangles.buffer).toString("base64")})
  const update=session(study,[snapshot])
  const design=await update({values:settings,autoStudy:true})
  assert.ok("motion" in design && !design.motion && design.hasPhysics)
  const cycles=design.controls.find(control=>control.key===BAKE_CYCLES)
  assert.ok(cycles?.bake && cycles.defaultValue===bakePlan.cycles && cycles.value===settings.cycles)
  assert.equal(calls,0)
  const scene=await update({timeline:true,solved:true})
  assert.ok("motion" in scene && scene.motion && "audioWav" in scene.motion)
  const {samples,audioWav}=scene.motion
  assert.equal(calls,1)
  const dense=record()
  assert.equal(audioWav,dense.audioWav)
  assert.ok(samples.length<dense.samples.length)
  assert.equal(samples[0].ms,0)
  assert.equal(samples.at(-1)!.ms,dense.samples.at(-1)!.ms)
  assert.equal(Math.max(...samples.map(s=>s.pressureBar!)),Math.max(...dense.samples.map(s=>s.pressureBar)))
  assert.deepEqual(samples.filter(s=>s.spark).map(s=>s.ms),dense.samples.filter(s=>s.spark).map(s=>s.ms))
  const displayed=samples.findIndex(s=>s.spark)
  const original=dense.samples.findIndex(s=>s.ms===samples[displayed].ms)
  assert.ok(original>displayed)
  const baseline=session(createEngineStudy(),[snapshot])
  await baseline({solved:true,values:settings})
  assert.deepEqual(await update({tool:snapshot.id,sample:displayed}),await baseline({tool:snapshot.id,sample:original}))
  assert.equal(calls,1)
})

test("native bake, scrubbed plugin export, rollback, Design and Motion use the same poses",async()=>{
  const study=createEngineStudy()
  let snapshot:readonly MeshPart[]=[]
  const report=definePlugin({id:"snapshot",label:"Snapshot",scope:"assembly",run:({parts})=>{
    snapshot=parts
    return "done"
  }})
  const update=session(study,[report])
  const scene=await update({solved:true,values:{runMode:runModes.baked,cycles:1,exhaust:ESTIMATED}})
  assert.ok("parts" in scene && scene.hasPhysics && scene.motion && "bodies" in scene.motion)
  assert.equal(scene.motion.playbackScale,REAL_TIME)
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
