// Persistent model worker for the native viewport. One request per line,
// so dimensions can change without reloading the module or starting Node again.
import { createInterface } from "node:readline"
import { pathToFileURL } from "node:url"
import { coilMesh, direction } from "./src/CoilMesh.ts"
import { registry, type Plugin } from "./src/Plugins.ts"
import { builtins } from "./plugins/index.ts"
import type { Body, Controls, JointMap, Mechanism, RigidPose, MeshPart, MotionSample, Node3D, Parts, SampledTrace, Trace } from "./src/index.ts"

import { maximumSpeed, runMode, runModes, type FieldMesh, type Study, type StudySample, type LiveStudy } from "./src/Recording.ts"
export type { Study } from "./src/Recording.ts"
const BAD_FIELD="Stress values must match the mesh vertices"
const BAD_LIVE="Advance an active live study by a finite, nonnegative duration"
const BAD_MODE="Select Live or Baked for the slide"
const RUN_MODE="runMode"
const MAX_DISPLAY_MS=1000/30
const MISSING_MODEL = "Export a default function returning createEngine(...)"
const MISSING_SLIDE = "Cannot locate the slide in the resolved assembly"
const BAD_PARAMETERS = "Expected an object of dimensions in millimetres"
const BAD_SAMPLE = "Select a sample in the current motion study"
const BAD_POSE = "Expected a finite rigid transform for each body"
const BAD_RECORDING = "Expected a motion recording with increasing finite times and a positive playback speed"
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
const MODEL_ARGUMENT = 2
const XYZ = 3
const DEFAULT_MODEL = new URL("./examples/enclosure.ts", import.meta.url)

