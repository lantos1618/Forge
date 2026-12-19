import type { LiveCheckpoint, Study, StudySample, StudyVolume } from "./StudyPlayback.ts"
import type { Vec3 } from "./Units.ts"

const BAD_POINT="Expected positive XYZ cell counts and a position inside [0,1]³"
const NO_PRESSURE="No pressure at the selected gas sample"
const BAD_CLOCK="Expected a finite positive study clock", BAD_NAMES="Expected distinct named systems"
const VOLUME_CONFLICT="Multiple systems supply the same volume"
const BAD_STATE="Evolving systems require a checkpoint", BAD_SNAPSHOT="Invalid component checkpoint"
const BAD_STRIDE="Expected a positive display stride"
const TOO_LARGE="The initial and final fields exceed the viewer budget"
const TOO_DENSE="Increase display stride to fit the baked fields"
const XYZ=3, corners=[0,1] as const

export interface PressureField {
  readonly shape:Vec3
  readonly units:"Pa"|"dimensionless"
  pressure(i:number,j:number,k:number):number
}

/** Trilinear interpolation in normalized box coordinates. Samples live at
 * cell centres. The outer half-cell on each side uses its nearest centre. */
export function samplePressure(field:PressureField,uvw:Vec3):number {
  if (field.shape.length!==XYZ || uvw.length!==XYZ ||
      ![...field.shape].every(n=>Number.isSafeInteger(n) && n>0) || ![...uvw].every(x=>x>=0 && x<=1))
    throw new RangeError(BAD_POINT)
  const cell=uvw.map((u,axis)=>{
    const n=field.shape[axis]
    return Math.min(n-1,Math.max(0,u*n-0.5))
  })
  const [i,j,k]=cell.map(Math.floor)
  const [x,y,z]=[cell[0]-i,cell[1]-j,cell[2]-k]
  let pressure=0
  for (const dz of corners) for (const dy of corners) for (const dx of corners) {
    const weight=(dx ? x : 1-x)*(dy ? y : 1-y)*(dz ? z : 1-z)
    if (!weight) continue
    const p=field.pressure(i+dx,j+dy,k+dz)
    if (!Number.isFinite(p)) throw new RangeError(NO_PRESSURE)
    pressure+=weight*p
  }
  return pressure
}

export interface StudyClock {
  readonly intervals:number
  readonly intervalMs:number
  readonly dimensionless?:boolean
  readonly playbackScale?:number
}
export interface BakeOptions {
  readonly displayStride?:number
  /** Headless traces keep every step and omit geometry. */
  readonly metricsOnly?:boolean
}
export interface StudySystem {
  readonly name:string
  readonly volume?:StudyVolume
  readonly note?:string
  /** A shared boundary is bound once, before either component starts. */
  readonly immersedBeam?:Pick<StudyVolume,"lowerMM"|"upperMM"> & {parameters:Float64Array}
  /** Allocate independent state for every new Live or Baked run. */
  start(clock:StudyClock,systems?:readonly StudySystem[]):SystemState
}
export interface SystemCheckpoint {
  readonly bytes:number
  restore():SystemState
}
/** Per-step connections are local to the solve. Only the display sample
 * leaves the graph, so the worker never serializes field accessors. */
export interface SystemFrame extends StudySample {
  readonly pressureField?:PressureField
  readonly beamMotion?:Float64Array
}
type Outputs=Omit<SystemFrame,"ms"|"analysis"|"resolution">
type Stateful={
  advance(dtMs:number,upstream:SystemFrame):void
  checkpoint():SystemCheckpoint
}
/** sample reads state without mutating it. A stateless projection needs
 * only sample. All evolving components must also implement checkpoint. */
export type SystemState={
  readonly analysis?:string
  readonly resolution?:string
  sample(upstream:SystemFrame):Outputs
} & (Stateful | {advance?:never,checkpoint?:never})

// The native viewer allows 256 MiB for the complete JSON reply. Reserve
// space for CAD, scalars and control metadata outside the packed fields.
const fieldBudget=224*1024*1024
function packedBytes({volumeData,replacement}:StudySample) {
  const arrays=[volumeData,replacement?.triangles,replacement?.edges,replacement?.stressRatios]
  return arrays.reduce((bytes,a)=>bytes+4*Math.ceil((a?.byteLength ?? 0)/3),0)
}
function metrics({volumeData,replacement,physical,poses,gas,vectors,chambers,probePa,tailPa,tailM3s,...sample}:StudySample) {
  return sample
}

