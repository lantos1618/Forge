import { u, type Joint, type Seconds, type SlideJoint } from "./ModelBuilders.ts"
import type { Drive, Model, Motion, PhysicsStudy, Scenario, SlideCommands } from "./Studies.ts"
import type { Scene } from "./Native.ts"

const ONE_SLIDE = "A physics study needs one grounded slide"
const BAD_SCENARIO = "Use one optional drive, one optional release and a positive recording duration"
const BAD_DURATION = "Recording duration must be a whole number of outer time steps"
const ZERO_FORCE = u.N(0)
const ZERO_GRAVITY = [u.mPerS2(0), u.mPerS2(0), u.mPerS2(0)] as const
const STEP_ROUNDOFF = 1e-10
const SLIDE = "slide"
const MIN_SAMPLES = 2
const MAX_SAMPLES = 8192
const DEFAULT_SAMPLES = 2048
const BAD_SAMPLES = `maxSamples must be an integer from ${MIN_SAMPLES} to ${MAX_SAMPLES}`

export interface Trace extends Motion {
  readonly duration: Seconds
  readonly steps: number
  readonly releasedAt?: Seconds
}

export interface MotionSample extends Motion {
  readonly time: Seconds
}

export interface SampledTrace extends Trace {
  readonly samples: readonly MotionSample[]
}

interface Recorder {
  maxSamples: number
  samples: MotionSample[]
}

export function sampleLimit(maxSamples = DEFAULT_SAMPLES) {
  if (!Number.isInteger(maxSamples) || maxSamples < MIN_SAMPLES || maxSamples > MAX_SAMPLES)
    throw new RangeError(BAD_SAMPLES)
  return maxSamples
}

export function sampleMotion<M extends Model>(scene: Scene, model: M, jointIds: ReadonlyMap<Joint, number>,
                                             study: PhysicsStudy<M>, maxSamples?: number): SampledTrace {
  maxSamples=sampleLimit(maxSamples)
  const samples: MotionSample[] = []
  const summary = simulate(scene, model, jointIds, study, { maxSamples, samples })
  return Object.freeze({ ...summary, samples: Object.freeze(samples) })
}

export function simulate<M extends Model>(scene: Scene, model: M, jointIds: ReadonlyMap<Joint, number>,
                                         study: PhysicsStudy<M>, recorder?: Recorder): Trace {
  const motion = beginMotion(scene, model, jointIds, study)
  const { duration, steps } = motion
  const stride = recorder ? Math.ceil(steps / (recorder.maxSamples - 1)) : steps
  let state = motion.initial
  recorder?.samples.push(Object.freeze({ ...state, time: u.s(0) }))
  for (let i = 0; i < steps;) {
    i = Math.min(steps, i + stride)
    state = motion.advanceTo(i)
    recorder?.samples.push(Object.freeze({ ...state, time: i === steps ? duration : u.s(i * study.step) }))
  }
  return Object.freeze({ ...state, duration, steps, releasedAt: motion.releasedAt })
}

// The recording duration bounds traces only. A live iterator advances one
// outer step per request, leaving the native state untouched while paused.
export function* motionFrames<M extends Model>(scene: Scene, model: M, jointIds: ReadonlyMap<Joint, number>,
                                              study: PhysicsStudy<M>): Generator<MotionSample> {
  const motion = beginMotion(scene, model, jointIds, study)
  yield Object.freeze({ ...motion.initial, time: u.s(0) })
  for (let tick = 1; ; tick++)
    yield Object.freeze({ ...motion.advanceTo(tick), time: u.s(tick * study.step) })
}

function beginMotion<M extends Model>(scene: Scene, model: M, jointIds: ReadonlyMap<Joint, number>,
                                      study: PhysicsStudy<M>) {
  const slides = Object.entries(model.jointsMap).filter(
    (entry): entry is [string, SlideJoint] => entry[1].kind === SLIDE)
  if (slides.length !== 1) throw new Error(ONE_SLIDE)
  const [[name, slide]] = slides
  const index = jointIds.get(slide)
  if (index === undefined) throw new Error(ONE_SLIDE)
  let drive: Drive | undefined
  let next: (() => void) | undefined
  let duration: Seconds | undefined
  let releasedAt: Seconds | undefined
  let time = u.s(0)
  const commands: SlideCommands = {
    drive(input) {
      if (drive || duration || !Number.isFinite(input.force)) throw new Error(BAD_SCENARIO)
      drive = input
    },
    release() {
      if (!drive || releasedAt !== undefined) throw new Error(BAD_SCENARIO)
      releasedAt = time
    },
  }
  study.scenario({
    joints: { [name]: commands } as Scenario<M>["joints"],
    then(fn) {
      if (next || !drive?.until || duration) throw new Error(BAD_SCENARIO)
      next = fn
    },
    record(options) {
      if (duration || !(options.duration > 0)) throw new Error(BAD_SCENARIO)
      duration = options.duration
    },
  })
  if (!duration) throw new Error(BAD_SCENARIO)
  const { step, substeps, gravity = ZERO_GRAVITY } = study
  const count = duration / step
  const steps = Math.round(count)
  if (steps < 1 || !Number.isSafeInteger(steps) || Math.abs(steps - count) > STEP_ROUNDOFF)
    throw new Error(BAD_DURATION)

  let state = scene.begin(index)
  let tick = 0
  function checkRelease() {
    if (releasedAt === undefined && drive?.until?.(state)) {
      next?.()
      if (releasedAt === undefined) commands.release()
    }
  }
  checkRelease()
  // Split a native batch only at a decision or sample boundary. The native
  // step, substeps and frequency of drive checks never depend on the stride.
  function advanceTo(boundary: number) {
    while (tick < boundary) {
      const active = releasedAt === undefined ? drive : undefined
      const ticks = active?.until ? 1 : boundary - tick
      state = scene.step(step, substeps, ticks, active?.force ?? ZERO_FORCE, ...gravity)
      tick += ticks
      time = u.s(tick * step)
      checkRelease()
    }
    return state
  }
  return { initial: state, advanceTo, duration, steps, get releasedAt() { return releasedAt } }
}
