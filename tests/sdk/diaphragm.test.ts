import assert from "node:assert/strict"
import { test } from "node:test"
import { Diaphragm, sheetAluminium, type DiaphragmMesh } from "../../sdk/Diaphragm.ts"

const MM=1e-3, US=1e-6, MPA=1e6
const disk={radius:25*MM,thickness:0.5*MM}
const pitch=5*US, intervals=100, xyz=3, z=2
const elastic=0.05*MPA, yielding=0.6*MPA, overload=1.5*MPA
const coarseRings=4, fineRings=8, sectors=6
const weakRim={shearStrength:8*MPA}, brittle={fractureStrain:0.01}
const relativeTolerance=1e-10, meshTolerance=0.06
const restArea=Math.PI*disk.radius**2

function near(actual:number,expected:number) {
  assert.ok(Math.abs(actual-expected)<=relativeTolerance*Math.abs(expected),
            `${actual} differs from ${expected}`)
}

// Deterministic numerical loads with no gas solver, viewer or timeline.
function pulse(d:Diaphragm,peak:number) {
  let maxZ=0
  for (let i=0;i<intervals;i++) {
    const s=d.step(pitch,peak*Math.sin(Math.PI*(i+0.5)/intervals))
    maxZ=Math.max(maxZ,s.maxZ)
  }
  return maxZ
}

function intactProjection(mesh:DiaphragmMesh) {
  const {vertices:v,triangles:t}=mesh
  let area=0
  for (let i=0;i<t.length;i+=3) {
    const a=xyz*t[i], b=xyz*t[i+1], c=xyz*t[i+2]
    const face=((v[b]-v[a])*(v[c+1]-v[a+1])-(v[b+1]-v[a+1])*(v[c]-v[a]))/2
    assert.ok(face>0)
    area+=face
  }
  return area
}

test("the unpressurized polar mesh remains exactly at rest and covers the clamped polygon",()=>{
  const d=new Diaphragm({...disk,rings:coarseRings,sectors})
  const before=d.mesh(), first=d.sample()
  const n=coarseRings*sectors
  const polygon=n*disk.radius**2*Math.sin(2*Math.PI/n)/2
  assert.ok(Math.abs(intactProjection(before)-polygon)<1e-7*polygon)
  const dt=pitch*intervals
  assert.deepEqual(d.step(dt,0),{...first,time:dt})
  assert.deepEqual(d.mesh(),before)
  before.vertices.fill(NaN)
  assert.ok(d.mesh().vertices.every(Number.isFinite))
})

test("the first impulse obeys pressure times area and the support stays fixed",()=>{
  for (const sign of [-1,1]) {
    const d=new Diaphragm(disk)
    const dt=d.stableStep/2, pressure=sign*elastic
    const s=d.step(dt,pressure)
    near(s.centerZ,pressure*dt*dt/(sheetAluminium.density*disk.thickness))
    assert.ok(s.volume*sign>0 && s.openingArea===0)
    const {vertices}=d.mesh()
    for (let j=0;j<vertices.length;j+=xyz)
      if (Math.hypot(vertices[j],vertices[j+1])>disk.radius-MM) assert.equal(vertices[j+z],0)
  }
})

test("elastic deflection is mesh-consistent and yielding retains plastic history",()=>{
  const coarse=new Diaphragm({...disk,rings:coarseRings})
  const fine=new Diaphragm({...disk,rings:fineRings})
  const a=pulse(coarse,elastic), b=pulse(fine,elastic)
  assert.ok(b>0 && Math.abs(a/b-1)<meshTolerance)
  assert.equal(fine.sample().plasticStrain,0)
  const d=new Diaphragm(disk)
  assert.ok(pulse(d,yielding)>b)
  const loaded=d.sample(), unloaded=d.step(pitch,0)
  assert.ok(loaded.peakStress>=sheetAluminium.yieldStress && loaded.plasticStrain>0)
  assert.ok(unloaded.plasticStrain>=loaded.plasticStrain)
  assert.equal(unloaded.openingArea,0)
})

test("rim shear releases supports and tensile rupture splits seams without losing aluminium",()=>{
  for (const material of [weakRim,brittle]) {
    const d=new Diaphragm({...disk,material})
    const before=d.mesh()
    pulse(d,yielding)
    const s=d.sample(), after=d.mesh()
    assert.ok(s.openingArea>0 && s.openingArea<=restArea)
    assert.equal(after.triangles.length,before.triangles.length)
    near(after.masses.reduce((a,b)=>a+b),before.masses.reduce((a,b)=>a+b))
    assert.equal(new Set(after.triangles).size,after.masses.length)
    assert.ok(after.masses.every(mass=>mass>0))
    assert.ok(after.damage.some(x=>x===1))
    if (material===weakRim) {
      assert.equal(s.torn,0)
      assert.ok(s.sheared>0 && s.shearDamage===1)
      // The entire cap has separated. It can drift, but gas cannot
      // perform additional work on an absent cover.
      assert.equal(d.step(pitch,yielding).volume,s.volume)
    } else {
      assert.equal(s.sheared,0)
      assert.ok(s.torn>0 && s.tearDamage===1)
      assert.ok(after.vertices.length>before.vertices.length)
    }
  }
})

test("a stronger pulse can trigger both failure modes and leaves finite fragments",()=>{
  const d=new Diaphragm(disk)
  pulse(d,overload)
  const s=d.step(intervals*pitch,0)
  assert.ok(s.torn>0 && s.sheared>0 && s.openingArea>0)
  const frame=d.mesh()
  assert.ok(frame.triangles.length>0 && frame.vertices.every(Number.isFinite))
  assert.ok(frame.triangles.every(index=>xyz*index<frame.vertices.length))
  assert.ok(frame.damage.every(x=>x>=0 && x<=1))
})

test("invalid geometry, material, pressure and time fail before integration",()=>{
  for (const options of [{rings:0},{sectors:1},{thickness:0},{radius:NaN},{material:{density:0}},
                         {material:{poissonsRatio:0.5}},{material:{shearStrength:Infinity}}])
    assert.throws(()=>new Diaphragm({...disk,...options}),RangeError)
  const d=new Diaphragm(disk), start=d.sample()
  assert.throws(()=>d.step(-pitch,0),RangeError)
  assert.throws(()=>d.step(pitch,Infinity),RangeError)
  assert.deepEqual(d.sample(),start)
})
