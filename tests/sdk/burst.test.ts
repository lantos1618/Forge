import assert from "node:assert/strict"
import { test } from "node:test"
import { burstDepth, burstDuration, burstHeat, burstRadius, runBurst, type BurstFrame } from "../../sdk/BurstStudy.ts"

const MM=1e-3, MS=1e-3, BAR=1e5, AMBIENT_K=293.15
const GAMMA=1.4, GAS_R=287.05
const cover={rings:8,thickness:0.5*MM,heat:burstHeat,duration:burstDuration}
const plasticHeat=100, maxFrames=100
const roundoff=1e-11, settledBar=0.01
const diskArea=Math.PI*burstRadius**2

// Reconstruct both conservation laws independently from frame totals,
// including signed work against ambient pressure and returning air.
function balances(frames:BurstFrame[]) {
  const start=frames[0]
  assert.ok(frames.length>1 && frames.length<=maxFrames)
  let previous=start
  for (const f of frames) {
    const pV=f.pressureBar*BAR*f.chamberVolume
    assert.ok(f.temperatureK>0 && f.pressureBar>0 && f.mass>0)
    assert.ok(Math.abs(pV/(GAMMA-1)-f.internalEnergy)<roundoff*f.internalEnergy)
    assert.ok(Math.abs(pV-f.mass*GAS_R*f.temperatureK)<roundoff*pV)
    assert.ok(Math.abs(f.chamberVolume-diskArea*burstDepth-f.volume)<roundoff*f.chamberVolume)
    assert.ok(Math.abs(f.ms*MS-f.time)<roundoff*MS)
    assert.ok(f.heatAdded>=previous.heatAdded && f.energyOut>=previous.energyOut && f.energyIn>=previous.energyIn)
    assert.ok(f.massOut>=previous.massOut && f.massIn>=previous.massIn)
    if (f!==start) {
      assert.ok(f.ms>previous.ms)
      const discharged=f.flow*(f.ms-previous.ms)*MS
      assert.ok(Math.abs(previous.mass-f.mass-discharged)<roundoff*start.mass)
      assert.ok(Math.abs(f.exhaustKg-discharged)<roundoff*start.mass)
      assert.ok(f.exhaustJetJ>=0 && f.exhaustJetJ<=f.energyOut-previous.energyOut+roundoff)
    }
    const energy=start.internalEnergy+f.heatAdded+f.energyIn-f.energyOut-f.sheetWork-BAR*f.volume
    const mass=start.mass+f.massIn-f.massOut
    assert.ok(Math.abs(f.internalEnergy-energy)<roundoff*start.internalEnergy)
    assert.ok(Math.abs(f.mass-mass)<roundoff*start.mass)
    assert.ok(Math.abs(f.massResidual)<roundoff*start.mass && Math.abs(f.energyResidual)<roundoff*start.internalEnergy)
    previous=f
  }
}

test("zero heat preserves a sealed chamber and a stationary cover",()=>{
  const frames=runBurst({...cover,heat:0})
  balances(frames)
  for (const frame of frames) {
    assert.equal(frame.temperatureK,AMBIENT_K)
    assert.equal(frame.pressureBar,1)
    assert.equal(frame.heatAdded,0)
    assert.equal(frame.flow,0)
    assert.equal(frame.work,0)
    assert.equal(frame.maxZ,0)
    assert.deepEqual(frame.mesh,frames[0].mesh)
  }
})

test("a pulse can leave plastic strain with zero leakage",()=>{
  const frames=runBurst({...cover,heat:plasticHeat})
  balances(frames)
  const end=frames.at(-1)!
  assert.equal(end.heatAdded,plasticHeat)
  assert.ok(end.plasticStrain>0 && end.tearDamage<1 && end.shearDamage<1)
  assert.ok(end.maxZ>0 && end.sheetWork>0 && end.pressureBar>1)
  assert.ok(frames.every(f=>!f.torn && !f.sheared && !f.openingArea && !f.massOut && !f.massIn))
  // Elastic recoil at fixed input must return work to the trapped gas.
  assert.ok(frames.some((f,i)=>i>0 && f.heatAdded===plasticHeat && frames[i-1].work>f.work))
})

test("fracture opens the chamber and bidirectional discharge balances mass and energy",()=>{
  const frames=runBurst(cover)
  balances(frames)
  const torn=frames.findIndex(f=>f.torn>0), sheared=frames.findIndex(f=>f.sheared>0)
  const peak=Math.max(...frames.map(f=>f.pressureBar)), end=frames.at(-1)!
  assert.ok(torn>0 && sheared>torn)
  assert.ok(frames.slice(0,torn).every(f=>!f.openingArea && !f.massOut && !f.massIn))
  assert.ok(frames[torn].openingArea>0 && frames[torn].flow>0)
  assert.ok(frames[torn].exhaustJetJ>0)
  assert.ok(frames.every(f=>f.openingArea>=0 && f.openingArea<=diskArea))
  assert.ok(frames[sheared].mesh.vertices.length>frames[0].mesh.vertices.length)
  const initial=frames[0].mesh.masses.reduce((a,b)=>a+b)
  for (const {mesh,maxSpeed} of frames) {
    assert.equal(mesh.triangles.length,frames[0].mesh.triangles.length)
    assert.ok(Math.abs(mesh.masses.reduce((a,b)=>a+b)-initial)<initial*roundoff)
    assert.equal(new Set(mesh.triangles).size,mesh.masses.length)
    assert.ok(mesh.stress.every(Number.isFinite))
    assert.equal(mesh.vertices.length,mesh.velocities.length)
    let fastest=0
    for (let i=0;i<mesh.velocities.length;i+=3)
      fastest=Math.max(fastest,Math.hypot(...mesh.velocities.subarray(i,i+3)))
    assert.ok(Math.abs(maxSpeed-fastest)<1e-5)
  }
  assert.ok(frames.some(f=>f.flow<0))
  assert.ok(end.massOut>end.massIn && end.massIn>0 && end.energyIn>0)
  assert.equal(end.heatAdded,burstHeat)
  assert.ok(end.pressureBar<peak && Math.abs(end.pressureBar-1)<settledBar)
})

test("rejects invalid or unresolvable pulse parameters",()=>{
  for (const invalid of [{heat:-1},{heat:Infinity},{duration:0},{duration:NaN},{duration:Infinity},{thickness:0}])
    assert.throws(()=>runBurst({...cover,...invalid}),RangeError)
})
