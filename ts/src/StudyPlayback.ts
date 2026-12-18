import type { MeshPart } from "./Engine.ts"
import type { RigidPose } from "./Mechanism.ts"
import { b, type Controls, type Housing, type Input } from "./ModelBuilders.ts"

// A timed trajectory and a static load axis have different playback rules.
export const StudyKind=Object.freeze({Dynamic:"dynamic",Equilibrium:"equilibrium"} as const)
export type StudyKind=typeof StudyKind[keyof typeof StudyKind]

const BAKED=1
// Preserve the existing serialized index and public recorded spelling.
export const runModes=Object.freeze({live:0,baked:BAKED,recorded:BAKED})
export const runMode=b.choice(["Live","Baked"],runModes.live)
const XYZ=3, VECTOR=2*XYZ
const BAD_VECTORS="Expected finite XYZ positions and velocities in SI"
const BAD_MODE="Include the runMode control in the model inputs"
const BAD_PROVIDER="Expected both live and bake study providers"
const BAD_KIND="Expected a dynamic or equilibrium study"
const BAD_CONTROL="Unknown playback control: "
const CONFLICT="A bake setting cannot also be a live input: "
const MODE_KEY="runMode"
const BAD_READOUT="Expected a numeric sample field, a label, optional unit and finite scale, and 0–6 decimal places"
const MIN_DIGITS=0, MAX_DIGITS=6
// Keep the runtime allowlist exhaustive as the sample type evolves.
const numericFields={
  ms:true,solveMs:true,pressureBar:true,velocity:true,stopN:true,springN:true,peakN:true,loadN:true,
  mm:true,centerZ:true,maxZ:true,peakStress:true,yieldStress:true,spark:true,exhaustKg:true,
  exhaustJetJ:true,outletPa:true,intervalMs:true,angleDeg:true,rpm:true,temperatureK:true,
  torqueNm:true,maxSpeed:true,torn:true,sheared:true,openingArea:true,
} satisfies Record<NumericField,true>

export interface FieldMesh extends MeshPart {
  readonly stressRatios?: Float32Array
}
export interface StudySample {
  readonly ms:number
  /** Time-varying control values, for example a bake's drive schedule. */
  readonly inputs?:Readonly<Record<string,number>>
  /** Solver description and actual discretization, independent of display tessellation. */
  readonly analysis?:string
  readonly resolution?:string
  readonly solveMs?:number
  readonly cached?:boolean
  /** Optional model-defined state next to the numeric readouts. */
  readonly phaseLabel?:string
  readonly angleDeg?:number
  readonly rpm?:number
  readonly torqueNm?:number
  readonly temperatureK?:number
  readonly pressureBar?:number
  readonly velocity?:number
  readonly maxSpeed?:number
  readonly stopN?:number
  readonly springN?:number
  readonly peakN?:number
  readonly loadN?:number
  readonly mm?:number
  readonly centerZ?:number
  readonly maxZ?:number
  readonly torn?:number
  readonly sheared?:number
  readonly openingArea?:number
  readonly peakStress?:number
  readonly yieldStress?:number
  readonly spark?:number
  readonly exhaustKg?:number
  readonly exhaustJetJ?:number
  readonly outletPa?:number
  readonly intervalMs?:number
  readonly probePa?:Float64Array
  readonly vectors?:readonly number[]
  readonly gas?:readonly number[]
  readonly poses?:readonly RigidPose[]
  readonly replacement?:FieldMesh
  // Keep visual section cuts and amplified displacement out of CAD exports.
  readonly physical?:()=>MeshPart
}

type NumericField={
  [K in keyof StudySample]-?:NonNullable<StudySample[K]> extends number ? K : never
}[keyof StudySample]

export interface StudyReadout {
  readonly field:NumericField
  readonly label:string
  readonly unit?:string
  readonly digits:0|1|2|3|4|5|6
  /** Display multiplier. The sample retains its original units. */
  readonly scale?:number
}

function checkedReadouts(readouts:readonly StudyReadout[]) {
  if (!Array.isArray(readouts)) throw new TypeError(BAD_READOUT)
  return Object.freeze(readouts.map((entry:StudyReadout)=>{
    if (!entry || !Object.hasOwn(numericFields,entry.field) || typeof entry.field!=="string" ||
        typeof entry.label!=="string" || !entry.label.trim() ||
        (entry.unit!==undefined && typeof entry.unit!=="string") ||
        !Number.isInteger(entry.digits) || entry.digits<MIN_DIGITS || entry.digits>MAX_DIGITS ||
        (entry.scale!==undefined && !Number.isFinite(entry.scale))) throw new RangeError(BAD_READOUT)
    const {field,label,digits,unit,scale}=entry
    return Object.freeze({field,label,digits,...(unit!==undefined && {unit}),...(scale!==undefined && {scale})})
  }))
}

