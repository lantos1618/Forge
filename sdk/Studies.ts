import type {
  Acceleration, Assembly, Controls, FeatureMap, Infer, JointMap, Kilograms, Length,
  Newtons, Pascals, Parts, Seconds, SlideJoint, Solid3D, Vec3, Velocity,
} from "./ModelBuilders.ts"

export const Integrator = Object.freeze({ XPBD: "xpbd" } as const)
export const Analysis = Object.freeze({ LinearStatic: "linearStatic" } as const)
export const BarLoad = Object.freeze({ Axial: "axial", Cantilever: "cantilever" } as const)
export type BarLoadCase = typeof BarLoad[keyof typeof BarLoad]
const BAD_LOAD = "Choose an axial or cantilever bar load"
const BAD_TIMESTEP = "Use XPBD with a positive step and a positive integer substep count"
const BAD_ANALYSIS = "Use a linear static bar study with positive resolution and safety factor"
const BAD_SEARCH = "Vary distinct, bounded inputs and provide a positive evaluation budget"
const UNSUPPORTED = "Self-collision is unavailable in the guided slide solver"
const DEFAULT_RESOLUTION = 4
const DEFAULT_BUDGET = 150

export type Model = Assembly<Parts, JointMap>
type Factory<M extends Model> = (settings: never) => M
export interface Motion {
  readonly position: Length
  readonly velocity: Velocity
  readonly springForce: Newtons
  readonly stopForce: Newtons
  readonly peakReactionForce: Newtons
}
export interface Drive {
  readonly force: Newtons
  /** Optional force input in N. The drive uses force when no such control is registered. */
  readonly forceControl?: string
  readonly until?: (state: Motion) => boolean
}
export interface SlideCommands {
  drive(options: Drive): void
  release(): void
}
export interface Scenario<M extends Model> {
  readonly joints: {
    [K in keyof M["jointsMap"] as M["jointsMap"][K] extends SlideJoint ? K : never]: SlideCommands
  }
  then(afterDrive: () => void): void
  record(options: { duration: Seconds; trackPeakReactionForces?: true }): void
}
interface PhysicsOptions<M extends Model> {
  readonly integrator: typeof Integrator.XPBD
  readonly step: Seconds
  readonly substeps: number
  readonly gravity?: Vec3<Acceleration>
  readonly scenario: (sim: Scenario<M>) => void
}
export interface PhysicsStudy<M extends Model> extends PhysicsOptions<M> {
  readonly model: Factory<M>
  readonly peakLoads: symbol
}
export function physics<M extends Model>(model: Factory<M>, options: PhysicsOptions<M>): PhysicsStudy<M> {
  if (options.integrator !== Integrator.XPBD || !Number.isFinite(options.step) || options.step <= 0 ||
      !Number.isSafeInteger(options.substeps) || options.substeps < 1) throw new RangeError(BAD_TIMESTEP)
  if ("contacts" in options) throw new Error(UNSUPPORTED)
  return Object.freeze({ ...options, model, peakLoads: Symbol() })
}

export interface StressResult {
  readonly passed: boolean
  readonly force: Newtons
  readonly safetyFactor: number
  readonly maxVonMises: Pascals
  readonly maxDisplacement: Length
  readonly residual: number
  readonly iterations: number
  readonly nodes: number
  readonly elements: number
  /** Cell counts. Nodal fields use x + (nx+1)*(y + (ny+1)*z) in solid coordinates. */
  readonly nx: number
  readonly ny: number
  readonly nz: number
  /** Volume-weighted von Mises equivalent stress in Pa. */
  readonly field: Float32Array
  /** Volume-weighted signed axial stress σxx in Pa. */
  readonly axialStress: Float32Array
  /** Interleaved local xyz displacement in metres. */
  readonly displacements: Float32Array
}
interface BarOptions<M extends Model, Settings> {
  readonly analysis: typeof Analysis.LinearStatic
  readonly bar: (parts: M["parts"]) => Solid3D<FeatureMap>
  /** Total force distributed on the +X face. Positive loads act along +X for
   * an axial study and along −Z for a cantilever clamped at the −X face. */
  readonly force: Newtons | symbol | ((settings: Readonly<Settings>) => Newtons)
  readonly loadCase?: BarLoadCase
  readonly resolution?: number | ((settings: Readonly<Settings>) => number)
  readonly targetSafetyFactor?: number
}
export interface StressStudy<M extends Model, Settings = never> extends Required<BarOptions<M, Settings>> {
  readonly model: Factory<M>
}
export function stress<M extends Model, Settings = unknown>(
  model: (settings: Settings) => M, options: BarOptions<M, Settings>,
): StressStudy<M, Settings> {
  const { resolution = DEFAULT_RESOLUTION, targetSafetyFactor = 1, loadCase = BarLoad.Axial } = options
  if (loadCase !== BarLoad.Axial && loadCase !== BarLoad.Cantilever) throw new RangeError(BAD_LOAD)
  if (options.analysis !== Analysis.LinearStatic ||
      (typeof resolution !== "function" && (!Number.isSafeInteger(resolution) || resolution < 1)) ||
      !Number.isFinite(targetSafetyFactor) || targetSafetyFactor <= 0) throw new RangeError(BAD_ANALYSIS)
  return Object.freeze({ ...options, model, resolution, targetSafetyFactor, loadCase })
}

export interface Candidate<C extends Controls> {
  readonly settings: Readonly<Infer<C>>
  readonly model: { readonly mass: Kilograms }
  stress<M extends Model>(study: StressStudy<M, Infer<C>>): StressResult
}
export interface Search<C extends Controls> {
  readonly controls: C
  readonly vary: readonly (keyof C & string)[]
  readonly minimize: (ctx: Candidate<C>) => number
  readonly require?: (ctx: Candidate<C>) => readonly boolean[]
  readonly maxEvaluations?: number
}
export function optimize<C extends Controls>(spec: Search<C>): Search<C> {
  const { controls, vary, maxEvaluations = DEFAULT_BUDGET } = spec
  if (!vary.length || new Set(vary).size !== vary.length ||
      vary.some(k => !Object.hasOwn(controls, k) || !Number.isFinite(controls[k].max - controls[k].min)) ||
      !Number.isSafeInteger(maxEvaluations) || maxEvaluations < 1) throw new RangeError(BAD_SEARCH)
  return Object.freeze({ ...spec, vary: Object.freeze([...vary]), maxEvaluations })
}
