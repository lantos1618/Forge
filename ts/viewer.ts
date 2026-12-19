// Persistent model worker for the native viewport. One request per line,
// so dimensions can change without reloading the module or starting Node again.
import { createInterface } from "node:readline"
import { fileURLToPath, pathToFileURL } from "node:url"
import { isDeepStrictEqual as equal } from "node:util"
import { importPreview } from "./src/SourcePreview.ts"
import { LiveHistory, type PhysicalAudio } from "./src/LiveHistory.ts"
import { validatedHousing } from "./src/Housing.ts"
import type { MotionFrames } from "./src/Simulation.ts"
import { coilMesh, direction } from "./src/CoilMesh.ts"
import { registry, type Plugin } from "./src/Plugins.ts"
import { builtins } from "./plugins/index.ts"
import type { Body, Controls, JointMap, Mechanism, RigidPose, MeshPart, MotionSample, Node3D, Parts, SampledTrace, Trace } from "./src/index.ts"

import { StudyKind, maximumSpeed, runMode, runModes, validatedModalSpectrum, validatedPlaybackUI,
  type PlaybackUI, type FieldMesh, type Study, type StudySample,
  type StudyReadout, type LiveStudy } from "./src/StudyPlayback.ts"
export type { Study } from "./src/StudyPlayback.ts"
const BAD_FIELD="Stress values must match the mesh vertices"
const BAD_VOLUME="Expected positive XYZ cell counts, ordered bounds, a positive pressure scale and a pressure/fraction pair per cell"
const VOLUME_CHANNELS=2
const BAD_LIVE="Advance an active live study by a finite, nonnegative duration"
const BAD_CRANK="Drag a live crank with a finite target angle"
const BAD_RESUME="Choose a live checkpoint and change only inputs supported during the run."
const REBUILD="Incompatible with the current run. Save and press ⌘R to rebuild."
const BAD_MODE="Select Live or Baked for the slide"
const RUN_MODE="runMode"
const MAX_DISPLAY_MS=1000/30
const MAX_DISPLAY_FRAMES=7200
const PHYSICAL_RATE=1
const MISSING_MODEL = "Export a default function returning createEngine(...)"
const MISSING_SLIDE = "Cannot locate the slide in the resolved assembly"
const BAD_PARAMETERS = "Expected an object of dimensions in millimetres"
const BAD_SAMPLE = "Select a sample in the current motion study"
const BAD_POSE = "Expected a finite rigid transform for each body"
const BAD_RECORDING = "Expected a motion recording with increasing finite times and a positive playback speed"
const BAD_PROBE = "Expected three finite world coordinates in metres for audioProbeM"
const BAD_SOURCES="Expected a position and a matching signal for each exhaust microphone"
const BAD_CHAMBER = "Expected a primary gas trace and finite chambers with unit axes and positive dimensions"
const BAD_PART = "A recording may only replace a matching top-level solid"
const BAD_MOTION = "A live mechanism cannot also be a recorded motion study"
const QUATERNION = 4, UNIT_TOLERANCE = 1e-5
const FIXED = "fixed"
const SLIDE = "slide"
const ENCODING = "base64"
const NEWLINE = "\n"
const TO_MM = 1_000
const TO_G = 1_000
const TO_MS = 1_000
const GAS_COMPONENTS=4
const MODEL_ARGUMENT = 2
// Desktop sessions negotiate a length-prefixed response so a float field
// can contain any byte, including newlines. Other clients retain JSON lines.
const BINARY_FLAG="--binary-volumes"
const binaryDesktop=import.meta.main && process.argv[MODEL_ARGUMENT+1]===BINARY_FLAG
const payload=Symbol("live volume")
const wordBytes=Uint32Array.BYTES_PER_ELEMENT, headerBytes=2*wordBytes
const XYZ = 3
const DEFAULT_MODEL = new URL("./examples/02-enclosure.ts", import.meta.url)

type Dimensions = Readonly<Record<string, number>>
interface ModelEngine {
  readonly studyKind?:StudyKind
  readonly playbackUI?:PlaybackUI
  readonly readouts?:readonly StudyReadout[]
  readonly liveControls?:readonly string[]
  readonly liveGeometryControls?:readonly string[]
  readonly crankHandle?:{readonly bodies:readonly string[], readonly axis:readonly number[], readonly center:readonly number[]}
  grabCrank?(targetDeg:number|null,driveRpm?:number):void
  specification?():unknown
  readonly bakeControls?:readonly string[]
  readonly pinnedControls?:readonly string[]
  readonly materialLabel?:string
  live?(): LiveStudy | undefined | Promise<LiveStudy | undefined>
  recording?(): Study | Promise<Study>
  readonly controls: Controls
  readonly settings: Dimensions
  readonly joints: JointMap
  readonly hasPhysics: boolean
  readonly mechanism?: Mechanism
  readonly physics: { run(): Promise<Trace>; trace(): Promise<SampledTrace>; frames(): Iterable<MotionSample> & Partial<Pick<MotionFrames,"checkpoint">> }
  resolve(): { parts: Parts; bodies: Readonly<Record<string, Body>>; mass: number }
  set(values: Dimensions): void
  mesh(): MeshPart[]
}
type Request = {
  resumeFrom?:number
  crankDeg?:number|null
  crankRpm?:number
  advanceMs?:number; audioRate?:number; autoStudy?: boolean; values?: Dimensions; solved?: boolean; reset?: boolean; timeline?: boolean
  tool?: string; part?: number; sample?: number
  pose?: readonly RigidPose[]
}

