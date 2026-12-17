// Persistent model worker for the native viewport. One request per line,
// so dimensions can change without reloading the module or starting Node again.
import { createInterface } from "node:readline"
import { pathToFileURL } from "node:url"
import { coilMesh, direction } from "./src/CoilMesh.ts"
import { registry, type Plugin } from "./src/Plugins.ts"
import { builtins } from "./plugins/index.ts"
import type { Body, Controls, JointMap, Mechanism, RigidPose, MeshPart, Node3D, Parts, SampledTrace, Trace } from "./src/index.ts"

const MISSING_MODEL = "Export a default function returning createEngine(...)"
const MISSING_SLIDE = "Cannot locate the slide in the resolved assembly"
const BAD_PARAMETERS = "Expected an object of dimensions in millimetres"
const BAD_SAMPLE = "Select a sample in the current motion study"
const BAD_POSE = "Expected a finite rigid transform for each body"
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
  readonly controls: Controls
  readonly settings: Dimensions
  readonly joints: JointMap
  readonly hasPhysics: boolean
  readonly mechanism?: Mechanism
  readonly physics: { run(): Promise<Trace>; trace(): Promise<SampledTrace> }
  resolve(): { parts: Parts; bodies: Readonly<Record<string, Body>>; mass: number }
  set(values: Dimensions): void
  mesh(): MeshPart[]
}
type Request = {
  values?: Dimensions; solved?: boolean; reset?: boolean; timeline?: boolean
  tool?: string; part?: number; sample?: number
  pose?: readonly RigidPose[]
}

function applyPose(parts: MeshPart[], mechanism: Mechanism | undefined, poses: readonly RigidPose[]) {
  if (!mechanism || poses.length !== mechanism.description.bodies.length) throw new Error(BAD_POSE)
  for (const { translation, rotation } of poses) {
    if (translation.length !== XYZ || rotation.length !== QUATERNION ||
        ![...translation,...rotation].every(Number.isFinite) ||
        Math.abs(Math.hypot(...rotation)-1) > UNIT_TOLERANCE) throw new RangeError(BAD_POSE)
  }
  const { bodies, coils } = mechanism.description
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

async function solution(engine: ModelEngine, timeline = false) {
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
  const recording = timeline ? await engine.physics.trace() : undefined
  const state = recording ?? await engine.physics.run()
  const mm = state.position * TO_MM
  const axis = direction(bodies[guide].rotation, slide.axis)
  const offset = axis.map(v => v * mm)
  const names = Object.keys(parts).filter(name => moving.has(parts[name]))
  const samples = recording?.samples.map(s => ({
    ms: s.time * TO_MS, mm: s.position * TO_MM, velocity: s.velocity,
    stopN: s.stopForce, springN: s.springForce, peakN: s.peakReactionForce,
  }))
  return { names, axis, offset, mm, ms: state.duration * TO_MS, peakN: state.peakReactionForce, samples }
}

export function session(engine: ModelEngine, plugins: readonly Plugin[] = []) {
  const defaults = engine.settings
  const tools = registry([...builtins, ...plugins])
  let pose: Awaited<ReturnType<typeof solution>> | undefined
  return async ({ values = {}, reset, solved, tool, part, timeline, sample, pose: live }: Request, includeGeometry = true) => {
    if (tool !== undefined) {
      // Mesh snapshots are caller-owned. Apply the same world displacement as
      // the viewport. A headless job can request this pose directly without
      // first packing the entire scene for a display.
      const motion = solved === undefined ? pose : solved && engine.hasPhysics ? await solution(engine) : undefined
      let offset = motion?.offset
      if (sample !== undefined) {
        const frame = motion?.samples?.[sample]
        if (!Number.isSafeInteger(sample) || !motion || !frame) throw new RangeError(BAD_SAMPLE)
        offset = motion.axis.map(v => v * frame.mm)
      }
      const parts = engine.mesh()
      if (live) applyPose(parts, engine.mechanism, live)
      if (motion && offset) for (const solid of parts) {
        if (!motion.names.includes(solid.path[0])) continue
        for (const buffer of [solid.triangles, solid.edges]) {
          for (let i = 0; i < buffer.length; ++i) buffer[i] += offset[i % XYZ] / TO_MM
        }
      }
      return tools.execute(tool, { parts, settings: engine.settings }, part)
    }
    const previous = engine.settings
    if (!values || typeof values !== "object" || Array.isArray(values)) throw new Error(BAD_PARAMETERS)
    try {
      engine.set(reset ? { ...defaults, ...values } : values)
      const { mass } = engine.resolve()
      const motion = solved && engine.hasPhysics ? await solution(engine, timeline) : undefined
      const controls = Object.entries(engine.controls).map(([key, { min, max, unit, options }]) =>
        ({ key, min, max, unit, options, value: engine.settings[key] }))
      const parts = engine.mesh().map(({ path, color, mass, triangles, edges }) => ({
        path, color, grams: mass * TO_G,
        ...(includeGeometry ? { triangles: packed(triangles), edges: packed(edges) } : {}),
      }))
      pose = motion
      return { controls, parts, grams: mass * TO_G, hasPhysics: engine.hasPhysics, motion,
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
