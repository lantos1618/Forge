import { encode } from "./IrEncoder.ts"
import { coilMesh } from "./CoilMesh.ts"
import { createMechanism, type MechanismSpec } from "./Mechanism.ts"
import { native, type Body, type SolidMesh } from "./Native.ts"
import { motionFrames, sampleMotion, simulate, type Trace } from "./Simulation.ts"
import { validatedPlaybackUI, type PlaybackUIFor } from "./StudyPlayback.ts"
import { u, type Controls, type Infer, type Scalar, type Parts } from "./ModelBuilders.ts"
import type { Model, PhysicsStudy, StressStudy, StressResult, Search, Candidate } from "./Studies.ts"

const BAD_MODEL = "All studies must use the engine's model function"
const BAD_SOURCE = "Peak loads require the engine's physics study"
const BAD_CONTROL = "Unknown, nonfinite or out-of-range input"
const BAD_STUDY = "Register this stress study on the engine"
const MISSING_PHYSICS = "Register a physics study to simulate motion"
const BAD_SEARCH = "Build the optimization with the engine's controls and b.optimize"
const BAD_OBJECTIVE = "Expected a finite objective"
const INFEASIBLE = "No feasible candidate within the evaluation budget"
const ASSEMBLY = "assembly"
const discrete = (unit:Controls[string]["unit"]) => unit==="count" || unit==="choice"
const AMBIGUOUS_MOTION = "Use one motion model per engine"

/** One solid at its solved assembly pose. Flat xyz in metres, grouped into
 * triangles (three points) or feature lines (two points). Buffers are owned
 * by the caller. Path components are the builder's unmodified object keys. */
export interface MeshPart extends SolidMesh {
  readonly path: string[]
  readonly color: string
}

type Studies<M extends Model, C extends Controls> = Record<string, StressStudy<M, Infer<C>>>
interface Config<C extends Controls, M extends Model, S extends Studies<M, C>> {
  controls: C
  playbackUI?: PlaybackUIFor<NoInfer<C>>
  model: (settings: Infer<C>) => M
  physics?: PhysicsStudy<M>
  mechanism?: (parts: M["parts"], settings: Infer<C>) => MechanismSpec
  stress?: S
}
type Solvers<S> = { readonly [K in keyof S]: { solve(): Promise<StressResult> } }
type Bodies<M extends Model> = { readonly [K in keyof M["parts"]]: Body }

function evaluate<C extends Controls, M extends Model, S extends Studies<M, C>>(
  config: Config<C, M, S>, settings: Infer<C>,
) {
  const model = config.model(settings)
  const ir = encode(model)
  const scene = new native.Scene(ir.bytes)
  const diagnostics = scene.resolve()
  const entries = Object.keys(model.parts).map((name, i) => [name, Object.freeze(scene.body(i))] as const)
  const mechanism = config.mechanism && createMechanism(model, config.mechanism(model.parts,settings), ir)
  const coils = mechanism?.description.coils ?? []
  const mass = u.kg(entries.reduce((sum, [, body]) => sum + body.mass, 0)
    + coils.reduce((sum,wire)=>sum+wire.mass,0))
  const bodies = Object.freeze(Object.fromEntries(entries)) as Bodies<M>
  const resolved = Object.freeze({ ...diagnostics, mass, bodies, parts: model.parts as M["parts"] })
  const stresses = new Map<object, StressResult>()
  let motion: Trace | undefined

  function run() {
    if (!config.physics) throw new Error(MISSING_PHYSICS)
    return motion ??= simulate(scene, model, ir.jointIds, config.physics, undefined, () => settings)
  }
  function frames(readSettings: () => Infer<C>) {
    if (!config.physics) throw new Error(MISSING_PHYSICS)
    // Each stream owns its native state so traces, dependent stress queries
    // and other iterators cannot advance or rewind it.
    return motionFrames(() => new native.Scene(ir.bytes), model, ir.jointIds, config.physics, readSettings)
  }
  function trace(maxSamples?: number) {
    if (!config.physics) throw new Error(MISSING_PHYSICS)
    const result = sampleMotion(scene, model, ir.jointIds, config.physics, maxSamples, () => settings)
    // Keep the small summary for downstream studies. The caller owns samples.
    if (!motion) {
      const { samples, ...summary } = result
      motion = Object.freeze(summary)
    }
    return result
  }
  function solve(study: StressStudy<M, Infer<C>>) {
    const previous = stresses.get(study)
    if (previous) return previous
    const { body, child } = ir.location(study.bar(model.parts))
    const force = typeof study.force === "symbol" ? run().peakReactionForce
      : typeof study.force === "function" ? study.force(settings) : study.force
    const resolution = typeof study.resolution === "function" ? study.resolution(settings) : study.resolution
    const result = scene.stress(body, child, force, resolution, study.loadCase)
    const record = Object.freeze({ ...result, force, passed: result.safetyFactor >= study.targetSafetyFactor })
    stresses.set(study, record)
    return record
  }
  // Tessellation is optional. Solve and optimization runs never need it.
  function mesh(): MeshPart[] {
    const result: MeshPart[] = []
    function collect(parts: Parts, parent: string[]) {
      for (const [name, part] of Object.entries(parts)) {
        const path = [...parent, name]
        if (part.kind === ASSEMBLY) {
          collect(part.parts, path)
          continue
        }
        // The IR encoder requires a material for each solid before resolution.
        const { body, child } = ir.location(part)
        result.push({ path, color: part.mat!.color, ...scene.mesh(body, child) })
      }
    }
    collect(model.parts, [])
    for (const wire of coils) result.push(coilMesh(wire))
    return result
  }
  return { model, resolved, run, frames, trace, solve, mesh, mechanism }
}

