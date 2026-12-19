import { Axis, u, type Material, type Vec3 } from "./ModelBuilders.ts"
import type { MeshPart } from "./Engine.ts"
import type { AirPort, PipeNetwork } from "./Manifold.ts"

// Shared centre lines and bore radii in metres. The straight-through header
// merges four runners into an end-capped log and an open axial tailpipe.
const runnerRadius=u.mm(16), wall=u.mm(2), runnerHeight=u.mm(43)
const runnerLength=u.mm(112), splitStation=u.mm(55), endAllowance=u.mm(34), tailLength=u.mm(215)
const frontSteps=24, backSteps=56, halfTurn=Math.PI, turn=2*halfTurn
const tetrahedronScale=1/6, outside=1, inside=-1
const title={primary:"Primary ",collector:"Collector",tailpipe:"Tailpipe"}
const invalid="Header wall intersects a runner or end cap"
export const guideHeightMM=65
export const tailDiameter={initial:64,min:40,max:80}
type Tube=PipeNetwork["tubes"][number]
type Branch={tube:Tube,station:number}
type Ring=Vec3[]

function move(p:Vec3,u:Vec3,l:number):Vec3 {
  return [p[0]+l*u[0],p[1]+l*u[1],p[2]+l*u[2]]
}
function dot(a:Vec3,b:Vec3) {
  return a[0]*b[0]+a[1]*b[1]+a[2]*b[2]
}
function cross([x,y,z]:Vec3,[a,b,c]:Vec3):Vec3 {
  return [y*c-z*b,z*a-x*c,x*b-y*a]
}

export function pipeBank(name:string,ids:readonly number[],inlets:AirPort[],outward:Vec3,tailRadius:number) {
  const galleries=inlets.map(({center:a,axis,radius})=>({a,b:move(a,axis,u.mm(guideHeightMM)),radius}))
  const runners=inlets.map(({center,axis})=>{
    const a=move(center,axis,runnerHeight)
    return {a,b:move(a,outward,runnerLength),radius:runnerRadius}
  })
  const start=move(runners[0].b,Axis.Y,-endAllowance)
  const joint=move(runners.at(-1)!.b,Axis.Y,endAllowance)
  const collector={a:start,b:joint,radius:tailRadius}
  const tail={a:joint,b:move(joint,Axis.Y,tailLength),radius:tailRadius}
  const outlet={center:tail.b,axis:Axis.Y,radius:tailRadius}
  return {name,ids,inlets,outlet,outward,galleries,runners,collector,tail}
}

type PipeBank=ReturnType<typeof pipeBank>
export function flowGeometry(banks:PipeBank[]) {
  const tubes:Tube[]=[],inlets:AirPort[]=[],outlets:AirPort[]=[]
  for (const bank of banks) {
    tubes.push(...bank.galleries,...bank.runners,bank.collector,bank.tail)
    for (const [i,id] of bank.ids.entries()) inlets[id-1]=bank.inlets[i]
    outlets.push(bank.outlet)
  }
  return {tubes,inlets,outlets}
}

// A pierced cylindrical shell cannot be represented by extruding a single
// sketch. Tessellate the exact cylinder intersections for the mesh and for
// exports. Inner and outer walls share rims with their branches, leaving
// no hidden wall in the gas path. Signed tetrahedra give the shell mass.
function shell() {
  const triangles:number[]=[],edges:number[]=[]
  let volume=0
  function triangle(a:Vec3,b:Vec3,c:Vec3,side:number) {
    if (side===inside) [b,c]=[c,b]
    volume+=dot(a,cross(b,c))*tetrahedronScale
    triangles.push(...a,...b,...c)
  }
  function quad(a:Vec3,b:Vec3,c:Vec3,d:Vec3,side:number) {
    triangle(a,b,c,side)
    triangle(a,c,d,side)
  }
  function join(a:Ring,b:Ring,side=outside) {
    for (let i=0;i<a.length;++i) {
      const j=(i+1)%a.length
      quad(a[i],a[j],b[j],b[i],side)
    }
  }
  function disc(center:Vec3,points:Ring,side:number) {
    for (let i=0;i<points.length;++i) triangle(center,points[i],points[(i+1)%points.length],side)
  }
  function outline(points:Ring) {
    for (let i=0;i<points.length;++i) edges.push(...points[i],...points[(i+1)%points.length])
  }
  function part(path:string[],material:Material):MeshPart {
    return {path,color:material.color,mass:u.kg(volume*material.density),
      triangles:Float32Array.from(triangles),edges:Float32Array.from(edges)}
  }
  return {quad,join,disc,outline,part}
}
type Shell=ReturnType<typeof shell>