function validatePose(bodies: readonly string[], poses: readonly RigidPose[]) {
  if (poses.length !== bodies.length) throw new Error(BAD_POSE)
  for (const { translation, rotation } of poses) {
    if (translation.length !== XYZ || rotation.length !== QUATERNION ||
        ![...translation,...rotation].every(Number.isFinite) ||
        Math.abs(Math.hypot(...rotation)-1) > UNIT_TOLERANCE) throw new RangeError(BAD_POSE)
  }
}

function applyPose(parts: MeshPart[], bodies: readonly string[], poses: readonly RigidPose[], mechanism?: Mechanism) {
  validatePose(bodies,poses)
  const coils = mechanism?.description.coils ?? []
  for (const [index,part] of parts.entries()) {
    const body = bodies.indexOf(part.path[0])
    if (body < 0) {
      // A spring changes pitch and can lift off its seat. Rebuild it between
      // the posed anchors instead of rigidly moving the design mesh.
      const coil = coils.find(c => c.name === part.path[0])
      if (!coil) throw new Error(BAD_POSE)
      parts[index] = coilMesh(coil, poses)
      continue
    }
    const { translation, rotation } = poses[body]
    for (const buffer of [part.triangles, part.edges]) {
      for (let i=0; i<buffer.length; i+=XYZ) {
        const v = direction(rotation,[buffer[i],buffer[i+1],buffer[i+2]])
        for (let j=0; j<XYZ; ++j) buffer[i+j] = translation[j]+v[j]
      }
    }
  }
}

function packed(array: Float32Array) {
  return Buffer.from(array.buffer, array.byteOffset, array.byteLength).toString(ENCODING)
}

// Keep solver times and absolute pressures together. This trace precedes
// display decimation and lets the viewer switch mics without another solve.
function pressurePoint({ms,gas}:StudySample) {
  if (gas?.length!==GAS_COMPONENTS) return []
  const pa=gas[GAS_COMPONENTS-1]
  if (!Number.isFinite(pa) || pa<0) throw new Error(BAD_RECORDING)
  return [ms,pa]
}

function packPart({ path, color, mass, triangles, edges, stressRatios }: FieldMesh, geometry: boolean) {
  if (stressRatios && (stressRatios.length*XYZ!==triangles.length || !stressRatios.every(Number.isFinite)))
    throw new RangeError(BAD_FIELD)
  return { path, color, grams: mass * TO_G,
    ...(geometry && stressRatios && {stressRatios:packed(stressRatios)}),
    ...(geometry ? { triangles: packed(triangles), edges: packed(edges) } : {}) }
}

function replacementIndex(parts: MeshPart[], replacement: MeshPart) {
  const index = parts.findIndex(part => part.path.length===1 && part.path[0]===replacement.path[0])
  if (index<0 || replacement.path.length!==1) throw new Error(BAD_PART)
  return index
}

// Keep the same array for playback and pose export. Only studies opting into
// display sampling are reduced. The waveform and dense recording API stay intact.
function displayStudy(study: Study): Study {
  const {samples,displayStride}=study
  if (displayStride===undefined) return study
  if (!Number.isSafeInteger(displayStride) || displayStride<1) throw new Error(BAD_RECORDING)
  const stride=Math.max(displayStride, Math.ceil(samples.length/MAX_DISPLAY_FRAMES))
  if (stride===1 || !samples.length) return study
  const peak=samples.reduce((best,sample)=>
    (sample.pressureBar ?? 0)>(best.pressureBar ?? 0) ? sample : best)
  return {...study, samples:samples.filter((s,i)=>
    i%stride===0 || i===samples.length-1 || s.spark || s===peak ||
    (s.inputs && !equal(s.inputs,samples[i-1]?.inputs)))}
}

// Validate user-supplied engines too. Keep the footer and panels distinct on
// the wire, but check their numeric fields together for every solver frame.
function playbackFor(model:ModelEngine) {
  const ui=validatedPlaybackUI(model.controls,model.playbackUI===undefined ? {} : model.playbackUI)
  const metrics=[...(model.readouts ?? []),...(ui.panels ?? []).flatMap(panel=>panel.readouts ?? [])]
  return {ui,metrics}
}

