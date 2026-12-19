import assert from "node:assert/strict"
import { test } from "node:test"
import create from "../../examples/09-v8.ts"
import { indexedMesh } from "../../plugins/Mesh.ts"
import { CYCLE_DEG } from "../../sdk/EngineCycle.ts"
import { direction } from "../../sdk/CoilMesh.ts"
import { deckHeightM, delta, motionAt, v8Pipes } from "../../sdk/V8Geometry.ts"
import { firingOrder } from "../../sdk/V8Cycle.ts"
import type { MeshPart, RigidPose, Vec3 } from "../../sdk/index.ts"

const xyz=3, first=1, pair=2, x=0, y=1, z=2
const roundOff=1e-10, meshRoundOff=1e-7, camTolerance=0.00004
const rod="Rod ", pin="Wrist pin ", crank="Crankshaft", journal="pin"
const main="Main bearings", bed="Bedplate", flywheel="ring", pulley="damper"
const roller=" roller ", lobe="Lobe ", wheel="wheel", cam=" cam"
const valves=["Intake","Exhaust"], left="Left ", right="Right "
const banks=[right,left], limits=["min","max"] as const
const header=" exhaust",primary="Primary ",collector="Collector",tail="Tailpipe",exhaust="Exhaust "
const primaryOpenings=3,tailOpenings=2,mmPerM=1000,disc="disc"
const cylinderNos=Array.from({length:firingOrder.length},(_,i)=>i+first)
const close=(a:number,b:number,tol=roundOff)=>assert.ok(Math.abs(a-b)<tol,`${a} differs from ${b}`)

function transformed(pose:RigidPose,local:Vec3) {
  const q=direction(pose.rotation,local)
  return q.map((c,i)=>c+pose.translation[i]) as [number,number,number]
}
function bounds(part:MeshPart,axis:number) {
  let low=Infinity,high=-Infinity
  for (let j=axis;j<part.triangles.length;j+=xyz) {
    low=Math.min(low,part.triangles[j])
    high=Math.max(high,part.triangles[j])
  }
  return {low,high,centre:(low+high)/2}
}

test("the V8 rods meet the same four machined crankpins and all eight wrist pins",()=>{
  const study=create()
  const spec=study.specification()
  const parts=study.mesh()
  const start=motionAt(spec,study.settings.crankAngleDeg)
  const crankpins=parts.filter(p=>p.path[0]===crank && p.path.at(-1)===journal)
  assert.equal(crankpins.length,cylinderNos.length/pair)
  for (const [i,p] of crankpins.entries()) {
    const a=start.poses[rod+(i*pair+first)].translation
    const b=start.poses[rod+(i*pair+pair)].translation
    close(bounds(p,x).centre,a[x],meshRoundOff)
    close(bounds(p,z).centre,a[z],meshRoundOff)
    assert.ok(bounds(p,y).low<a[y] && a[y]<b[y] && b[y]<bounds(p,y).high)
  }
  for (let deg=0;deg<=CYCLE_DEG;++deg) {
    const {poses,gasBases,gasAxes}=motionAt(spec,deg)
    const shaft=delta(poses[crank],start.poses[crank])
    for (const n of cylinderNos) {
      const link=poses[rod+n], big=link.translation, small=poses[pin+n].translation
      const onShaft=transformed(shaft,start.poses[rod+n].translation)
      const onWrist=transformed(link,[0,spec.rodM,0])
      for (const i of [x,y,z]) {
        close(onShaft[i],big[i])
        close(onWrist[i],small[i])
      }
      const axis=gasAxes[n-1], base=gasBases[n-1]
      close(Math.hypot(...axis),1)
      close(axis[y],0)
      close(base[y],small[y])
      const height=deckHeightM(spec)-base[x]*axis[x]-base[z]*axis[z]
      assert.ok(height>=spec.clearanceM-roundOff && height<=spec.clearanceM+spec.strokeM+roundOff)
    }
  }
})

// Shortest distance in the cam plane from the moving roller axis to the
// edges of the actual tessellated lobe in its original CAD pose.
function separation(edges:Float32Array,centre:Vec3) {
  let squared=Infinity
  for (let j=0;j<edges.length;j+=2*xyz) {
    const dx=edges[j+xyz+x]-edges[j+x], dz=edges[j+xyz+z]-edges[j+z]
    const px=centre[x]-edges[j+x], pz=centre[z]-edges[j+z]
    const lengthSquared=dx*dx+dz*dz
    const t=lengthSquared ? Math.max(0,Math.min(1,(dx*px+dz*pz)/lengthSquared)) : 0
    squared=Math.min(squared,(px-t*dx)**2+(pz-t*dz)**2)
  }
  return Math.sqrt(squared)
}