// A runner cuts the front of the main tube. For each tangent offset t,
// the front surface is sqrt(R²−t²) high and the opening extends ±sqrt(r²−t²)
// along the main axis. Split the back at the same stations to avoid T joints.
function pierced(target:Shell,base:Vec3,axis:Vec3,facing:Vec3,length:number,radius:number,
                 branches:Branch[],branchLength:number,side:number) {
  const tangent=cross(axis,facing)
  const extra=side===outside ? wall : 0
  const R=radius+extra,r=branches[0].tube.radius+extra
  const angle=Math.asin(r/R)
  if (!(R>r && branches[0].station>r && length-branches.at(-1)!.station>r)) throw new RangeError(invalid)
  const columns=Array.from({length:frontSteps+backSteps},(_,i)=>{
    const front=i<=frontSteps
    const phi=front ? halfTurn*(i/frontSteps-0.5) : angle+(turn-2*angle)*(i-frontSteps)/backSteps
    const t=(front ? r : R)*Math.sin(phi)
    const depth=front ? Math.sqrt(R*R-t*t) : R*Math.cos(phi)
    const width=front && i && i<frontSteps ? r*Math.cos(phi) : 0
    const point=move(move(base,tangent,t),facing,depth)
    const edges=branches.map(({station})=>[
      move(point,axis,station-width),move(point,axis,station+width),
    ])
    return {point,edges,depth,end:move(point,axis,length)}
  })
  for (const [i,a] of columns.entries()) {
    const b=columns[(i+1)%columns.length]
    let left=a.point,right=b.point
    for (const j of branches.keys()) {
      target.quad(left,right,b.edges[j][0],a.edges[j][0],side)
      left=a.edges[j][1]
      right=b.edges[j][1]
    }
    target.quad(left,right,b.end,a.end,side)
  }
  const seams=branches.map((_,j)=>{
    const around=columns.slice(0,frontSteps+1).concat(columns.slice(1,frontSteps).reverse())
    const opening=around.map(({edges},i)=>edges[j][Number(i>frontSteps)])
    const seam=around.map(({depth},i)=>move(opening[i],facing,branchLength-depth))
    target.join(opening,seam,side)
    if (side===outside) target.outline(opening)
    return seam
  })
  return {base:columns.map(c=>c.point),end:columns.map(c=>c.end),seams}
}

function closeSeams(target:Shell,outer:Ring[],inner:Ring[]) {
  for (const [i,seam] of outer.entries()) {
    target.join(seam,inner[i])
    target.outline(seam)
  }
}

export function pipeMesh(bank:PipeBank,collarTop:number,material:Material,tip:Material) {
  const {name,ids,galleries,inlets,outward,runners,collector,tail}=bank
  const parts=galleries.map(({a,radius},i)=>{
    const primary=shell(),axis=inlets[i].axis
    const from=move(a,axis,collarTop),height=u.mm(guideHeightMM)-collarTop
    const opening=[{tube:runners[i],station:runnerHeight-collarTop}]
    const wallAt=(side:number)=>pierced(primary,from,axis,outward,height,radius,opening,splitStation,side)
    const inner=wallAt(inside),outer=wallAt(outside)
    primary.join(inner.base,outer.base)
    primary.join(outer.end,inner.end)
    primary.outline(outer.base)
    primary.outline(outer.end)
    closeSeams(primary,outer.seams,inner.seams)
    return primary.part([name,title.primary+ids[i]],material)
  })
  const log=shell(),inward:Vec3=[-outward[0],-outward[1],-outward[2]]
  const length=collector.b[1]-collector.a[1]
  function logWall(extra:number,side:number) {
    const start=move(collector.a,Axis.Y,-extra)
    const holes=runners.map(tube=>({tube,station:tube.b[1]-start[1]}))
    const skin=pierced(log,start,Axis.Y,inward,length+extra,collector.radius,holes,runnerLength-splitStation,side)
    log.disc(start,skin.base,-side)
    return skin
  }
  const inner=logWall(0,inside),outer=logWall(wall,outside)
  log.outline(outer.base)
  log.outline(outer.end)
  log.join(outer.end,inner.end)
  closeSeams(log,outer.seams,inner.seams)
  parts.push(log.part([name,title.collector],material))

  const outlet=shell()
  const extend=(ring:Ring)=>ring.map(p=>move(p,Axis.Y,tail.b[1]-tail.a[1]))
  const lip=extend(outer.end),mouth=extend(inner.end)
  outlet.join(inner.end,outer.end)
  outlet.join(outer.end,lip)
  outlet.join(inner.end,mouth,inside)
  outlet.join(lip,mouth)
  outlet.outline(lip)
  outlet.outline(mouth)
  parts.push(outlet.part([name,title.tailpipe],tip))
  return parts
}