function packStudy(study:Study,parts:MeshPart[],geometry:boolean,model:ModelEngine,metrics:readonly StudyReadout[]) {
  const {studyKind:kind=StudyKind.Dynamic,readouts}=model
  const { bodies, playbackScale = 1, volume, dimensionless, outputIntervalMs } = study
  if (volume!==undefined) {
    const {shape,lowerMM,upperMM,pressureMax}=volume
    if (![shape,lowerMM,upperMM].every(v=>Array.isArray(v) && v.length===XYZ && [...v].every(Number.isFinite)) ||
        !shape.every(n=>Number.isSafeInteger(n) && n>0) || !lowerMM.every((x,i)=>x<upperMM[i]) ||
        !Number.isFinite(pressureMax) || pressureMax<=0) throw new RangeError(BAD_VOLUME)
  }
  if (!study.samples.length || !Number.isFinite(playbackScale) || playbackScale<=0) throw new Error(BAD_RECORDING)
  if (bodies && (new Set(bodies).size!==bodies.length ||
      parts.some(part => !bodies.includes(part.path[0])))) throw new Error(BAD_POSE)
  const samples = study.samples.map((frame,i) => {
    if (i===0 ? frame.ms!==0 : frame.ms<=study.samples[i-1].ms) throw new Error(BAD_RECORDING)
    return packFrame(frame,bodies,parts,geometry,metrics,volume)
  })
  const {live,stalled,pressureScale,speedScale,audioWav,audioPhysicalWav,audioHz,audioPhysicalHz,audioScale,audioLabel}=study
  const {audioTransient,audioTailWav,audioProbeM,audioSourcesM,audioSourcesWav}=study
  if (audioSourcesM && (!audioSourcesM.length || !audioSourcesM.every(p=>p.length===XYZ && p.every(Number.isFinite))
      || (!live && audioSourcesWav?.length!==audioSourcesM.length))) throw new RangeError(BAD_SOURCES)
  if (audioProbeM!==undefined && (!Array.isArray(audioProbeM) || audioProbeM.length!==XYZ ||
      ![...audioProbeM].every(Number.isFinite))) throw new RangeError(BAD_PROBE)
  if (audioScale!==undefined && !(Number.isFinite(audioScale) && audioScale>0)) throw new Error(BAD_RECORDING)
  return {kind,samples,bodies,playbackScale,live:!!live,stalled,pressureScale,speedScale,names:study.slide?.names ?? [],
    ...(live && outputIntervalMs!==undefined && {outputIntervalMs}),
    ...(live && study.initialBatchMs!==undefined && {initialBatchMs:study.initialBatchMs}),
    ...(volume && {volume}),...(dimensionless===true && {dimensionless}),
    ...(readouts?.length && {readouts}),
    ...(study.housing!==undefined && {housing:validatedHousing(study.housing)}),
    ...(study.modalSpectrum!==undefined && {modalSpectrum:validatedModalSpectrum(study.modalSpectrum)}),
    ...(study.slide && {axis:study.slide.axis}),
    ...(live && audioHz && {audioHz}),
    ...(live && audioPhysicalHz && {audioPhysicalHz}),
    ...(audioLabel && {audioLabel}),
    ...(audioProbeM && {audioProbeM}),
    ...(audioSourcesM && {audioSourcesM}),
    ...(geometry && audioSourcesWav && {audioSourcesWav}),
    ...(audioTransient===true && {audioTransient}),
    ...(geometry && audioWav && {audioWav,audioScale}),
    ...(geometry && !live && audioTailWav && {audioTailWav}),
    ...(geometry && audioPhysicalWav && {audioPhysicalWav})}
}

function validateMetrics(sample:StudySample,readouts:readonly StudyReadout[]=[]) {
  const primary=sample.loadN ?? sample.pressureBar ?? sample.peakN
  let measured=primary!==undefined
  if (sample.phaseLabel!==undefined && typeof sample.phaseLabel!=="string") throw new Error(BAD_RECORDING)
  if (!Number.isFinite(sample.ms) || (measured && !Number.isFinite(primary))) throw new Error(BAD_RECORDING)
  for (const {field,scale=1} of readouts) {
    const value=sample[field]
    if (value===undefined) continue
    if (!Number.isFinite(value) || !Number.isFinite(value*scale)) throw new Error(BAD_RECORDING)
    measured=true
  }
  if (!measured) throw new Error(BAD_RECORDING)
}

function packFrame({probePa,tailPa,tailM3s,replacement,physical,volumeData,...sample}:StudySample,bodies:Study["bodies"],parts:MeshPart[],
                   geometry:boolean,readouts?:readonly StudyReadout[],volume?:Study["volume"],binary=false) {
  validateMetrics(sample,readouts)
  if (volume || volumeData!==undefined) {
    if (!volume || !(volumeData instanceof Float32Array) ||
        volumeData.length!==volume.shape.reduce((n,extent)=>n*extent,VOLUME_CHANNELS)) throw new RangeError(BAD_VOLUME)
    for (let i=0;i<volumeData.length;i+=VOLUME_CHANNELS)
      if (!Number.isFinite(volumeData[i]) || volumeData[i]<0 || (volumeData[i]===0 && volumeData[i+1]!==0) ||
          !(volumeData[i+1]>=0 && volumeData[i+1]<=1))
        throw new RangeError(BAD_VOLUME)
  }
  if (sample.chambers!==undefined) {
    if (!Array.isArray(sample.chambers) || !sample.chambers.length || sample.gas?.length!==GAS_COMPONENTS)
      throw new RangeError(BAD_CHAMBER)
    for (const {baseM,axis,lengthM,radiusM,pressurePa,temperatureK} of sample.chambers) {
      if (baseM.length!==XYZ || axis.length!==XYZ ||
          ![...baseM,...axis,lengthM,radiusM,pressurePa,temperatureK].every(Number.isFinite) ||
          Math.abs(Math.hypot(...axis)-1)>UNIT_TOLERANCE || lengthM<=0 || radiusM<=0 || pressurePa<0 || temperatureK<=0)
        throw new RangeError(BAD_CHAMBER)
    }
  }
  if (bodies || sample.poses) validatePose(bodies ?? [],sample.poses ?? [])
  if (replacement) replacementIndex(parts,replacement)
  return {...sample, mm:sample.mm ?? (sample.maxZ ?? sample.centerZ ?? 0)*TO_MM,
    ...(geometry && volumeData && !binary && {volumeData:packed(volumeData)}),
    ...(sample.vectors && {maxSpeed:maximumSpeed(sample.vectors)}),
    ...(replacement && {replacement:packPart(replacement,geometry)})}
}