test("all 16 V8 cam lobes stay in contact with their own roller for a full four-stroke cycle",()=>{
  const study=create()
  const spec=study.specification(), parts=study.mesh()
  const start=motionAt(spec,study.settings.crankAngleDeg).poses
  const profiles=[]
  for (const n of cylinderNos) for (const valve of valves) {
    const shaft=banks[(n-first)%pair]+valve.toLowerCase()+cam
    const tappet=valve+roller+n
    const guide=parts.find(p=>p.path[0]===tappet && p.path.at(-1)===wheel)!
    const face=parts.find(p=>p.path[0]===shaft && p.path.at(-1)===lobe+n)!
    const rollerSpan=bounds(guide,y), lobeSpan=bounds(face,y)
    assert.ok(rollerSpan.low<lobeSpan.low && rollerSpan.high>lobeSpan.high)
    const radial=bounds(guide,x), radius=(radial.high-radial.low)/2
    profiles.push({shaft,tappet,face,radius})
  }
  for (let deg=0;deg<CYCLE_DEG;deg++) {
    const {poses}=motionAt(spec,deg)
    for (const {shaft,tappet,face,radius} of profiles) {
      const centre=transformed(delta(start[shaft],poses[shaft]),poses[tappet].translation)
      close(separation(face.edges,centre),radius,camTolerance)
    }
  }
})

test("V8 front pulley and flywheel clear the bearing frames and ground at both stroke limits",()=>{
  const study=create()
  for (const end of limits) {
    const {bore,stroke}=study.controls
    study.set({bore:bore[end],stroke:stroke[end]})
    const parts=study.mesh()
    const fixed=parts.filter(p=>p.path[0]===main)
    const rear=parts.find(p=>p.path.at(-1)===flywheel)!
    const front=parts.find(p=>p.path.at(-1)===pulley)!
    const floor=Math.min(...parts.filter(p=>p.path[0]===bed).map(p=>bounds(p,z).low))
    const hub=bounds(rear,y),nose=bounds(front,y)
    assert.ok(floor<bounds(rear,z).low)
    for (const part of fixed) {
      const axial=bounds(part,y)
      assert.ok(axial.high<hub.low)
      assert.ok(axial.low>nose.high)
    }
  }
})

// Run the actual 3MF/STL topology check. A closed, hollow fitting with
// n connected ports has genus n−1. This catches blocked branch openings.
function closedShell(part:MeshPart,openings:number) {
  const {vertices,faces}=indexedMesh(part)
  const genus=openings-1
  assert.ok(part.mass>0)
  assert.equal(vertices.length-faces.length/2,2-2*genus)
}

test("the coupled V8 exhaust shares inlet centres, tail bores and tip locations with the exported mesh",()=>{
  const study=create()
  for (const limit of limits) {
    const {stroke,clearance,tailDiameter}=study.controls
    study.set({stroke:stroke[limit],clearance:clearance[limit],tailDiameter:tailDiameter[limit]})
    const spec=study.specification()
    const {inlets,outlets,tubes}=v8Pipes(spec,tailDiameter[limit])
    const parts=study.mesh()
    indexedMesh(parts.find(p=>p.path.at(-1)===disc)!)
    close(parts.reduce((sum,p)=>sum+p.mass,0),study.resolve().mass)
    assert.equal(inlets.length,cylinderNos.length)
    assert.equal(outlets.length,banks.length)
    const headers=parts.filter(p=>p.path[0].endsWith(header))
    const reference=motionAt(spec,0)
    for (const [i,port] of inlets.entries()) {
      const n=i+first
      const stem=reference.poses[exhaust+n]
      // The valve may already be lifted at shaft angle zero. Recover
      // the deck position by projecting its stem onto the head plane.
      const axis=reference.gasAxes[i]
      const height=stem.translation[x]*axis[x]+stem.translation[z]*axis[z]
      for (const k of [x,y,z]) {
        close(axis[k],port.axis[k])
        close(stem.translation[k]+(deckHeightM(spec)-height)*axis[k],port.center[k])
      }
      assert.ok(tubes.some(t=>t.a===port.center && t.radius===port.radius))
      closedShell(headers.find(p=>p.path.at(-1)===primary+n)!,primaryOpenings)
    }
    for (const [i,port] of outlets.entries()) {
      const bank=headers.filter(p=>p.path[0].startsWith(banks[i]))
      const tip=bank.find(p=>p.path.at(-1)===tail)!
      closedShell(bank.find(p=>p.path.at(-1)===collector)!,inlets.length/outlets.length+1)
      closedShell(tip,tailOpenings)
      const edge=tip.edges
      let bore=Infinity
      for (let j=0;j<edge.length;j+=xyz) {
        close(edge[j+y],port.center[y],meshRoundOff)
        bore=Math.min(bore,Math.hypot(edge[j+x]-port.center[x],edge[j+z]-port.center[z]))
      }
      close(bore,port.radius,meshRoundOff)
      close(port.radius,tailDiameter[limit]/(pair*mmPerM))
      assert.ok(tubes.some(t=>t.b===port.center && t.radius===port.radius))
    }
  }
})