/** Advance and sample each component in declaration order. Downstream
 * components see the current frame, including all earlier outputs. The
 * initial or restored frame is sampled without advancing any component.
 * Each output key has a single owner and the shared clock owns ms. */
export function composeStudy(spec:StudyClock,...systems:StudySystem[]) {
  const clock=Object.freeze({...spec})
  const {intervalMs,intervals,dimensionless,playbackScale=1}=clock
  if (!(Number.isSafeInteger(intervals) && intervals>0 && intervalMs>0 && Number.isFinite(intervalMs*intervals)
      && playbackScale>0 && Number.isFinite(playbackScale))) throw new RangeError(BAD_CLOCK)
  if (!systems.length || new Set(systems.map(s=>s.name)).size!==systems.length ||
      systems.some(s=>!s.name.trim())) throw new RangeError(BAD_NAMES)
  const volumes=systems.filter(s=>s.volume)
  if (volumes.length>1) throw new RangeError(VOLUME_CONFLICT)
  const metadata={volume:volumes[0]?.volume,dimensionless,playbackScale}
  const notes=systems.map(s=>s.note).filter(Boolean)

  function snapshot(index:number,saved:(SystemCheckpoint|undefined)[]):LiveCheckpoint {
    if (saved.some(s=>s && (!Number.isSafeInteger(s.bytes) || s.bytes<0))) throw new RangeError(BAD_SNAPSHOT)
    const bytes=saved.reduce((total,entry)=>total+(entry?.bytes ?? 0),0)
    return {bytes,restore:()=>run(index,saved)}
  }
  function run(start:number,saved?:(SystemCheckpoint|undefined)[]) {
    const states=systems.map((system,i)=>saved?.[i]?.restore() ?? system.start(clock,systems))
    for (const state of states)
      if (!!state.advance!==!!state.checkpoint) throw new TypeError(BAD_STATE)
    const analysis=states.map((state,i)=>state.analysis ?? systems[i].name).join(" + ")
    const resolution=states.map(state=>state.resolution).filter(Boolean).join(" · ")
    let index=start
    function* frames() {
      while (true) {
        const sample:SystemFrame={ms:index*intervalMs,analysis,resolution}
        for (const [i,state] of states.entries()) {
          const upstream=Object.freeze({...sample})
          if (index!==start) state.advance?.(intervalMs,upstream)
          const outputs=state.sample(upstream)
          for (const field of Object.keys(outputs))
            if (Object.hasOwn(sample,field)) throw new Error(`${systems[i].name} cannot overwrite ${field}`)
          Object.assign(sample,outputs)
        }
        const {pressureField,beamMotion,...display}=sample
        yield notes.length ? {...display,phaseLabel:[display.phaseLabel,...notes].filter(Boolean).join(" · ")} : display
        if (index===intervals) return
        ++index
      }
    }
    const checkpoint=()=>snapshot(index,states.map(s=>s.checkpoint?.()))
    return {...metadata,outputIntervalMs:intervalMs,maxAdvanceMs:intervalMs,frames:frames(),checkpoint}
  }
  const live=()=>run(0)
  function bake({displayStride=1,metricsOnly=false}:BakeOptions={}):Study {
    if (!Number.isSafeInteger(displayStride) || displayStride<1) throw new RangeError(BAD_STRIDE)
    const samples:StudySample[]=[]
    let stride=displayStride, index=0, retained=0
    for (const sample of live().frames) {
      if (metricsOnly) samples.push(metrics(sample))
      else {
        const bytes=packedBytes(sample)
        if (!index && bytes) {
          const slots=Math.floor(fieldBudget/bytes)
          if (slots<2) throw new RangeError(TOO_LARGE)
          stride=Math.max(stride,Math.ceil(intervals/(slots-1)))
        }
        if (index%stride===0 || index===intervals) {
          retained+=bytes
          if (retained>fieldBudget) throw new RangeError(TOO_DENSE)
          samples.push(stride>displayStride
            ? {...sample,resolution:`${sample.resolution} · Display stride ${stride}`}
            : sample)
        }
      }
      ++index
    }
    // Sampling happened while solving so skipped fields were never retained.
    return {...metadata,samples}
  }
  return {live,bake}
}
