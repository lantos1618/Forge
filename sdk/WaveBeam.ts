import type { MeshPart } from "./Engine.ts"
import type { FieldMesh } from "./StudyPlayback.ts"
import type { Vec3 } from "./Units.ts"
import type { SystemFrame } from "./Systems.ts"

// Illustrative reference scales for coupling to the dimensionless wave.
// One unit of length spans the height of the CAD box.
const pressurePa=1e5, densityKgM3=100, mmPerM=1000, aspect=4
const massFraction=33/140, defaultDamping=0.12
const xyz=3, faceStride=3*xyz, tolerance=1e-6, segments=32
const badBeam="Expected a solid, axis-aligned rectangular beam"
const badBox="Expected a 4 × 1 × 1 wave box"
const badPose="Place the upright beam inside the wave box with its root on the bottom"
const badMaterial="Expected positive beam density, Young's modulus and yield stress, and damping ratio from 0 to 1"
const badState="Expected finite beam displacement, speed and force"

type BeamMaterial={density:number,youngsModulus:number,yieldStrength:number}
type WaveBox={lowerMM:Vec3,upperMM:Vec3}
type BeamOptions={rigid?:boolean,dampingRatio?:number}

// MeshPart stores world metres. Check the six planes and their areas so a
// cutout, rounded part or rotated beam cannot silently become a solid box.
function rectangle(points:Float32Array) {
  if (!points.length || points.length%faceStride || !points.every(Number.isFinite)) throw new RangeError(badBeam)
  const lo=[Infinity,Infinity,Infinity], hi=[-Infinity,-Infinity,-Infinity]
  for (let i=0;i<points.length;i+=xyz) for (let axis=0;axis<xyz;++axis) {
    lo[axis]=Math.min(lo[axis],points[i+axis])
    hi[axis]=Math.max(hi[axis],points[i+axis])
  }
  const spans=hi.map((v,i)=>v-lo[i])
  if (spans.some(v=>v<=0)) throw new RangeError(badBeam)
  const areas=new Float64Array(2*xyz)
  for (let i=0;i<points.length;i+=faceStride) {
    let face=-1
    for (let axis=0;axis<xyz;++axis) {
      const p=points[i+axis]
      if ((p!==lo[axis] && p!==hi[axis]) || points[i+xyz+axis]!==p || points[i+2*xyz+axis]!==p) continue
      const u=(axis+1)%xyz, v=(axis+2)%xyz
      const det=(points[i+xyz+u]-points[i+u])*(points[i+2*xyz+v]-points[i+v])
        -(points[i+xyz+v]-points[i+v])*(points[i+2*xyz+u]-points[i+u])
      face=2*axis+Number(p===hi[axis])
      areas[face]+=Math.abs(det)/(2*spans[u]*spans[v])
      break
    }
    if (face<0) throw new RangeError(badBeam)
  }
  if (areas.some(a=>Math.abs(a-1)>tolerance)) throw new RangeError(badBeam)
  return {lo,hi,spans}
}

// Split each narrow face at the neutral axis so the stress field can
// fall to zero through the thickness. Only true outline edges are drawn.
const ring=[[-1,-1],[0,-1],[1,-1],[1,1],[0,1],[-1,1]] as const
const corners=ring.length
function topology() {
  const triangles:number[]=[], edges:number[]=[]
  function quad(a:number,b:number,c:number,d:number) { triangles.push(a,b,c,a,c,d) }
  for (let j=0;j<segments;++j) for (let i=0;i<corners;++i) {
    const a=j*corners+i, b=j*corners+(i+1)%corners
    quad(a,b,b+corners,a+corners)
    if (ring[i][0]) edges.push(a,a+corners)
    if (!j) edges.push(a,b)
    if (j===segments-1) edges.push(a+corners,b+corners)
  }
  const top=segments*corners
  quad(0,5,4,1)
  quad(1,4,3,2)
  quad(top,top+1,top+4,top+5)
  quad(top+1,top+2,top+3,top+4)
  return {triangles,edges}
}
const skin=topology()

/** Upright rectangular cantilever, clamped at the bottom and moving along X.
 * The surface and native wall use the same assumed mode φ(s) = s²(3−s)/2.
 * Stress is the linear bending estimate E x φ''(s) q / L². */
