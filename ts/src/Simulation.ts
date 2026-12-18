import { u, type Joint, type Seconds, type SlideJoint } from "./ModelBuilders.ts"
import type { Drive, Model, Motion, PhysicsStudy, Scenario, SlideCommands } from "./Studies.ts"
import type { Scene } from "./Native.ts"

const ONE_SLIDE = "A physics study needs one grounded slide"
const BAD_SCENARIO = "Use one optional drive, one optional release and a positive recording duration"
const BAD_DURATION = "Recording duration must be a whole number of outer time steps"
const NO_FRAME = "Request a slide frame before saving its state"
const SCENARIO_BYTES = 2 * Float64Array.BYTES_PER_ELEMENT // outer tick and release time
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

export interface MotionFrames extends Generator<MotionSample> {
  checkpoint(): { readonly bytes: number; restore(): MotionFrames }
}

interface SavedMotion {
  readonly native: ReturnType<Scene["checkpoint"]>
  readonly tick: number
  readonly releasedAt?: Seconds
}
type ReadSettings = () => Readonly<Record<string, number>>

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
                                             study: PhysicsStudy<M>, maxSamples?: number, settings?: ReadSettings): SampledTrace {
  maxSamples=sampleLimit(maxSamples)
  const samples: MotionSample[] = []
  const summary = simulate(scene, model, jointIds, study, { maxSamples, samples }, settings)
  return Object.freeze({ ...summary, samples: Object.freeze(samples) })
}

export function simulate<M extends Model>(scene: Scene, model: M, jointIds: ReadonlyMap<Joint, number>,
                                         study: PhysicsStudy<M>, recorder?: Recorder, settings?: ReadSettings): Trace {
  const motion = beginMotion(scene, model, jointIds, study, settings)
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
export function motionFrames<M extends Model>(makeScene: () => Scene, model: M, jointIds: ReadonlyMap<Joint, number>,
                                              study: PhysicsStudy<M>, settings: ReadSettings): MotionFrames {
  function snapshot(saved: SavedMotion) {
    return { bytes: saved.native.bytes + SCENARIO_BYTES, restore: () => stream(saved) }
  }
  function stream(saved?: SavedMotion): MotionFrames {
    let save: (() => SavedMotion) | undefined
    function* frames() {
      const motion = beginMotion(makeScene(), model, jointIds, study, settings, saved)
      save = motion.save
      let tick = saved?.tick ?? 0
      yield Object.freeze({ ...motion.initial, time: u.s(tick * study.step) })
      while (true) {
        const state = motion.advanceTo(++tick)
        yield Object.freeze({ ...state, time: u.s(tick * study.step) })
      }
    }
    return Object.assign(frames(), {
      checkpoint() {
        if (!save) throw new Error(NO_FRAME)
        return snapshot(save())
      },
    })
  }
  return stream()
}

function beginMotion<M extends Model>(scene: Scene, model: M, jointIds: ReadonlyMap<Joint, number>,
                                      study: PhysicsStudy<M>, settings?: ReadSettings, saved?: SavedMotion) {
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
  let tick = saved?.tick ?? 0
  let time = u.s(tick * study.step)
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

  let state = saved ? scene.restore(saved.native.state) : scene.begin(index)
  function checkRelease() {
    if (releasedAt === undefined && drive?.until?.(state)) {
      next?.()
      if (releasedAt === undefined) commands.release()
    }
  }
  // A checkpoint is taken after the release decision. Running that callback
  // twice could fire a user event again or apply the old load for one tick.
  if (saved) releasedAt = saved.releasedAt
  else checkRelease()
  // Split a native batch only at a decision or sample boundary. The native
  // step, substeps and frequency of drive checks never depend on the stride.
  function advanceTo(boundary: number) {
    while (tick < boundary) {
      const active = releasedAt === undefined ? drive : undefined
      const ticks = active?.until ? 1 : boundary - tick
      const force = active?.forceControl ? settings?.()[active.forceControl] : undefined
      state = scene.step(step, substeps, ticks, force === undefined ? active?.force ?? ZERO_FORCE : u.N(force), ...gravity)
      tick += ticks
      time = u.s(tick * step)
      checkRelease()
    }
    return state
  }
  const save = (): SavedMotion => ({ native: scene.checkpoint(), tick, releasedAt })
  return { initial: state, advanceTo, duration, steps, save, get releasedAt() { return releasedAt } }
}