type Dimensions = Readonly<Record<string, number>>
interface ModelEngine {
  readonly materialLabel?:string
  live?(): LiveStudy | undefined | Promise<LiveStudy | undefined>
  recording?(): Study | Promise<Study>
  readonly controls: Controls
  readonly settings: Dimensions
  readonly joints: JointMap
  readonly hasPhysics: boolean
  readonly mechanism?: Mechanism
  readonly physics: { run(): Promise<Trace>; trace(): Promise<SampledTrace>; frames(): Iterable<MotionSample> }
  resolve(): { parts: Parts; bodies: Readonly<Record<string, Body>>; mass: number }
  set(values: Dimensions): void
  mesh(): MeshPart[]
}
type Request = {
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

function packStudy(study: Study, parts: MeshPart[], geometry: boolean) {
  const { bodies, playbackScale = 1 } = study
  if (!study.samples.length || !Number.isFinite(playbackScale) || playbackScale<=0) throw new Error(BAD_RECORDING)
  if (bodies && (new Set(bodies).size!==bodies.length ||
      parts.some(part => !bodies.includes(part.path[0])))) throw new Error(BAD_POSE)
  const samples = study.samples.map((frame,i) => {
    if (i===0 ? frame.ms!==0 : frame.ms<=study.samples[i-1].ms) throw new Error(BAD_RECORDING)
    return packFrame(frame,bodies,parts,geometry)
  })
  const {live,stalled,pressureScale,speedScale,audioWav,audioHz}=study
  return {samples,bodies,playbackScale,live,stalled,pressureScale,speedScale,names:study.slide?.names ?? [],
    ...(study.slide && {axis:study.slide.axis}),
    ...(live && audioHz && {audioHz}),
    ...(geometry && audioWav && {audioWav})}
}

function packFrame({replacement,physical,...sample}:StudySample,bodies:Study["bodies"],parts:MeshPart[],geometry:boolean) {
  if (!Number.isFinite(sample.ms) || !Number.isFinite(sample.loadN ?? sample.pressureBar ?? sample.peakN)) throw new Error(BAD_RECORDING)
  if (bodies || sample.poses) validatePose(bodies ?? [],sample.poses ?? [])
  if (replacement) replacementIndex(parts,replacement)
  return {...sample, mm:sample.mm ?? (sample.maxZ ?? sample.centerZ ?? 0)*TO_MM,
    ...(sample.vectors && {maxSpeed:maximumSpeed(sample.vectors)}),
    ...(replacement && {replacement:packPart(replacement,geometry)})}
}

function beginLive({frames,audio,maxAdvanceMs=MAX_DISPLAY_MS,...options}:LiveStudy,parts:MeshPart[]) {
  if (!(maxAdvanceMs>0 && Number.isFinite(maxAdvanceMs))) throw new RangeError(BAD_LIVE)
  const first=frames.next()
  if (first.done || first.value.ms!==0) throw new Error(BAD_RECORDING)
  const samples=[first.value]
  const study={...options,samples,live:true,audioHz:audio?.hz}
  let targetMs=0,done=false
  function advance(ms:number,audioRate=0) {
    if (!(ms>=0 && Number.isFinite(ms) && audioRate>=0 && Number.isFinite(audioRate))) throw new RangeError(BAD_LIVE)
    // Bound work for costly deformable solves. Retain fractional steps,
    // never skip physics or invent time when the worker falls behind.
    const duration=Math.min(ms,maxAdvanceMs)
    const block=ms && audioRate && !done ? audio?.begin(targetMs,duration,audioRate) : undefined
    if (!block) audio?.reset()
    // The last solver step can lie just beyond the previous time target.
    // At slow speeds it can span several display frames. Emit it only once.
    const start=targetMs
    targetMs+=duration
    if (block && samples[0].ms>start && samples[0].ms<=targetMs) block.push(samples[0])
    while (!done && (!ms || samples[0].ms<targetMs)) {
      const next=frames.next()
      if (next.done) {done=true; break}
      if (!(Number.isFinite(next.value.ms) && next.value.ms>samples[0].ms)) throw new RangeError(BAD_RECORDING)
      samples[0]=next.value
      if (block && samples[0].ms<=targetMs) block.push(samples[0])
      if (!ms) {targetMs=samples[0].ms; break}
    }
    const sample=packFrame(samples[0],study.bodies,parts,true)
    return {sample:{...sample,...(block && {audioPCM:packed(block.finish())})},done}
  }
  return {study,advance}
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
  function* samples() {
    for (const state of engine.physics.frames()) yield slideSample(state)
  }
  return { slide: slideGuide(engine), frames: samples() }
}

async function solution(engine: ModelEngine, timeline = false) {
  const { names, axis } = slideGuide(engine)
  const recording = timeline ? await engine.physics.trace() : undefined
  const state = recording ?? await engine.physics.run()
  const mm = state.position * TO_MM
  const offset = axis.map(v => v * mm)
  const samples = recording?.samples.map(slideSample)
  return { names, axis, offset, mm, ms: state.duration * TO_MS, peakN: state.peakReactionForce, samples }
}

export function session(engine: ModelEngine, plugins: readonly Plugin[] = []) {
  const defaults = engine.settings
  // A custom slide can omit the playback control. Keep its mode local to
  // this viewport so the model never receives an unknown dimension.
  const implicitMode = engine.hasPhysics && !engine.live && !engine.recording && !Object.hasOwn(engine.controls, RUN_MODE)
  const inputs: Controls = implicitMode ? {runMode, ...engine.controls} : engine.controls
  let slideMode = runMode.value
  const tools = registry([...builtins, ...plugins])
  let pose: Awaited<ReturnType<typeof solution>> | undefined
  let study: Study | undefined
  let stream:ReturnType<typeof beginLive> | undefined
  return async ({ advanceMs, audioRate, values = {}, reset, solved, tool, part, timeline, sample, autoStudy, pose: live }: Request, includeGeometry = true) => {
    if (advanceMs!==undefined) {
      if (!stream) throw new RangeError(BAD_LIVE)
      return stream.advance(advanceMs,audioRate)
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
        const index = sample ?? (selected.samples[0].loadN === undefined ? 0 : selected.samples.length-1)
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
      const slideTimeline=engine.hasPhysics && (autoStudy || (solved && timeline))
      const liveStudy=slideTimeline && settings.runMode===runModes.live
        ? liveSlide(engine)
        : (solved || autoStudy) ? await engine.live?.() : undefined
      const active=liveStudy && beginLive(liveStudy,mesh)
      const recording = active?.study ?? (engine.recording && (solved || autoStudy) ? await engine.recording() : undefined)
      const slide = !recording && engine.hasPhysics && (solved || autoStudy) ? await solution(engine, slideTimeline) : undefined
      const controls = Object.entries(inputs).map(([key, { min, max, unit, options }]) =>
        ({ key, min, max, unit, options, value: settings[key] }))
      const motion = recording ? packStudy(recording,mesh,includeGeometry) : slide
      const parts = mesh.map(part=>packPart(part,includeGeometry))
      stream = active
      slideMode = mode
      pose = slide
      study = recording
      return { controls, parts, materialLabel:engine.materialLabel, grams: mass * TO_G, hasPhysics: engine.hasPhysics || (includeGeometry && !!engine.recording), motion,
        mechanism: engine.mechanism?.description, tools: tools.describe }
    } catch (error) {
      engine.set(previous)
      throw error
    }
  }
}

function send(result: unknown) {
  process.stdout.write(JSON.stringify(result) + NEWLINE)
}
function failure(error: unknown) {
  send({ error: error instanceof Error ? error.message : String(error) })
}
if (import.meta.main) {
  // Reserve stdout for the viewport even when a design logs progress.
  console.log = console.info = console.debug = console.error
  try {
    const file = process.argv[MODEL_ARGUMENT]
    const module = await import((file ? pathToFileURL(file) : DEFAULT_MODEL).href)
    if (typeof module.default !== "function") throw new Error(MISSING_MODEL)
    const update = session(await module.default(), module.plugins)
    for await (const line of createInterface({ input: process.stdin })) {
      try { send(await update(JSON.parse(line))) } catch (error) { failure(error) }
    }
  } catch (error) {
    failure(error)
    process.exitCode = 1
  }
}