export function createWaveBeam(part:MeshPart, material:BeamMaterial, box:WaveBox,
  {rigid=false,dampingRatio=defaultDamping}:BeamOptions={}) {
  const {density,youngsModulus,yieldStrength}=material
  if (![density,youngsModulus,yieldStrength].every(v=>v>0 && Number.isFinite(v)) ||
      !(Number.isFinite(dampingRatio) && dampingRatio>=0 && dampingRatio<=1)) throw new RangeError(badMaterial)
  const {lowerMM,upperMM}=box
  const span=upperMM.map((v,i)=>(v-lowerMM[i])/mmPerM)
  const length=span[2]
  if (!(length>0 && Number.isFinite(length) && Math.abs(span[0]/length-aspect)<tolerance &&
      Math.abs(span[1]/length-1)<tolerance)) throw new RangeError(badBox)
  const {lo,hi,spans}=rectangle(part.triangles)
  const lower=lowerMM.map(v=>v/mmPerM)
  const root=lower[2], epsilon=length*tolerance
  if (Math.abs(lo[2]-root)>epsilon || hi[2]>=root+length-epsilon ||
      [0,1].some(i=>lo[i]<=lower[i]+epsilon || hi[i]>=lower[i]+span[i]-epsilon)) throw new RangeError(badPose)

  const [thickness,width,height]=spans
  const x=(lo[0]+hi[0])/2, y=(lo[1]+hi[1])/2
  const modalMass=massFraction*density*width*thickness*height
  const inertia=width*thickness**3/12
  const modalStiffness=3*youngsModulus*inertia/height**3
  const parameters=new Float64Array([
    (x-lower[0])/length,(y-lower[1])/length,height/length,width/length,thickness/length,
    modalMass/(densityKgM3*length**3),modalStiffness/(pressurePa*length),dampingRatio,Number(rigid),
  ])
  const nodes=(segments+1)*corners
  const rest=new Float64Array(nodes*xyz), mode=new Float64Array(nodes), bending=new Float64Array(nodes)
  for (let i=0;i<nodes;++i) {
    const [px,py]=ring[i%corners], s=Math.floor(i/corners)/segments
    rest.set([x+px*thickness/2,y+py*width/2,root+s*height],i*xyz)
    mode[i]=s*s*(3-s)/2
    bending[i]=Math.abs(px)*(1-s)
  }
  function surface(displacement:number):MeshPart {
    function positions(ids:number[]) {
      const vertices=new Float32Array(ids.length*xyz)
      let j=0
      for (const i of ids) {
        vertices[j++]=rest[xyz*i]+displacement*mode[i]
        vertices[j++]=rest[xyz*i+1]
        vertices[j++]=rest[xyz*i+2]
      }
      return vertices
    }
    return {path:[...part.path],mass:part.mass,color:part.color,
      triangles:positions(skin.triangles),edges:positions(skin.edges)}
  }
  function sample(tip:number,speed:number,force:number) {
    if (![tip,speed,force].every(Number.isFinite)) throw new RangeError(badState)
    const displacement=rigid ? 0 : tip*length
    const stress=youngsModulus*(thickness/2)*3*Math.abs(displacement)/height**2
    const replacement:FieldMesh={...surface(displacement),
      ...(!rigid && {stressRatios:Float32Array.from(skin.triangles,i=>bending[i]*stress/yieldStrength)})}
    return {replacement,physical:()=>surface(displacement),loadN:force*pressurePa*length**2,
      mm:displacement*mmPerM,...(!rigid && {peakStress:stress,yieldStress:yieldStrength})}
  }
  return {
    parameters,sample,immersedBeam:{lowerMM,upperMM,parameters},
    name:rigid ? "Rigid beam" : "Flexible beam",
    note:rigid ? "Fixed wall" : "Two-way bending · illustrative scales",
    start:()=>({
      resolution:rigid ? "Fixed wall" : "1 mode · 1× shape",
      sample({beamMotion}:SystemFrame) {
        if (!beamMotion) throw new Error("Place the wave system before its immersed beam")
        return sample(beamMotion[0],beamMotion[1],beamMotion[2])
      },
    }),
  }
}

export type WaveBeam=ReturnType<typeof createWaveBeam>
