import { parentPort, workerData } from "node:worker_threads"
import type { createEngine } from "./src/index.ts"
import { runMechanism } from "./src/AgentMechanism.ts"
import { session } from "./viewer.ts"

const OP = {
  describe: "describe", schema: "schema", resolve: "resolve", physics: "physics",
  trace: "trace", mechanism: "mechanism", stress: "stress", mesh: "mesh", tool: "tool",
} as const
const BAD_MODEL = "Export a default function returning createEngine(...)"
const BAD_ID = "Expected a string or safe integer id"
const BAD_OP = "Unknown operation. Use describe to list supported operations"
const BAD_INPUT = "Expected values to be an object of dimensions in millimetres"
const BAD_STUDY = "Expected study to name a registered stress study"
const BAD_TOOL = "Expected a tool id and optional nonnegative part index"
const BAD_POSE = "Expected solved to be a boolean"
const BAD_SCENE = "Model did not return a scene"
const BAD_LENGTH = "Input line exceeds 64 KiB"
const NEWLINE = "\n"
const ENCODING = "base64-float32"
const COORDINATES = "m"
const READY = "ready"

type Job = {
  id: string | number
  op: string
  values?: Record<string, number>
  study?: string
  tool?: string
  part?: number
  solved?: boolean
  maxSamples?: number
  actions?: unknown
}

// The trusted module loads once per worker. Each request gets a fresh engine
// so its settings, simulation cache and native handle are independent.
const model = await import(workerData)
if (typeof model.default !== "function") throw new TypeError(BAD_MODEL)
parentPort!.postMessage(READY)

async function execute({ op, values = {}, study, tool, part, solved, maxSamples, actions }: Job) {
  if (!values || typeof values !== "object" || Array.isArray(values)) throw new Error(BAD_INPUT)
  if (solved !== undefined && typeof solved !== "boolean") throw new Error(BAD_POSE)
  const engine: ReturnType<typeof createEngine> = await model.default()
  engine.set(values)
  switch (op) {
    case OP.resolve: {
      const { mass, degreesOfFreedom, residual, bodies } = engine.resolve()
      const poses = Object.entries(bodies).map(([key, body]) => [key, {
        mass: body.mass, translation: [...body.translation], rotation: [...body.rotation],
      }])
      return { mass, degreesOfFreedom, residual, bodies: Object.fromEntries(poses) }
    }
    case OP.physics:
      return engine.physics.run()
    case OP.trace:
      return engine.physics.trace(maxSamples)
    case OP.mechanism:
      return runMechanism(engine.mechanism, actions)
    case OP.stress: {
      if (typeof study !== "string" || !Object.hasOwn(engine.stress, study)) throw new Error(BAD_STUDY)
      const { field, ...summary } = await engine.stress[study].solve()
      return summary
    }
    case OP.describe:
    case OP.schema:
    case OP.mesh:
    case OP.tool: {
      const update = session(engine, model.plugins)
      if (op === OP.tool) {
        if (!tool || typeof tool !== "string" ||
            (part !== undefined && (!Number.isSafeInteger(part) || part < 0))) throw new Error(BAD_TOOL)
        return update({ tool, part, solved })
      }
      const scene = await update({ solved }, op === OP.mesh)
      if (!("parts" in scene)) throw new Error(BAD_SCENE)
      if (op === OP.mesh) return { ...scene, encoding: ENCODING, coordinates: COORDINATES }
      const live = scene.mechanism
      const hasMechanism = !!live
      const mechanism = live && {
        bodies: live.bodies.map((name, i) => ({ name, fixed: live.fixed[i] })),
        joints: live.joints.map(({name, kind, a, b}) => ({ name, kind, a: live.bodies[a], b: live.bodies[b] })),
      }
      const studies = Object.keys(engine.stress)
      const operations = Object.values(OP).filter(name => {
        if (name === OP.mechanism) return hasMechanism
        if (name === OP.physics || name === OP.trace) return scene.hasPhysics
        if (name === OP.stress) return studies.length > 0
        return true
      })
      return {
        operations, controls: scene.controls, hasPhysics: scene.hasPhysics, hasMechanism, mechanism,
        studies, tools: scene.tools,
        parts: scene.parts.map(({ path, color, grams }, index) => ({ index, path, color, grams })),
      }
    }
    default: throw new Error(BAD_OP)
  }
}

parentPort!.on("message", async (line: string | null) => {
  let id: Job["id"] | null = null
  let reply: string
  try {
    if (line === null) throw new RangeError(BAD_LENGTH)
    const job = JSON.parse(line)
    if (typeof job?.id !== "string" && !Number.isSafeInteger(job?.id)) throw new TypeError(BAD_ID)
    id = job.id
    const result = await execute(job)
    reply = JSON.stringify({ id, ok: true, result })
  } catch (error) {
    reply = JSON.stringify({ id, ok: false, error: error instanceof Error ? error.message : String(error) })
  }
  parentPort!.postMessage(reply + NEWLINE)
})