export interface Study {
  readonly housing?: Housing
  readonly slide?:{readonly names:readonly string[], readonly axis:readonly number[]}
  readonly bodies?:readonly string[]
  readonly samples:readonly StudySample[]
  /** Optional spacing for motion sent to the viewer. Audio keeps every source sample. */
  readonly displayStride?:number
  readonly playbackScale?:number
  readonly audioWav?:string
  readonly audioHz?:number
  /** Describe the measured or estimated signal in the audio controls. */
  readonly audioLabel?:string
  /** Simulated seconds per second of baked PCM. Defaults to one. */
  readonly audioScale?:number
  readonly stalled?:boolean
  readonly live?:boolean
  readonly pressureScale?:number
  readonly speedScale?:number
}
// A live audio source consumes every integration step in a display interval.
// It returns mono PCM at its own sample rate, independently of the display.
export interface LiveAudio {
  readonly hz:number
  reset():void
  /** Copy filter memory and fractional sample timing between audio blocks. */
  fork?():LiveAudio
  begin(startMs:number, durationMs:number, rate:number):{
    push(sample:StudySample):void
    cover?(sample:StudySample):void
    finish():Float32Array
  }
}
/** An immutable, process-local solver snapshot. Its iterator yields the saved
 * sample first, then integrates independently with the model's live inputs.
 * Include retained native buffers when estimating storage. */
export interface LiveCheckpoint {
  readonly bytes:number
  restore():LiveStudy
}
export interface LiveStudy extends Omit<Study,"samples"|"audioHz"|"audioWav"> {
  readonly maxAdvanceMs?:number
  readonly frames:Iterator<StudySample>
  readonly audio?:LiveAudio
  checkpoint?():LiveCheckpoint
}

type PlaybackInputs=Controls & {readonly runMode:Input}
type ControlName<C extends PlaybackInputs>=Exclude<keyof C & string,typeof MODE_KEY>
type LiveResult=LiveStudy | Promise<LiveStudy>
type BakeProvider=()=>Study | Promise<Study>

export interface PlaybackOptions<C extends PlaybackInputs, L extends LiveResult=LiveResult, B extends BakeProvider=BakeProvider> {
  readonly kind?:StudyKind
  readonly readouts?:readonly StudyReadout[]
  /** Create a fresh stream. The viewer calls this only in Live mode. */
  live():L
  /** An explicit trace request may also call this directly in Live mode. */
  readonly bake:B
  readonly liveControls?:readonly ControlName<C>[]
  /** Geometry edits are also live inputs. */
  readonly liveGeometryControls?:readonly ControlName<C>[]
  readonly bakeControls?:readonly ControlName<C>[]
  readonly pinnedControls?:readonly ControlName<C>[]
}

/** Attach study providers to an engine without copying its reactive getters.
 * Solver state, live edits and checkpoint storage stay with their existing owners. */
export function definePlayback<
  D extends {readonly controls:PlaybackInputs, readonly settings:{readonly runMode:number}},
  L extends LiveResult, B extends BakeProvider,
>(design:D, options:PlaybackOptions<D["controls"],L,B>) {
  const {kind=StudyKind.Dynamic,live,bake,liveGeometryControls=[],bakeControls=[],pinnedControls=[]}=options
  if (design.controls.runMode!==runMode) throw new TypeError(BAD_MODE)
  if (typeof live!=="function" || typeof bake!=="function") throw new TypeError(BAD_PROVIDER)
  if (!Object.values(StudyKind).includes(kind)) throw new RangeError(BAD_KIND)
  const liveControls=new Set([...(options.liveControls ?? []),...liveGeometryControls])
  for (const name of [...liveControls,...bakeControls,...pinnedControls]) {
    if (name===MODE_KEY || !Object.hasOwn(design.controls,name)) throw new RangeError(BAD_CONTROL+name)
  }
  for (const name of bakeControls) if (liveControls.has(name)) throw new RangeError(CONFLICT+name)
  return Object.assign(design,{
    studyKind:kind,
    readouts:checkedReadouts(options.readouts ?? []),
    liveControls:Object.freeze([...liveControls]),
    liveGeometryControls:Object.freeze([...liveGeometryControls]),
    bakeControls:Object.freeze([...bakeControls]),
    pinnedControls:Object.freeze([...pinnedControls]),
    live:()=>design.settings.runMode===runModes.live ? live() : undefined,
    recording:bake,
  })
}

export function maximumSpeed(vectors:readonly number[]) {
  if (vectors.length%VECTOR || !vectors.every(Number.isFinite)) throw new RangeError(BAD_VECTORS)
  let speed=0
  for(let i=XYZ;i<vectors.length;i+=VECTOR)
    speed=Math.max(speed,Math.hypot(vectors[i],vectors[i+1],vectors[i+2]))
  return speed
}
