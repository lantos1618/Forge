import type { MeshPart } from "./Engine.ts"
import type { RigidPose } from "./Mechanism.ts"
import type { Vec3 } from "./Units.ts"
import { b, type Controls, type Housing, type Input } from "./ModelBuilders.ts"

// A timed trajectory and a static load axis have different playback rules.
export const StudyKind=Object.freeze({Dynamic:"dynamic",Equilibrium:"equilibrium"} as const)
export type StudyKind=typeof StudyKind[keyof typeof StudyKind]

/** Optional tools only. The viewer always owns transport and run mode. */
export const PlaybackControl=Object.freeze({
  Details:"details", Peak:"peak", Spark:"spark", Vectors:"vectors", Pressure:"pressure",
  Thermal:"thermal", Audio:"audio", Spectrum:"spectrum", Capture:"capture", Stress:"stress",
} as const)
export type PlaybackControl=typeof PlaybackControl[keyof typeof PlaybackControl]
const playbackTools=new Set<PlaybackControl>(Object.values(PlaybackControl))

export const PanelPlacement=Object.freeze({Sidebar:"sidebar",Left:"left",Right:"right"} as const)
export type PanelPlacement=typeof PanelPlacement[keyof typeof PanelPlacement]
const placements=new Set<PanelPlacement>(Object.values(PanelPlacement))
export const PlaybackWidget=Object.freeze({Gas:"gas",Motion:"motion",Stress:"stress",Slice:"slice"} as const)
export type PlaybackWidget=typeof PlaybackWidget[keyof typeof PlaybackWidget]
const widgets=new Set<PlaybackWidget>(Object.values(PlaybackWidget))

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
const BAD_UI="Expected a playback UI description with optional controls and panels"
const BAD_TOOLS="Expected a list of distinct PlaybackControl values"
const BAD_PANEL="A playback panel needs a title and at least one widget, input or readout"
const BAD_PLACEMENT="Expected a PanelPlacement value"
const BAD_WIDGET="Each PlaybackWidget can appear once, in a left or right panel"
const BAD_PANEL_INPUT="Panel inputs must name existing model inputs other than runMode, each used once"
const BAD_MODES="Expected a modal spectrum label and positive finite frequencies in ascending order"
const MIN_DIGITS=0, MAX_DIGITS=6
// Keep the runtime allowlist exhaustive as the sample type evolves.
const numericFields={
  ms:true,solveMs:true,pressureBar:true,velocity:true,stopN:true,springN:true,peakN:true,loadN:true,
  mm:true,centerZ:true,maxZ:true,peakStress:true,yieldStress:true,spark:true,exhaustKg:true,
  exhaustJetJ:true,outletPa:true,intervalMs:true,angleDeg:true,rpm:true,temperatureK:true,
  torqueNm:true,maxSpeed:true,torn:true,sheared:true,openingArea:true,peakPressure:true,meanReacted:true,
} satisfies Record<NumericField,true>

export interface FieldMesh extends MeshPart {
  readonly stressRatios?: Float32Array
}
/** An oriented uniform chamber in world coordinates. The base lies on
 * the piston face and the unit axis points toward the head. */
export interface StudyChamber {
  readonly baseM:Vec3
  readonly axis:Vec3
  readonly lengthM:number
  readonly radiusM:number
  readonly pressurePa:number
  readonly temperatureK:number
}

/** Uniform cell counts and display bounds in CAD coordinates. */
export interface StudyVolume {
  readonly shape:Vec3
  readonly lowerMM:Vec3
  readonly upperMM:Vec3
  readonly pressureMax:number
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
  /** Dimensionless pressure maximum and volume-averaged reaction progress. */
  readonly peakPressure?:number
  readonly meanReacted?:number
  /** Interleaved pressure and reacted fraction at each cell, X fastest, then Y and Z. */
  readonly volumeData?:Float32Array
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
  /** Simultaneous outlet gauge pressure traces, in audioSourcesM order. */
  readonly tailPa?:readonly Float64Array[]
  readonly tailM3s?:readonly Float64Array[]
  readonly vectors?:readonly number[]
  readonly gas?:readonly number[]
  /** Optional 3D placements for simultaneous fields. The first chamber
   * corresponds to the primary pressure trace in gas. */
  readonly chambers?:readonly StudyChamber[]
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
  return Object.freeze(Array.from(readouts,(entry:StudyReadout)=>{
    if (!entry || !Object.hasOwn(numericFields,entry.field) || typeof entry.field!=="string" ||
        typeof entry.label!=="string" || !entry.label.trim() ||
        (entry.unit!==undefined && typeof entry.unit!=="string") ||
        !Number.isInteger(entry.digits) || entry.digits<MIN_DIGITS || entry.digits>MAX_DIGITS ||
        (entry.scale!==undefined && !Number.isFinite(entry.scale))) throw new RangeError(BAD_READOUT)
    const {field,label,digits,unit,scale}=entry
    return Object.freeze({field,label,digits,...(unit!==undefined && {unit}),...(scale!==undefined && {scale})})
  }))
}