function beginLive(live:LiveStudy,parts:MeshPart[],initialMs=0,initialTarget=initialMs,saved?:PhysicalAudio) {
  const {frames,audio,checkpoint,setTargetMs,maxAdvanceMs=MAX_DISPLAY_MS,...options}=live
  if (!(maxAdvanceMs>0 && Number.isFinite(maxAdvanceMs))) throw new RangeError(BAD_LIVE)
  const interval=options.outputIntervalMs
  if (interval!==undefined && !(interval>0 && interval<=maxAdvanceMs)) throw new RangeError(BAD_LIVE)
  const batch=options.initialBatchMs
  if (batch!==undefined && (interval!==undefined || !(batch>0 && batch<=maxAdvanceMs))) throw new RangeError(BAD_LIVE)
  const first=frames.next()
  if (first.done || first.value.ms!==initialMs) throw new Error(BAD_RECORDING)
  const samples=[first.value]
  // Monitors share solver steps, never fractional samples, filter memory
  // or the random stream. A branch leaves the saved monitor untouched.
  const physical=(saved?.monitor ?? audio)?.fork?.()
  let originMs=saved?.originMs ?? initialTarget, frameCount=saved?.frames ?? 0
  const study={...options,samples,live:true,audioHz:audio?.hz,audioPhysicalHz:physical?.hz}
  let targetMs=initialTarget,done=false
  function advance(ms:number,audioRate=0,readouts?:readonly StudyReadout[],includeGeometry=true) {
    if (!(ms>=0 && Number.isFinite(ms) && audioRate>=0 && Number.isFinite(audioRate))) throw new RangeError(BAD_LIVE)
    // Bound work for costly deformable solves. Retain fractional steps,
    // never skip physics or invent time when the worker falls behind.
    const duration=Math.min(ms,maxAdvanceMs)
    // A capped solve still occupies the entire wall-clock request. Spread
    // the solved interval over that time so the device receives a full block.
    const rate=ms>duration ? audioRate*(duration/ms) : audioRate
    const block=ms && audioRate && !done ? audio?.begin(targetMs,duration,rate) : undefined
    const direct=block && physical?.begin(targetMs,duration,PHYSICAL_RATE)
    const chamberTrace=block && samples[0].gas ? pressurePoint(samples[0]) : undefined
    if (!block) audio?.reset()
    // The last solver step can lie just beyond the previous time target.
    // At slow speeds it can span several display frames. Emit it only once.
    const start=targetMs
    targetMs+=duration
    function emit(sample:StudySample) {
      block?.push(sample)
      direct?.push(sample)
    }
    if (block && samples[0].ms>start && samples[0].ms<=targetMs) emit(samples[0])
    const started=performance.now()
    const previousMs=samples[0].ms
    let steps=0
    // A batch solver may keep coupled state on its device until this request
    // ends. The iterator still emits every step to both microphone clocks.
    if (!done && (!ms || previousMs<targetMs)) setTargetMs?.call(live,ms ? targetMs : 0)
    while (!done && (!ms || samples[0].ms<targetMs)) {
      const next=frames.next()
      if (next.done) {done=true; break}
      if (!(Number.isFinite(next.value.ms) && next.value.ms>samples[0].ms)) throw new RangeError(BAD_RECORDING)
      samples[0]=next.value
      chamberTrace?.push(...pressurePoint(next.value))
      ++steps
      if (block && samples[0].ms<=targetMs) emit(samples[0])
      if (!ms) {targetMs=samples[0].ms; break}
    }
    const solveMs=performance.now()-started
    // Pressure traces span a crank interval, including the fraction that
    // belongs to this block when the next crank point lies past its end.
    if (samples[0].ms>targetMs) {
      block?.cover?.(samples[0])
      direct?.cover?.(samples[0])
    }
    // At slow playback multiple ticks can share a frame. The desktop
    // already owns that exact volume until the next accepted step.
    const binary=binaryDesktop && includeGeometry && !!study.volume
    const sample=packFrame(samples[0],study.bodies,parts,includeGeometry,readouts,study.volume,binary)
    // PCM covers the requested interval even when several audio blocks share
    // one solver pose. Store the actual bounded interval for timed replay.
    const sound=block && {audioPCM:packed(block.finish()),audioStartMs:start,audioEndMs:targetMs,chamberTrace}
    // Many slow frames can fit inside one physical PCM sample. Tag that
    // sample on its own time grid even when the current tick yields no PCM.
    let original
    if (direct && physical) {
      const pcm=direct.finish()
      const sources=direct.sources?.()
      if (sources && (sources.length!==options.audioSourcesM?.length || sources.some(p=>p.length!==pcm.length)))
        throw new RangeError(BAD_SOURCES)
      original={audioPhysicalPCM:packed(pcm),audioPhysicalStartMs:originMs+frameCount*TO_MS/physical.hz,
        ...(sources && {audioSourcesPCM:sources.map(signal=>packed(signal))})}
      frameCount+=pcm.length
    } else {
      physical?.reset()
      originMs=targetMs
      frameCount=0
    }
    return {sample:{...sample,...sound,...original},done,steps,solveMs,advancedMs:samples[0].ms-previousMs,
      ...(binary && steps>0 && {[payload]:samples[0].volumeData})}
  }
  // A display request may end between solver steps. Save both clocks so
  // repeating the same input intervals produces the same subsequent samples.
  const save=checkpoint && (()=>{
    const monitor=physical?.fork?.()
    return {state:checkpoint.call(live),ms:samples[0].ms,targetMs,
      physical:monitor && {monitor,originMs,frames:frameCount}}
  })
  return {study,advance,save}
}

