import assert from "node:assert/strict"
import { test } from "node:test"
import { b, u, Mate, composeStudy, createEngine, waveClock, waveSystem } from "../../sdk/index.ts"
import { createWaveBeam } from "../../sdk/WaveBeam.ts"
import { stl } from "../../plugins/Stl.ts"

const box={lowerMM:[-160,-40,0],upperMM:[160,40,80]} as const
const polymer=b.material({density:u.kgPerM3(1100),youngsModulus:u.MPa(100),yieldStrength:u.MPa(25),
  poissonsRatio:0.33,friction:0.2,restitution:0.1,color:"#435B76"})
const stock=b.rect(8,32), height=56
function mesh(shape=stock,x=0,y=0,z=0) {
  const arm=shape.extrude(height).material(polymer).at(x,y,z)
  return createEngine({controls:b.inputs({}),model:()=>b.assembly({arm}).resolve(p=>[Mate.fix(p.arm)])}).mesh()[0]
}
function near(value:number,expected:number) {
  assert.ok(Math.abs(value-expected)<1e-6*Math.max(1,Math.abs(expected)),`${value} ≠ ${expected}`)
}

test("beam location and modal properties come from solved world geometry and material",()=>{
  const {parameters}=createWaveBeam(mesh(stock,20,-12),polymer,box)
  const modeMass=33/140*polymer.density*0.008*0.032*0.056
  const inertia=0.032*0.008**3/12
  const stiffness=3*polymer.youngsModulus*inertia/0.056**3
  const expected=[2.25,0.35,0.7,0.4,0.1,modeMass/(100*0.08**3),stiffness/(1e5*0.08),0.12,0]
  assert.equal(parameters.length,expected.length)
  expected.forEach((value,i)=>near(parameters[i],value))
  const thicker=createWaveBeam(mesh(b.rect(16,32)),polymer,box,{dampingRatio:0}).parameters
  near(thicker[5],parameters[5]*2)
  near(thicker[6],parameters[6]*8)
  assert.equal(thicker[7],0)
})

test("the exported beam and stress overlay follow the clamped cubic mode at actual scale",()=>{
  const part=mesh()
  const beam=createWaveBeam(part,polymer,box)
  const {replacement,physical,loadN,mm,peakStress}=beam.sample(0.1,0.05,0.25)
  near(loadN,160)
  near(mm,8)
  near(peakStress!,polymer.youngsModulus*0.004*3*0.008/0.056**2)
  assert.equal(replacement.mass,part.mass)
  assert.deepEqual(replacement.path,part.path)
  const vertices=replacement.triangles, field=replacement.stressRatios!
  assert.equal(vertices.length,field.length*3)
  const levels=new Set<number>()
  for (let i=0;i<field.length;++i) {
    const s=vertices[3*i+2]/0.056
    levels.add(s)
    const x=vertices[3*i]-0.008*s*s*(3-s)/2
    near(Math.abs(x),Math.abs(x)<1e-6 ? 0 : 0.004)
    near(field[i],peakStress!*(1-s)*Math.abs(x)/(0.004*polymer.yieldStrength))
  }
  assert.ok(levels.size>10)
  const exported=physical()
  assert.deepEqual(exported.triangles,vertices)
  assert.deepEqual(exported.edges,replacement.edges)
  assert.ok(!("stressRatios" in exported))
  assert.doesNotThrow(()=>stl(exported))
  const reversed=beam.sample(-0.1,0,-0.25)
  near(reversed.mm,-8)
  near(reversed.loadN,-160)
  assert.deepEqual(reversed.replacement.stressRatios,field)
  assert.notDeepEqual(reversed.replacement.triangles,vertices)
})

test("a rigid obstacle carries the pressure resultant without synthetic bending stress",()=>{
  const beam=createWaveBeam(mesh(),polymer,box,{rigid:true})
  assert.equal(beam.parameters[8],1)
  const sample=beam.sample(0.1,0.05,0.25)
  near(sample.loadN,160)
  assert.equal(sample.mm,0)
  assert.equal(sample.peakStress,undefined)
  assert.equal(sample.replacement.stressRatios,undefined)
  assert.deepEqual(sample.replacement.triangles,beam.sample(0,0,0).replacement.triangles)
})

test("wave coupling rejects unsupported solids, placement and invalid physical data",()=>{
  for (const part of [mesh(stock.cut(b.rect(4,20))),mesh(stock.round(2)),
    mesh(stock,0,0,2),mesh(stock,158),mesh(stock,0,30)]) {
    assert.throws(()=>createWaveBeam(part,polymer,box),RangeError)
  }
  const part=mesh()
  assert.throws(()=>createWaveBeam(part,polymer,{...box,upperMM:[100,40,80]}),RangeError)
  assert.throws(()=>createWaveBeam(part,{...polymer,density:0},box),RangeError)
  assert.throws(()=>createWaveBeam(part,polymer,box,{dampingRatio:-1}),RangeError)
  assert.throws(()=>createWaveBeam(part,polymer,box,{dampingRatio:2}),RangeError)
  assert.throws(()=>createWaveBeam(part,polymer,box).sample(NaN,0,0),RangeError)
})

test("the composed grid follows CAD placement and validates shared bounds and wall count",()=>{
  const wave=waveSystem({...box,backend:"cpu"})
  const beam=createWaveBeam(mesh(stock,20,-10),polymer,box)
  const fixed=createWaveBeam(mesh(),polymer,box,{rigid:true})
  const first=composeStudy(waveClock,wave,beam).live().frames.next()
  assert.ok(!first.done && first.value.volumeData)
  const field=first.value.volumeData
  const at=(x:number,y:number,z:number)=>field[2*(x+64*(y+16*z))]
  assert.equal(at(36,6,6),0)
  assert.ok(at(32,8,6)>0 && at(36,6,13)>0 && at(36,13,6)>0)
  assert.throws(()=>composeStudy(waveClock,wave,beam,fixed).live(),/one immersed beam/)
  const shifted=waveSystem({lowerMM:[-159,-40,0],upperMM:[161,40,80]})
  assert.throws(()=>composeStudy(waveClock,shifted,beam).live(),/same CAD bounds/)
  assert.throws(()=>composeStudy(waveClock,beam,wave).live().frames.next(),/before its immersed beam/)
})
