import assert from "node:assert/strict"
import { test } from "node:test"
import { airPressure, cantileverSystem, composeStudy, samplePressure, u,
  type PressureField, type StudySystem, type SystemState } from "../../sdk/index.ts"
import createArm from "../../examples/01-loaded-arm.ts"
import createQev from "../../examples/07-qev.ts"

const clock={intervals:4,intervalMs:2}, stateBytes=Float64Array.BYTES_PER_ELEMENT
const centre=[0.5,0.5,0.5] as const
const advance=(dt:number)=>dt/clock.intervalMs
function driver(velocity=0):SystemState {
  return {
    advance(dt){velocity+=advance(dt)},
    sample:()=>({velocity}),
    checkpoint() {
      const saved=velocity
      return {bytes:stateBytes,restore:()=>driver(saved)}
    },
  }
}
function follower(mm=0):SystemState {
  return {
    advance(dt,{velocity}){mm+=dt*velocity!},
    sample:()=>({mm}),
    checkpoint() {
      const saved=mm
      return {bytes:stateBytes,restore:()=>follower(saved)}
    },
  }
}
const source:StudySystem={name:"Drive",start:()=>driver()}
const downstream:StudySystem={name:"Carriage",start:()=>follower()}

test("ordered components advance once on the same clock and fork all state together",()=>{
  const study=composeStudy(clock,source,downstream)
  const {samples}=study.bake()
  assert.deepEqual(samples.map(s=>[s.ms,s.velocity,s.mm]),[[0,0,0],[2,1,2],[4,2,6],[6,3,12],[8,4,20]])
  const run=study.live()
  run.frames.next()
  assert.deepEqual(run.frames.next().value,samples[1])
  const checkpoint=run.checkpoint()
  assert.equal(checkpoint.bytes,2*stateBytes)
  assert.deepEqual([...run.frames],samples.slice(2))
  for (const fork of [checkpoint.restore(),checkpoint.restore()]) {
    for (const expected of samples.slice(1)) assert.deepEqual(fork.frames.next().value,expected)
    assert.ok(fork.frames.next().done)
  }
  assert.deepEqual(study.bake({displayStride:3}).samples,[samples[0],samples[3],samples[4]])
})

test("systems reject conflicting outputs, missing snapshots and invalid clocks",()=>{
  assert.throws(()=>composeStudy(clock,source,source),RangeError)
  assert.throws(()=>composeStudy(clock,source,{...source,name:"Other"}).bake(),/cannot overwrite velocity/)
  assert.throws(()=>composeStudy(clock,{...source,start:()=>({sample:()=>({ms:1,mm:2})})}).bake(),/cannot overwrite ms/)
  assert.throws(()=>composeStudy({...clock,intervalMs:0},source),RangeError)
  assert.throws(()=>composeStudy(clock,source).bake({displayStride:0}),RangeError)
  // @ts-expect-error A JavaScript provider can omit the checkpoint by mistake.
  assert.throws(()=>composeStudy(clock,{...source,start:()=>({sample:()=>({mm:1}),advance(){}})}).live(),TypeError)
})

test("bakes thin the largest grid during integration and preserve dense agent metrics",()=>{
  const shape=[320,80,80] as const, channels=2
  const volumeData=new Float32Array(channels*shape[0]*shape[1]*shape[2])
  const large:StudySystem={name:"Volume",volume:{shape,lowerMM:[0,0,0],upperMM:[4,1,1],pressureMax:3},
    start:()=>({sample:({ms})=>({volumeData,peakPressure:ms})})}
  const intervals=100, run=composeStudy({intervals,intervalMs:1},large)
  const {samples}=run.bake()
  assert.equal(samples[0].ms,0)
  assert.equal(samples.at(-1)!.ms,intervals)
  assert.match(samples[0].resolution!,/Display stride/)
  assert.ok(samples.length>2 && samples.length*4*Math.ceil(volumeData.byteLength/3)<256*1024*1024)
  const trace=run.bake({metricsOnly:true,displayStride:10})
  assert.equal(trace.samples.length,intervals+1)
  assert.ok(trace.samples.every((s,i)=>s.peakPressure===i && !("volumeData" in s)))
})

test("a cell-centred pressure probe interpolates all axes and ignores zero-weight solid neighbours",()=>{
  const field:PressureField={shape:[2,2,2],units:"Pa",pressure:(i,j,k)=>i+2*j+4*k}
  assert.equal(samplePressure(field,centre),3.5)
  assert.equal(samplePressure(field,[1,0,1]),5)
  const solid:PressureField={...field,pressure:i=>i ? NaN : 1}
  assert.equal(samplePressure(solid,[0.25,0.25,0.25]),1)
  assert.throws(()=>samplePressure(solid,centre),RangeError)
  assert.throws(()=>samplePressure(field,[0,-1,0]),RangeError)
})

test("the same static beam uses a real QEV outlet field and a load mapping in pascals",async()=>{
  const arm=createArm(), part=arm.mesh().find(p=>p.path[0]==="arm")!
  const result=await arm.stress.tip.solve()
  const display={part,yieldStress:arm.resolve().parts.arm.mat!.yieldStrength}
  const mechanism=createQev().mechanism!
  const fill=mechanism.step(u.ms(24)).air!
  mechanism.setSupply(false)
  const vent=mechanism.step(u.ms(1)).air!
  const areaM2=1e-4, position=[0.5,0.5,0.5/fill.grid.depth] as const
  const outlet:StudySystem={name:"QEV outlet",start:()=>({
    sample:({ms})=>({pressureField:airPressure(ms ? vent : fill)}),
  })}
  const beam=cantileverSystem(result,display,{
    position,
    load(pa,units) {
      assert.equal(units,"Pa")
      return u.N((pa-fill.ambient)*areaM2)
    },
  })
  assert.throws(()=>composeStudy(clock,beam,outlet).bake(),/pressure field/)
  const [before,after]=composeStudy({intervals:1,intervalMs:1},outlet,beam).bake().samples
  assert.ok(!("pressureField" in after))
  assert.ok(after.loadN!>before.loadN!)
  assert.ok(after.peakStress!>before.peakStress!)
  assert.ok(after.mm!>before.mm!)
  assert.notDeepEqual(after.replacement?.triangles,before.replacement?.triangles)
})