function slideGuide(engine: ModelEngine) {
  const { parts, bodies } = engine.resolve()
  const links = Object.values(engine.joints)
  const slide = links.find(link => link.kind === SLIDE)
  const guide = Object.keys(parts).find(name => parts[name] === slide?.a)
  if (!slide || guide === undefined) throw new Error(MISSING_SLIDE)
  const moving = new Set<Node3D>([slide.b])
  for (const part of moving) {
    for (const link of links) {
      if (link.kind !== FIXED) continue
      if (part === link.a) moving.add(link.b)
      if (part === link.b) moving.add(link.a)
    }
  }
  const axis = direction(bodies[guide].rotation, slide.axis)
  const names = Object.keys(parts).filter(name => moving.has(parts[name]))
  return { names, axis }
}

function slideSample(s: MotionSample) {
  return {
    ms: s.time * TO_MS, mm: s.position * TO_MM, velocity: s.velocity,
    stopN: s.stopForce, springN: s.springForce, peakN: s.peakReactionForce,
  }
}

function liveSlide(engine: ModelEngine): LiveStudy {
  const slide=slideGuide(engine)
  function adapt(source:ReturnType<ModelEngine["physics"]["frames"]>):LiveStudy {
    function* samples() {
      for (const state of source) yield slideSample(state)
    }
    const checkpoint=source.checkpoint && (()=>{
      const saved=source.checkpoint!()
      return {bytes:saved.bytes,restore:()=>adapt(saved.restore())}
    })
    return {slide,frames:samples(),checkpoint}
  }
  return adapt(engine.physics.frames())
}

async function solution(engine: ModelEngine, timeline = false) {
  const { names, axis } = slideGuide(engine)
  const recording = timeline ? await engine.physics.trace() : undefined
  const state = recording ?? await engine.physics.run()
  const mm = state.position * TO_MM
  const offset = axis.map(v => v * mm)
  const samples = recording?.samples.map(slideSample)
  return { kind:StudyKind.Dynamic,names, axis, offset, mm, ms: state.duration * TO_MS, peakN: state.peakReactionForce, samples }
}

