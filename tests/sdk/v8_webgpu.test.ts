import assert from "node:assert/strict"
import {test,type TestContext} from "node:test"
import create,{pitchesMM} from "../../examples/09-v8.ts"
import {engineGas} from "../../sdk/EngineCycle.ts"
import {outletStream} from "../../sdk/ExhaustSound.ts"
import {manifoldBackends} from "../../sdk/Manifold.ts"
import {v8Steps,type V8Frame} from "../../sdk/V8Cycle.ts"
import {dawnBackend,hardwareAdapter} from "../../sdk/WebGPUAdapter.ts"

const hardware={skip:process.env.FORGE_TEST_WEBGPU!=="1" && "Set FORGE_TEST_WEBGPU=1 on a hardware WebGPU adapter"}
const start=405,markMs=3.211,endMs=8.733

const split=process.env.FORGE_V8_SPLIT
test.before(()=>{delete process.env.FORGE_V8_SPLIT})
test.after(()=>{if (split!==undefined) process.env.FORGE_V8_SPLIT=split})

function specification(backend:"cpu"|"webgpu") {
  const model=create()
  model.set({initialRpm:4403,throttlePct:97,loadNm:15,
    manifoldBackend:manifoldBackends.indexOf(backend),airPitch:pitchesMM.indexOf(9.83)})
  return model.specification()
}

test("WebGPU rejects adaptive V8 meshes before requesting a GPU",()=>{
  const spec=specification("webgpu")
  assert.throws(()=>v8Steps({...spec,manifold:{...spec.manifold!,mesh:"adaptive"}}),/uniform/i)
})

test("V8 accepts hardware and rejects software devices even if reported as non-fallback",()=>{
  const info={vendor:"nvidia",architecture:"ampere",device:"0x1234",description:"driver",isFallbackAdapter:false}
  assert.deepEqual(hardwareAdapter(info),{...info,backend:dawnBackend})
  assert.equal(hardwareAdapter({...info,vendor:"amd",description:"AMD Software: Adrenalin Edition"}).vendor,"amd")
  for (const override of [{isFallbackAdapter:true},{architecture:"swiftshader"},{device:"llvmpipe"},
      {description:"Mesa lavapipe"},{description:"Microsoft Basic Render Driver"},{device:"WARP"},
      {vendor:"microsoft",device:"0x008c"},{description:"CPU renderer"},
      {vendor:"",device:"",architecture:"",description:""}])
    assert.throws(()=>hardwareAdapter({...info,...override}),/fallback or software adapter/)
})

function advance(solver:ReturnType<typeof v8Steps>,target:number) {
  assert.equal(solver.cells,5218)
  solver.setTargetMs(target)
  const frames:V8Frame[]=[]
  for (;;) {
    const next=solver.next()
    assert.ok(!next.done)
    assert.equal(solver.batched(),solver.backend==="webgpu")
    frames.push(next.value)
    if (next.value.ms>=target) {
      assert.ok(next.value.ms-next.value.intervalMs<target)
      return frames
    }
  }
}

function compare(t:TestContext,name:string,actual:ArrayLike<number>,reference:ArrayLike<number>) {
  assert.equal(actual.length,reference.length)
  let error=0,energy=0
  for (let i=0;i<reference.length;i++) {
    error+=(actual[i]-reference[i])**2
    energy+=reference[i]**2
  }
  assert.ok(energy>0,`${name} is silent`)
  const rms=Math.sqrt(error/energy)
  t.diagnostic(`${name} relative RMS error ${rms.toExponential(3)}`)
  assert.ok(rms<0.005,`${name} relative RMS error ${rms}`)
}

test("WebGPU matches full-grid CPU back pressure, shaft and both microphones through rewind",hardware,t=>{
  function run(backend:"cpu"|"webgpu") {
    const spec=specification(backend)
    const solver=v8Steps(spec,start)
    assert.equal(solver.backend,backend)
    assert.equal(solver.profile!().adapter,undefined)
    solver.next()
    const first=advance(solver,markMs)
    const saved=solver.checkpoint()
    const second=advance(solver,endMs)
    const frames=first.concat(second)
    if (backend==="webgpu") {
      const stats=solver.profile!()
      assert.equal(stats.adapter?.backend,dawnBackend)
      assert.equal(stats.adapter?.isFallbackAdapter,false)
      t.diagnostic(JSON.stringify(stats.adapter))
      assert.ok("v8Dispatches" in stats && stats.submissions>0 && stats.substeps>frames.length)
      assert.ok(stats.v8Dispatches>=2*stats.substeps)
    }
    // Compare PCM on a common 48 kHz clock, independent of CFL subdivisions.
    const block=outletStream(2).begin(0,endMs,1)
    for (const frame of frames) block.push(frame)
    const direct=block.finish()
    const gauge=frames.flatMap(f=>f.cylinders.map(c=>c.outletPa-engineGas.AMBIENT))
    return {frames,gauge,direct,sources:block.sources!(),spec,saved,second}
  }
  const reference=run("cpu"),actual=run("webgpu")
  assert.equal(actual.frames.length,reference.frames.length)
  for (const [i,a] of actual.frames.entries()) {
    const b=reference.frames[i]
    assert.equal(a.angleDeg,b.angleDeg)
    assert.equal(a.firingCylinder,b.firingCylinder)
    assert.ok(Math.abs(a.rpm-b.rpm)<1,`${a.angleDeg}° shaft ${a.rpm} vs ${b.rpm} rpm`)
    for (const [j,c] of a.cylinders.entries())
      assert.ok(Math.abs(c.pressureBar/b.cylinders[j].pressureBar-1)<0.002,`${a.angleDeg}° C${j+1}`)
  }
  compare(t,"Valve gauge pressure",actual.gauge,reference.gauge)
  compare(t,"Tailpipe PCM",actual.direct,reference.direct)
  for (const bank of [0,1]) compare(t,`Bank ${bank+1} PCM`,actual.sources[bank],reference.sources[bank])

  const replay=v8Steps(actual.spec,start,Infinity,undefined,actual.saved)
  assert.deepEqual(replay.next().value,actual.saved.frame)
  const resumed=advance(replay,endMs)
  assert.equal(resumed.length,actual.second.length)
  for (const [i,frame] of resumed.entries()) assert.deepEqual(frame,actual.second[i])
})

test("WebGPU drives the V8 backwards through zero and coasts on release",hardware,()=>{
  const grip:{targetDeg:number|null;driveRpm:number}={targetDeg:-90,driveRpm:-1200}
  const solver=v8Steps(specification("webgpu"),3,Infinity,grip)
  assert.equal(solver.backend,"webgpu")
  solver.next()
  const driven=advance(solver,1.234).at(-1)!
  assert.ok(driven.grabbed && driven.angleDeg<0 && Math.abs(driven.rpm+1200)<1e-8)
  grip.targetDeg=null
  const coast=advance(solver,2.456).at(-1)!
  assert.ok(!coast.grabbed && coast.rpm<0 && coast.angleDeg<driven.angleDeg)
})