type ControlName<C extends Controls>=Exclude<keyof C & string,typeof MODE_KEY>
export interface PlaybackPanel<Key extends string=string> {
  readonly title:string
  /** Omit for a sidebar section. Left and Right float inside the viewport. */
  readonly placement?:PanelPlacement
  /** Move an existing mechanism widget into this side panel. */
  readonly widget?:PlaybackWidget
  /** Bind the existing model inputs so their units, ranges and edit rules stay intact. */
  readonly inputs?:readonly Key[]
  readonly readouts?:readonly StudyReadout[]
}

export interface PlaybackUI<Key extends string=string> {
  /** Omit to discover tools from the solver. An empty list requests only the transport. */
  readonly controls?:readonly PlaybackControl[]
  readonly panels?:readonly PlaybackPanel<Key>[]
}

export type PlaybackUIFor<C extends Controls>=PlaybackUI<ControlName<C>>
export function validatedPlaybackUI<C extends Controls>(model:C,ui:PlaybackUIFor<NoInfer<C>>):PlaybackUIFor<C> {
  if (!ui || typeof ui!=="object" || Array.isArray(ui)) throw new TypeError(BAD_UI)
  const {controls,panels}=ui
  if (controls!==undefined && (!Array.isArray(controls) || new Set(controls).size!==controls.length ||
      !Array.from(controls).every(tool=>playbackTools.has(tool)))) throw new RangeError(BAD_TOOLS)
  if (panels!==undefined && !Array.isArray(panels)) throw new TypeError(BAD_UI)
  const assigned=new Set<string>()
  const placed=new Set<PlaybackWidget>()
  const checked=panels && Array.from(panels,(panel:PlaybackPanel<ControlName<C>>)=>{
    if (!panel || typeof panel.title!=="string" || !panel.title.trim()) throw new RangeError(BAD_PANEL)
    const {placement,widget,inputs,readouts}=panel
    if (placement!==undefined && !placements.has(placement)) throw new RangeError(BAD_PLACEMENT)
    if (widget!==undefined) {
      if (!widgets.has(widget) || placed.has(widget) ||
          (placement!==PanelPlacement.Left && placement!==PanelPlacement.Right)) throw new RangeError(BAD_WIDGET)
      placed.add(widget)
    }
    if (inputs!==undefined && !Array.isArray(inputs)) throw new TypeError(BAD_PANEL_INPUT)
    for (const key of inputs ?? []) {
      if (typeof key!=="string" || key===MODE_KEY || !Object.hasOwn(model,key) || assigned.has(key))
        throw new RangeError(BAD_PANEL_INPUT)
      assigned.add(key)
    }
    if (widget===undefined && !inputs?.length && !readouts?.length) throw new RangeError(BAD_PANEL)
    return Object.freeze({title:panel.title.trim(),
      ...(placement!==undefined && {placement}),
      ...(widget!==undefined && {widget}),
      ...(inputs && {inputs:Object.freeze([...inputs])}),
      ...(readouts!==undefined && {readouts:checkedReadouts(readouts)})})
  })
  return Object.freeze({
    ...(controls && {controls:Object.freeze([...controls])}),
    ...(checked && {panels:Object.freeze(checked)}),
  })
}

/** Unforced natural frequencies. They carry no acoustic level or time axis. */
export interface ModalSpectrum {
  readonly label:string
  readonly frequenciesHz:readonly number[]
}