export function createEngine<C extends Controls, M extends Model, S extends Studies<M, C> = {}>(
  config: Config<C, M, S>,
) {
  const { controls, physics, model, mechanism } = config
  if (physics && mechanism) throw new Error(AMBIGUOUS_MOTION)
  const studies = Object.entries(config.stress ?? {}) as [string, StressStudy<M, Infer<C>>][]
  const registered = new Map<object, StressStudy<M, Infer<C>>>()
  if (physics && physics.model !== model) throw new Error(BAD_MODEL)
  for (const [, study] of studies) {
    if (study.model !== model) throw new Error(BAD_MODEL)
    if (typeof study.force === "symbol" && study.force !== physics?.peakLoads) throw new Error(BAD_SOURCE)
    registered.set(study, study)
  }

  const defaults = Object.entries(controls).map(([name, spec]) => [name, spec.value])
  let current = Object.freeze(Object.fromEntries(defaults)) as Infer<C>
  let cache: ReturnType<typeof evaluate<C, M, S>> | undefined
  const design = (settings: Infer<C>) => evaluate({ controls, model, physics, mechanism }, settings)
  const active = () => cache ??= design(current)

  function set(patch: Partial<Infer<C>>) {
    let changed = false
    for (const [name, value] of Object.entries(patch)) {
      const spec = controls[name]
      if (!Object.hasOwn(controls, name) || typeof value !== "number" || !Number.isFinite(value) ||
          value < spec.min || value > spec.max || (discrete(spec.unit) && !Number.isSafeInteger(value)))
        throw new RangeError(BAD_CONTROL + " · " + name)
      if (current[name] !== value) changed = true
    }
    if (changed) {
      current = Object.freeze({ ...current, ...patch }) as Infer<C>
      cache = undefined
    }
  }

  // Search immutable trial settings. Neither a failed evaluation nor a successful
  // optimum changes the live design until the caller explicitly calls set().
  async function optimize(search: Search<C>) {
    const { vary, maxEvaluations } = search
    if (search.controls !== controls || !maxEvaluations) throw new Error(BAD_SEARCH)
    const start = current
    let best: { settings: Readonly<Infer<C>>; objective: number } | undefined
    let evaluations = 0
    native.optimize(
      Float64Array.from(vary, k => controls[k].min),
      Float64Array.from(vary, k => controls[k].max),
      Float64Array.from(vary, k => start[k]),
      maxEvaluations, point => {
        ++evaluations
        const changes = Object.fromEntries(vary.map((name, i) =>
          [name, (discrete(controls[name].unit) ? Math.round(point[i]) : point[i]) as Scalar]))
        const settings = Object.freeze({ ...start, ...changes }) as Infer<C>
        const trial = design(settings)
        const context: Candidate<C> = {
          settings,
          model: trial.resolved,
          stress(study) {
            const target = registered.get(study)
            if (!target) throw new Error(BAD_STUDY)
            return trial.solve(target)
          },
        }
        const objective = search.minimize(context)
        if (!Number.isFinite(objective)) throw new RangeError(BAD_OBJECTIVE)
        const failures = search.require?.(context).filter(ok => !ok).length ?? 0
        if (!failures && (!best || objective < best.objective)) best = { settings, objective }
        // Keep feasible and infeasible scores disjoint even for negative costs.
        return failures + Math.atan(objective) / Math.PI
      },
    )
    if (!best) throw new Error(INFEASIBLE)
    return Object.freeze({ ...best, evaluations })
  }

  const solvers = Object.fromEntries(studies.map(([key, study]) => [key, {
    async solve() {
      const result = active().solve(study)
      return { ...result, field: result.field.slice(), axialStress: result.axialStress.slice(),
        displacements: result.displacements.slice() }
    },
  }])) as Solvers<S>
  return {
    set, optimize,
    ...(config.playbackUI!==undefined && {playbackUI:validatedPlaybackUI(controls,config.playbackUI)}),
    get controls(): C { return controls },
    get joints(): M["jointsMap"] { return active().model.jointsMap },
    get hasPhysics() { return !!physics },
    get mechanism() { return active().mechanism },
    get settings(): Readonly<Infer<C>> { return current },
    resolve: () => active().resolved,
    mesh: () => active().mesh(),
    physics: {
      run: async () => active().run(),
      frames: () => active().frames(() => current),
      trace: async (maxSamples?: number) => active().trace(maxSamples),
    },
    stress: solvers,
  }
}