export function session(engine: ModelEngine, plugins: readonly Plugin[] = []) {
  let defaults = engine.settings
  let playback=playbackFor(engine)
  // A custom slide can omit the playback control. Keep its mode local to
  // this viewport so the model never receives an unknown dimension.
  const implicitMode = engine.hasPhysics && !engine.live && !engine.recording && !Object.hasOwn(engine.controls, RUN_MODE)
  let inputs: Controls = implicitMode ? {runMode, ...engine.controls} : engine.controls
  const liveKeys=new Set(engine.liveControls ?? [])
  const bakeKeys=new Set(engine.bakeControls ?? [])
  const pinnedKeys=new Set(engine.pinnedControls ?? [])
  function controlsFor(settings: Dimensions) {
    return Object.entries(inputs).map(([key, {min,max,unit,options}]) =>
      ({key,min,max,unit,options,value:settings[key],...(liveKeys.has(key) && {live:true}),
        ...(bakeKeys.size && {defaultValue:defaults[key]}),...(bakeKeys.has(key) && {bake:true}),
        ...(pinnedKeys.has(key) && {pinned:true})}))
  }
  let slideMode = runMode.value
  let tools = registry([...builtins, ...plugins])
  let pose: Awaited<ReturnType<typeof solution>> | undefined
  let study: Study | undefined
  let stream:ReturnType<typeof beginLive> | undefined
  const history=new LiveHistory()
  // The iterator owns the integrator, gas field and audio history. Its input
  // object stays alive when the editor replaces the CAD factory.
  let owner=engine
  function geometry(model:ModelEngine, includeGeometry:boolean) {
    return {parts:model.mesh().map(part=>packPart(part,includeGeometry)), grams:model.resolve().mass*TO_G}
  }
  function livePatch(settings:Dimensions) {
    return Object.fromEntries([...liveKeys].map(key=>[key,settings[key]]))
  }
  function saveFrame(active:typeof stream) {
    if (!active?.save) return
    return history.save({...active.save(),inputs:livePatch(owner.settings)})
  }

  // Reconstruct into a separate iterator before discarding any future.
  // Restoring the old inputs first matters when the next edit resizes a bore
  // or changes the force applied by an ongoing drive.
  function restore(id:number,next:Dimensions,parts:MeshPart[]) {
    const saved=history.get(id), previous=owner.settings
    try {
      owner.set(saved.inputs)
      const restored=beginLive(saved.state.restore(),parts,saved.ms,saved.targetMs,saved.physical)
      if (!restored.save) throw new Error(BAD_RESUME)
      owner.set(livePatch(next))
      owner.grabCrank?.(null)
      history.truncate(id)
      study=restored.study
      stream=restored
    } catch (error) {
      owner.set(previous)
      throw error
    }
  }

  function branch(id:number,values:Dimensions,includeGeometry:boolean) {
    if (!stream?.save || !values || Array.isArray(values) || typeof values!=="object" ||
        Object.keys(values).some(key=>!liveKeys.has(key))) throw new RangeError(BAD_RESUME)
    const saved=history.get(id),previous=engine.settings
    try {
      engine.set({...saved.inputs,...values})
      const next=engine.settings
      const reshape=engine.liveGeometryControls?.some(key=>previous[key]!==next[key])
      const mesh=reshape ? geometry(engine,includeGeometry) : undefined
      const controls=controlsFor(implicitMode ? {...next,runMode:slideMode} : next)
      restore(id,next,engine.mesh())
      return {liveEdit:true,restored:id,controls,...(mesh && {geometry:mesh})}
    } catch (error) {
      engine.set(previous)
      throw error
    }
  }

  async function preview(candidate:ModelEngine, extensions:readonly Plugin[] = [], resumeFrom?:number) {
    const prior=engine.settings, nextDefaults=candidate.settings
    if (candidate===engine || candidate===owner) throw new Error(REBUILD)
    const nextPlayback=playbackFor(candidate)
    const nextTools=registry([...builtins,...extensions])
    // Typing a comment or reformatting source must not discard a trajectory.
    const restored=resumeFrom!==undefined && [...liveKeys].some(key=>defaults[key]!==nextDefaults[key])
      ? resumeFrom : undefined
    const base=restored===undefined ? prior : {...prior,...history.get(restored).inputs}
    // Retain slider overrides unless the corresponding source default changed.
    const retained=Object.fromEntries(Object.keys(nextDefaults).filter(key=>
      Object.hasOwn(base,key) && defaults[key]===nextDefaults[key]).map(key=>[key,base[key]]))
    candidate.set(retained)
    const next=candidate.settings
    const changed=Object.keys(next).filter(key=>next[key]!==prior[key])
    // Static equilibrium has no trajectory to migrate. Re-solve the draft
    // before swapping it in, even when its mesh connectivity has changed.
    if (engine.studyKind!==candidate.studyKind) throw new Error(REBUILD)
    const equilibrium=stream && engine.studyKind===StudyKind.Equilibrium && next.runMode===runModes.live
    const active=!equilibrium && !!(study || pose || engine.mechanism)
    if (active) {
      if (candidate.hasPhysics!==engine.hasPhysics || !!candidate.recording!==!!engine.recording ||
          !!candidate.live!==!!engine.live || !equal(Object.keys(engine.controls),Object.keys(candidate.controls)) ||
          !equal(engine.liveControls,candidate.liveControls) ||
          !equal(engine.liveGeometryControls,candidate.liveGeometryControls) ||
          !equal(engine.bakeControls,candidate.bakeControls) ||
          !equal(engine.crankHandle,candidate.crankHandle) ||
          !equal(engine.mechanism?.description,candidate.mechanism?.description) ||
          changed.some(key=>!(stream && liveKeys.has(key)) && !bakeKeys.has(key))) throw new Error(REBUILD)
      // Compare the physical specification at identical controls. A changed
      // bore can be remapped, a new crank linkage cannot inherit old poses.
      candidate.set(prior)
      if (!equal(owner.specification?.(),candidate.specification?.())) throw new Error(REBUILD)
      const old=engine.mesh(), proposed=candidate.mesh()
      if (old.length!==proposed.length || old.some((part,i)=>{
        const other=proposed[i]
        if (!equal(part.path,other.path)) return true
        return !owner.specification && (part.mass!==other.mass || !equal(part.triangles,other.triangles))
      })) throw new Error(REBUILD)
      candidate.set(next)
    } else if (candidate.hasPhysics!==engine.hasPhysics || !!candidate.recording!==!!engine.recording ||
               !!candidate.mechanism!==!!engine.mechanism) throw new Error(REBUILD)
    // Validate all potentially throwing CAD/plugin work before touching the
    // current solver. Failed drafts never replace the working factory.
    const parts=candidate.mesh()
    const mesh={parts:parts.map(part=>packPart(part,true)),grams:candidate.resolve().mass*TO_G}
    const nextInputs=implicitMode ? {runMode,...candidate.controls} : candidate.controls
    const settings=implicitMode ? {...next,runMode:slideMode} : next
    const materialLabel=candidate.materialLabel
    const newStudy=equilibrium ? await candidate.live?.() : undefined
    if (equilibrium && !newStudy) throw new Error(REBUILD)
    const replacement=newStudy && beginLive(newStudy,parts)
    const motion=replacement && packStudy(replacement.study,parts,true,candidate,nextPlayback.metrics)
    // Panel and footer edits preserve the active iterator and its timeline.
    const readouts=!motion && !equal(candidate.readouts,engine.readouts) ? candidate.readouts ?? [] : undefined
    if (!motion && !equal(nextPlayback.metrics,playback.metrics))
      for (const sample of study?.samples ?? pose?.samples ?? []) validateMetrics(sample,nextPlayback.metrics)
    if (restored!==undefined) restore(restored,next,parts)
    else if (stream && liveKeys.size) owner.set(livePatch(next))
    engine=candidate
    playback=nextPlayback
    if (replacement) {
      stream=replacement
      study=replacement.study
      owner=candidate
    }
    defaults=nextDefaults
    inputs=nextInputs
    tools=nextTools
    return {liveEdit:true,restored, geometry:mesh, controls:controlsFor(settings), tools:tools.describe,
      materialLabel,motion,readouts,playbackUI:playback.ui}
  }
  const update=async ({ resumeFrom, advanceMs, audioRate, crankDeg, crankRpm, values = {}, reset, solved, tool, part, timeline, sample, autoStudy, pose: live }: Request, includeGeometry = true) => {
    if (resumeFrom!==undefined) {
      if (reset || advanceMs!==undefined || tool!==undefined) throw new RangeError(BAD_RESUME)
      return branch(resumeFrom,values,includeGeometry)
    }
    if (advanceMs!==undefined) {
      if (!stream || engine.studyKind===StudyKind.Equilibrium) throw new RangeError(BAD_LIVE)
      if (crankRpm!==undefined && (crankDeg==null || !Number.isFinite(crankRpm))) throw new RangeError(BAD_CRANK)
      if (crankDeg!==undefined) {
        if (crankDeg!==null && (!owner.grabCrank || !Number.isFinite(crankDeg))) throw new RangeError(BAD_CRANK)
        owner.grabCrank?.(crankDeg,crankRpm)
      }
      const result=stream.advance(advanceMs,audioRate,playback.metrics,includeGeometry)
      return {...result,checkpoint:result.steps && !result.done ? saveFrame(stream) : undefined}
    }
    if (tool !== undefined) {
      // Mesh snapshots are caller-owned. Apply the same world displacement as
      // the viewport. A headless job can request this pose directly without
      // first packing the entire scene for a display.
      const parts = engine.mesh()
      let selected = solved === false ? undefined : study
      if (solved && !selected && engine.recording) {
        const initial = await engine.live?.()
        selected = initial ? beginLive(initial,parts).study : await engine.recording()
      }
      const motion = solved === undefined ? pose : solved && !selected && engine.hasPhysics ? await solution(engine) : undefined
      let offset = motion?.offset
      if (sample !== undefined && !selected) {
        const frame = motion?.samples?.[sample]
        if (!Number.isSafeInteger(sample) || !motion || !frame) throw new RangeError(BAD_SAMPLE)
        offset = motion.axis.map(v => v * frame.mm)
      }
      if (selected) {
        const index = sample ?? (engine.studyKind===StudyKind.Equilibrium ? selected.samples.length-1 : 0)
        const frame = selected.samples[index]
        if (!Number.isSafeInteger(index) || !frame) throw new RangeError(BAD_SAMPLE)
        const distance = frame.mm
        if (selected.slide && distance !== undefined) offset = selected.slide.axis.map(v => v * distance)
        if (frame.replacement) {
          const mesh = frame.physical?.() ?? frame.replacement
          parts[replacementIndex(parts,mesh)] = {...mesh,path:[...mesh.path],
            triangles:mesh.triangles.slice(),edges:mesh.edges.slice()}
        }
        if (frame.poses) applyPose(parts,selected.bodies ?? [],frame.poses)
      }
      if (live) {
        if (!engine.mechanism || selected) throw new Error(BAD_POSE)
        applyPose(parts,engine.mechanism.description.bodies,live,engine.mechanism)
      }
      const guide = motion ?? selected?.slide
      if (guide && offset) for (const solid of parts) {
        if (!guide.names.includes(solid.path[0])) continue
        for (const buffer of [solid.triangles, solid.edges]) {
          for (let i = 0; i < buffer.length; ++i) buffer[i] += offset[i % XYZ] / TO_MM
        }
      }
      return tools.execute(tool, { parts, settings: engine.settings }, part)
    }
    const previous = engine.settings
    if (!values || typeof values !== "object" || Array.isArray(values)) throw new Error(BAD_PARAMETERS)
    try {
      // A running study may opt into edits it reads on its next integration
      // step. Preserve the iterator, timeline and audio history for those edits.
      const keys=Object.keys(values)
      if (stream && timeline && solved && !reset && keys.length &&
          keys.every(key=>liveKeys.has(key) || (Object.hasOwn(previous,key) && previous[key]===values[key]))) {
        engine.set(values)
        const reshape=engine.liveGeometryControls?.some(key=>previous[key]!==engine.settings[key])
        const mesh=reshape ? geometry(engine,includeGeometry) : undefined
        if (owner!==engine) owner.set(livePatch(engine.settings))
        return {liveEdit:true,controls:controlsFor(engine.settings),...(mesh && {geometry:mesh})}
      }
      let mode = reset ? runMode.value : slideMode
      if (implicitMode && Object.hasOwn(values, RUN_MODE)) {
        const {runMode: selected, ...dimensions} = values
        if (selected !== runModes.live && selected !== runModes.baked) throw new RangeError(BAD_MODE)
        mode = selected
        values = dimensions
      }
      engine.set(reset ? { ...defaults, ...values } : values)
      const settings: Dimensions = implicitMode ? {...engine.settings, runMode: mode} : engine.settings
      const { mass } = engine.resolve()
      if (engine.recording && engine.mechanism) throw new Error(BAD_MOTION)
      const mesh = engine.mesh()
      // An explicit headless solve still returns the final slide pose. Only
      // the interactive timeline follows the selected run mode.
      const automatic=autoStudy && !(bakeKeys.size && settings.runMode===runModes.baked)
      const requestStudy=solved || automatic
      const slideTimeline=engine.hasPhysics && (automatic || (solved && timeline))
      const liveStudy=slideTimeline && settings.runMode===runModes.live
        ? liveSlide(engine)
        : requestStudy ? await engine.live?.() : undefined
      const active=liveStudy && beginLive(liveStudy,mesh)
      const bake = !active && engine.recording && requestStudy ? await engine.recording() : undefined
      const recording = active?.study ?? (bake && displayStudy(bake))
      const slide = !recording && engine.hasPhysics && requestStudy ? await solution(engine, slideTimeline) : undefined
      if (slide?.samples && playback.metrics.length)
        for (const sample of slide.samples) validateMetrics(sample,playback.metrics)
      const controls = controlsFor(settings)
      const motion = recording ? {
        ...packStudy(recording,mesh,includeGeometry,engine,playback.metrics),
        ...(includeGeometry && bake?.audioWav && bake.samples[0].gas && {
          chamberTrace:bake.samples.flatMap(pressurePoint),
        }),
      } : slide
      const parts = mesh.map(part=>packPart(part,includeGeometry))
      history.clear()
      stream = active
      owner = engine
      slideMode = mode
      pose = slide
      study = recording
      const checkpoint=saveFrame(active)
      return { controls, parts, playbackUI:playback.ui, materialLabel:engine.materialLabel, grams: mass * TO_G, hasPhysics: engine.hasPhysics || (includeGeometry && !!engine.recording), motion,
        checkpoint,
        crankHandle:active && engine.crankHandle, mechanism: engine.mechanism?.description, tools: tools.describe }
    } catch (error) {
      engine.set(previous)
      throw error
    }
  }
  return Object.assign(update,{preview})
}

