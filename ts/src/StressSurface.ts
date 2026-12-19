import type { FieldMesh } from "./StudyPlayback.ts"
import type { MeshPart } from "./Engine.ts"
import type { StressResult } from "./Studies.ts"
import type { Newtons, Pascals, Vec3 } from "./Units.ts"
import { direction } from "./CoilMesh.ts"
import { samplePressure, type PressureField, type StudySystem } from "./Systems.ts"

export const barSections = Object.freeze(["Full", "Longitudinal", "Cross-section"])
const FULL=0, LONG=1, CROSS=2, XYZ=3, MM_PER_M=1000, LOAD_STEPS=10
const IDENTITY=[1,0,0,0] as const
const BAD_INPUT="Expected a solved rectangular cantilever, section, positive displacement scale and yield stress"
const BAD_CUT="Increase resolution to expose an interior grid plane"
const PROBE="Pressure probe", PROBE_NOTE="One-way static beam", BAD_REFERENCE="A pressure probe needs a positive reference load"
const BAD_LOAD="Expected a finite tip load in newtons"
const MISSING_PRESSURE="Add a pressure field before the cantilever"

type TipDisplay = {
  part: MeshPart
  rotation?: Float64Array | readonly number[]
  yieldStress: Pascals
  section?: number
  displacementScale?: number
}

// Clip on actual mesh planes. Each face diagonal follows the Tet4 mesh's
// increasing-coordinate split. Only the twelve outline edges are visible.
function skin(nx:number,ny:number,nz:number,section:number) {
  const stride=[1,nx+1,(nx+1)*(ny+1)]
  const start=[0,0,0], end=[nx,ny,nz]
  if (section===LONG) {
    if (ny<2) throw new RangeError(BAD_CUT)
    start[1]=Math.floor(ny/2)
  }
  if (section===CROSS) {
    if (nx<2) throw new RangeError(BAD_CUT)
    end[0]=Math.floor(nx/2)
  }
  const triangles:number[]=[], edges:number[]=[]
  for (let axis=0;axis<XYZ;++axis) {
    const u=(axis+1)%XYZ, v=(axis+2)%XYZ
    for (const plane of [start[axis],end[axis]]) {
      const base=plane*stride[axis]
      for (let i=start[u];i<end[u];++i) {
        const line=base+i*stride[u]
        for (let j=start[v];j<end[v];++j) {
          const a=line+j*stride[v], b=a+stride[u], c=b+stride[v], d=a+stride[v]
          if (plane===start[axis]) triangles.push(a,d,c, a,c,b)
          else triangles.push(a,b,c, a,c,d)
        }
        for (const j of [start[v],end[v]]) {
          const a=line+j*stride[v]
          edges.push(a,a+stride[u])
        }
      }
    }
  }
  return {triangles,edges}
}

// The CAD mesh is in world metres. Sections and magnification apply only
// to the display. Both live and recorded studies use these same nodes.
export function cantileverSurface(result:StressResult, display:TipDisplay) {
  const {nx,ny,nz,field,displacements}=result
  const {part,rotation=IDENTITY,yieldStress,section=FULL,displacementScale=1}=display
  const count=(nx+1)*(ny+1)*(nz+1)
  if (!barSections[section] || !(displacementScale>0 && Number.isFinite(displacementScale)) ||
      !(yieldStress>0 && Number.isFinite(yieldStress)) || field.length!==count ||
      displacements.length!==count*XYZ || !part.triangles.length) throw new RangeError(BAD_INPUT)

  // Undo the rotation about the world origin. The transformed translation
  // stays in the bounds and returns to its original position on rotation.
  const [w,i,j,k]=rotation, inverse=[w,-i,-j,-k]
  const lo=[Infinity,Infinity,Infinity], hi=[-Infinity,-Infinity,-Infinity]
  const points=part.triangles
  for (let p=0;p<points.length;p+=XYZ) {
    const local=direction(inverse,[points[p],points[p+1],points[p+2]])
    for (let d=0;d<XYZ;d++) {
      lo[d]=Math.min(lo[d],local[d])
      hi[d]=Math.max(hi[d],local[d])
    }
  }

  const base=new Float64Array(count*XYZ), delta=new Float64Array(count*XYZ)
  let tip=0
  for (let z=0;z<=nz;++z) for (let y=0;y<=ny;++y) for (let x=0;x<=nx;++x) {
    const p=XYZ*(x+(nx+1)*(y+(ny+1)*z))
    base.set(direction(rotation,[lo[0]+(hi[0]-lo[0])*x/nx,
      lo[1]+(hi[1]-lo[1])*y/ny,lo[2]+(hi[2]-lo[2])*z/nz]),p)
    delta.set(direction(rotation,[displacements[p],displacements[p+1],displacements[p+2]]),p)
    if (x===nx) tip-=displacements[p+2]
  }
  const tipMM=MM_PER_M*tip/((ny+1)*(nz+1))
  const full=skin(nx,ny,nz,FULL)
  const visible=section===FULL ? full : skin(nx,ny,nz,section)
  function shape(topology:typeof full,scale:number):MeshPart {
    function positions(indices:readonly number[]) {
      const buffer=new Float32Array(indices.length*XYZ)
      let out=0
      for (const id of indices) {
        for (let p=id*XYZ;p<(id+1)*XYZ;++p) buffer[out++]=base[p]+delta[p]*scale
      }
      return buffer
    }
    return {path:[...part.path],mass:part.mass,color:part.color,
      triangles:positions(topology.triangles),edges:positions(topology.edges)}
  }

  return function sample(ms:number,fraction:number) {
    const replacement:FieldMesh={
      ...shape(visible,fraction*displacementScale),
      stressRatios:Float32Array.from(visible.triangles,id=>field[id]*Math.abs(fraction)/yieldStress),
    }
    return {ms, loadN:result.force*fraction, mm:tipMM*fraction,
      peakStress:result.maxVonMises*Math.abs(fraction), yieldStress, replacement,
      physical:()=>shape(full,fraction)}
  }
}

/** A one-way, quasi-static pressure probe. Supply the pressure-to-force
 * mapping explicitly. The linear Tet4 reference solution sets compliance. */
export function cantileverSystem(result:StressResult,display:TipDisplay,source:{
  position:Vec3
  load(pressure:number,units:PressureField["units"]):Newtons
}):StudySystem {
  if (!(result.force>0 && Number.isFinite(result.force))) throw new RangeError(BAD_REFERENCE)
  const deform=cantileverSurface(result,display)
  const resolution=`${result.elements} Tet4 · ${display.displacementScale ?? 1}× display`
  return {name:PROBE,note:PROBE_NOTE,start:()=>({
    resolution,
    sample(frame) {
      const field=frame.pressureField
      if (!field) throw new Error(MISSING_PRESSURE)
      const load=source.load(samplePressure(field,source.position),field.units)
      if (!Number.isFinite(load)) throw new RangeError(BAD_LOAD)
      const {ms,...outputs}=deform(frame.ms,load/result.force)
      return outputs
    },
  })}
}

/** One equilibrium at the applied load. Supply the resolved rotation for a rotated bar. */
export function cantileverSample(result:StressResult,display:TipDisplay) {
  return cantileverSurface(result,display)(0,1)
}

/** Linear elasticity gives an exact proportional sweep from a single solve.
 * The static sample's ms value only orders the load levels. */
export function cantileverSweep(result:StressResult,display:TipDisplay) {
  const sample=cantileverSurface(result,display)
  return {samples:Array.from({length:LOAD_STEPS+1},(_,i)=>sample(i,i/LOAD_STEPS))}
}
