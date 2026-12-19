import { native } from "./Native.ts"
import type { Vec3 } from "./Units.ts"

const chargeWidth=4
const badChamber="Each cylinder needs one exhaust inlet and a positive port radius"
const badPair="A twin exhaust needs two outlet microphones"
export const manifoldBackends=Object.freeze(["auto","metal","cpu","webgpu"] as const)
export type ManifoldBackend=typeof manifoldBackends[number]
export interface AirPort {readonly center:Vec3;readonly axis:Vec3;readonly radius:number}
export interface PipeNetwork {
  readonly tubes:readonly {readonly a:Vec3;readonly b:Vec3;readonly radius:number}[]
  readonly inlets:readonly AirPort[]
  readonly outlets:readonly AirPort[]
  readonly pitchM:number
  readonly backend?:ManifoldBackend
  /** Adaptive control volumes can split and merge over the base grid at pitchM. */
  readonly mesh?:"uniform"|"adaptive"
  /** Allow eligible merged volumes to take one step while the fine cells take two. */
  readonly localTimeStepping?:boolean
  /** Group neighboring base cells into control volumes. One keeps the full grid. */
  readonly groupWidth?:1|4
  /** GPU workgroups for the full V8 solver. This leaves the cell grid intact. */
  readonly v8Groups?:number
}
const encodePorts=(ports:readonly AirPort[])=>Float64Array.from(
  ports.flatMap(({center,axis,radius})=>[...center,...axis,radius]))

// Headless runs can override Auto without changing a model's explicit choice.
function requestedBackend(backend:ManifoldBackend="auto") {
  if (backend!=="auto") return backend
  const value=process.env.FORGE_MANIFOLD_BACKEND?.trim().toLowerCase() || "auto"
  const selected=manifoldBackends.find(option=>option===value)
  if (!selected) throw new RangeError("FORGE_MANIFOLD_BACKEND must be auto, metal, cpu or webgpu")
  return selected
}

export function manifold(network:PipeNetwork,count:number,saved?:Float64Array,auto:"auto"|"v8-auto"="auto") {
  const {pitchM,tubes,inlets,outlets,mesh="uniform",localTimeStepping=false}=network
  if (inlets.length!==count || !inlets.every(p=>p.radius>0)) throw new RangeError(badChamber)
  if (outlets.length!==2) throw new RangeError(badPair)
  const backend=requestedBackend(network.backend),groupWidth=network.groupWidth ?? 1
  if (mesh!=="uniform" && mesh!=="adaptive") throw new RangeError("Expected uniform or adaptive exhaust mesh")
  const adaptive=mesh==="adaptive"
  if (adaptive && groupWidth!==1) throw new RangeError("Adaptive exhaust requires groupWidth 1")
  if (typeof localTimeStepping!=="boolean") throw new TypeError("Expected a boolean localTimeStepping option")
  if (localTimeStepping && !adaptive) throw new RangeError("Local time stepping requires an adaptive exhaust mesh")
  const groups=backend!=="cpu" && groupWidth===1 ? network.v8Groups : undefined
  if (backend==="webgpu" && auto!=="v8-auto") throw new RangeError("WebGPU needs the coupled V8 solver")
  const grid=new native.Manifold(pitchM,
    Float64Array.from(tubes.flatMap(({a,b,radius})=>[...a,...b,radius])),
    encodePorts(inlets),encodePorts(outlets),backend==="auto" ? auto : backend,groupWidth,groups,adaptive,localTimeStepping)
  if (saved) grid.restore(saved)
  // Cache the endpoint once per native call. Adaptive Metal traces also
  // carry the count at each intermediate crank degree for playback.
  let cells=grid.cells()
  const charges=new Float64Array(count*chargeWidth)
  return {
    get cells(){return cells},
    /** Seven values per base voxel. Local i, j, k, active volume ID,
     * volume in voxels, absolute pressure (Pa), speed (m/s). */
    adaptiveField:adaptive ? ()=>grid.adaptiveField() : undefined,
    backend:grid.backend(),
    profile:()=>grid.profile(),
    checkpoint:()=>grid.checkpoint(),
    stepV8(params:Float64Array,state:Float64Array,durationMs:number,maxSteps:number) {
      const data=grid.stepV8(params,state,durationMs,maxSteps)
      if (adaptive) cells=grid.cells()
      return data
    },
    prepare(i:number,mass:number,energy:number,volume:number,area:number) {
      const start=i*chargeWidth
      charges[start]=mass
      charges[start+1]=energy
      charges[start+2]=volume
      charges[start+3]=area
    },
    step(dt:number) {
      // Four inlet fields followed by two time traces per outlet.
      // The two microphones share the same sampling interval.
      const data=grid.stepPacked(dt,charges)
      if (adaptive) cells=grid.cells()
      const offset=4*count, n=(data.length-offset)/(2*outlets.length)
      return {mass:data.subarray(0,count),energy:data.subarray(count,2*count),
        jetJ:data.subarray(2*count,3*count),outletPa:data.subarray(3*count,offset),
        probes:[data.subarray(offset,offset+n),data.subarray(offset+n,offset+2*n)],
        volumeRates:[data.subarray(offset+2*n,offset+3*n),data.subarray(offset+3*n)]}
    },
  }
}