export function validatedModalSpectrum(value:ModalSpectrum):ModalSpectrum {
  if (!value || typeof value.label!=="string" || !value.label.trim() ||
      !Array.isArray(value.frequenciesHz) || !value.frequenciesHz.length) throw new RangeError(BAD_MODES)
  const frequenciesHz=Array.from(value.frequenciesHz)
  for (const [index,hz] of frequenciesHz.entries()) {
    if (!Number.isFinite(hz) || hz<=0 || (index && hz<frequenciesHz[index-1])) throw new RangeError(BAD_MODES)
  }
  return Object.freeze({label:value.label.trim(),frequenciesHz:Object.freeze(frequenciesHz)})
}

export interface Study {
  /** Fixed-cadence live output. The player requests exactly one interval at a time. */
  readonly outputIntervalMs?:number
  /** Adaptive live output. The desktop adjusts this first batch to fit a display tick.
   * This is simulated time in ms. The integrator still chooses its own substeps. */
  readonly initialBatchMs?:number
  /** For dimensionless studies the transport clock uses 1000 ms per time unit. */
  readonly dimensionless?:boolean
  readonly volume?:StudyVolume
  readonly housing?: Housing
  readonly modalSpectrum?:ModalSpectrum
  readonly slide?:{readonly names:readonly string[], readonly axis:readonly number[]}
  readonly bodies?:readonly string[]
  readonly samples:readonly StudySample[]
  /** Optional spacing for motion sent to the viewer. Audio keeps every source sample. */
  readonly displayStride?:number
  readonly playbackScale?:number
  readonly audioWav?:string
  /** Optional independent 1× render when audioWav was generated in slow motion. */
  readonly audioPhysicalWav?:string
  /** Short events benefit from contiguous playback at the original rate. */
  readonly audioTransient?:boolean
  /** Optional 1× filter decay after the recorded samples. Playback only. */
  readonly audioTailWav?:string
  readonly audioHz?:number
  readonly audioPhysicalHz?:number
  /** Describe the measured or estimated signal in the audio controls. */
  readonly audioLabel?:string
  /** World XYZ in metres of the pressure probe that supplied the audio. */
  readonly audioProbeM?:Vec3
  /** Independently propagated sources. Each WAV uses the physical clock. */
  readonly audioSourcesM?:readonly Vec3[]
  readonly audioSourcesWav?:readonly string[]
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
  /** Bytes retained by a checkpoint of the audio renderer, if known. */
  readonly bytes?:number
  reset():void
  /** Copy filter memory and fractional sample timing between audio blocks.
   * A forkable monitor also supplies independent physical-time playback. */
  fork?():LiveAudio
  begin(startMs:number, durationMs:number, rate:number):{
    push(sample:StudySample):void
    cover?(sample:StudySample):void
    finish():Float32Array
    /** Individual physical-time PCM channels, available after finish(). */
    sources?():readonly Float32Array[]
  }
}
/** An immutable, process-local solver snapshot. Its iterator yields the saved
 * sample first, then integrates independently with the model's live inputs.
 * Include retained native buffers when estimating storage. */
export interface LiveCheckpoint {
  readonly bytes:number
  restore():LiveStudy
}
export interface LiveStudy extends Omit<Study,"samples"|"audioHz"|"audioPhysicalHz"|"audioWav"|"audioPhysicalWav"|"audioTailWav"> {
  readonly maxAdvanceMs?:number
  readonly frames:Iterator<StudySample>
  /** Optional batching hint before draining frames. Stop on the first frame at
   * or after this absolute simulated time. Zero requests one integration step. */
  setTargetMs?(targetMs:number):void
  readonly audio?:LiveAudio
  checkpoint?():LiveCheckpoint
}

type PlaybackInputs=Controls & {readonly runMode:Input}
type LiveResult=LiveStudy | Promise<LiveStudy>
type BakeProvider=()=>Study | Promise<Study>

export interface PlaybackOptions<C extends PlaybackInputs, L extends LiveResult=LiveResult, B extends BakeProvider=BakeProvider> {
  readonly kind?:StudyKind
  readonly playbackUI?:PlaybackUIFor<C>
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
    ...(options.playbackUI!==undefined && {playbackUI:validatedPlaybackUI(design.controls,options.playbackUI)}),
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