function send(result: unknown) {
  const text=JSON.stringify(result)
  if (!binaryDesktop) {
    process.stdout.write(text + NEWLINE)
    return
  }
  const field=(result as {[payload]?:Float32Array})[payload]
  const bytes=Buffer.byteLength(text)
  const packet=Buffer.allocUnsafe(headerBytes+bytes)
  packet.writeUInt32LE(bytes,0)
  packet.writeUInt32LE(field?.byteLength ?? 0,wordBytes)
  packet.write(text,headerBytes)
  process.stdout.write(packet)
  if (field) process.stdout.write(Buffer.from(field.buffer,field.byteOffset,field.byteLength))
}
function failure(error: unknown) {
  send({ error: error instanceof Error ? error.message : String(error) })
}
if (import.meta.main) {
  // Reserve stdout for the viewport even when a design logs progress.
  console.log = console.info = console.debug = console.error
  const url=process.argv[MODEL_ARGUMENT] ? pathToFileURL(process.argv[MODEL_ARGUMENT]) : DEFAULT_MODEL
  let update:ReturnType<typeof session>|undefined
  // Keep reading even if the model on disk is broken. The first successful
  // editor draft can start the session without a process or window reload.
  for await (const line of createInterface({ input: process.stdin })) {
    try {
      const request=JSON.parse(line)
      if (update && request.source===undefined) {
        send(await update(request))
        continue
      }
      const module=request.source===undefined ? await import(url.href)
        : await importPreview(fileURLToPath(url),request.sourcePath,request.source)
      if (typeof module.default!=="function") throw new Error(MISSING_MODEL)
      const candidate=await module.default()
      if (update) send(await update.preview(candidate,module.plugins,request.resumeFrom))
      else {
        const initial=session(candidate,module.plugins)
        const scene=await initial(request.source===undefined ? request : {autoStudy:true})
        send(scene)
        update=initial
      }
    } catch (error) { failure(error) }
  }
}
