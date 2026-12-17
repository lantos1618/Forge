import type { Mechanism } from "./Mechanism.ts"
import { u } from "./Units.ts"

const ACTION = { grab: "grab", drag: "drag", release: "release", ms: "ms" } as const
const MAX_ACTIONS = 128
const MAX_MS = 10_000
const SAMPLE_MS = 5
const MAX_COORD_MM = 1_000
const XY = 2
const NO_MECHANISM = "This model has no mechanism"
const BAD_ACTIONS = `Expected 1 to ${MAX_ACTIONS} actions`
const BAD_ACTION = "Each action must specify only grab, drag, release or ms"
const BAD_POINT = `Expected [x,y] coordinates within ±${MAX_COORD_MM} mm`
const BAD_GRAB = "Release the current grab before grabbing again"
const BAD_DRAG = "Grab before dragging"
const BAD_RELEASE = "Expected release: true during a grab"
const BAD_TIME = `Use positive integer ms actions totalling 1 to ${MAX_MS} ms`

/** Pointer events set the native constraint. Only elapsed time advances motion. */
export function runMechanism(system: Mechanism | undefined, actions: unknown) {
  if (!system) throw new Error(NO_MECHANISM)
  if (!Array.isArray(actions) || !actions.length || actions.length > MAX_ACTIONS)
    throw new RangeError(BAD_ACTIONS)
  const samples = [{ time: u.ms(0), ...system.state() }]
  let held = false, elapsed = 0
  for (const action of actions) {
    if (!action || typeof action !== "object" || Array.isArray(action) || Object.keys(action).length !== 1)
      throw new TypeError(BAD_ACTION)
    const [key, value] = Object.entries(action)[0]
    switch (key) {
      case ACTION.grab:
      case ACTION.drag:
        if (!Array.isArray(value) || value.length !== XY ||
            !value.every(x => Number.isFinite(x) && Math.abs(x) <= MAX_COORD_MM))
          throw new RangeError(BAD_POINT)
        if (key === ACTION.grab && held) throw new Error(BAD_GRAB)
        if (key === ACTION.drag && !held) throw new Error(BAD_DRAG)
        system[key]([value[0], value[1]])
        held = true
        break
      case ACTION.release:
        if (value !== true || !held) throw new Error(BAD_RELEASE)
        system.release()
        held = false
        break
      case ACTION.ms: {
        if (typeof value !== "number" || !Number.isSafeInteger(value) || value <= 0 || value > MAX_MS - elapsed)
          throw new RangeError(BAD_TIME)
        const end = elapsed + value
        while (elapsed < end) {
          const dt = Math.min(SAMPLE_MS, end - elapsed)
          const state = system.step(u.ms(dt))
          elapsed += dt
          samples.push({ time: u.ms(elapsed), ...state })
        }
        break
      }
      default: throw new TypeError(BAD_ACTION)
    }
  }
  if (!elapsed) throw new RangeError(BAD_TIME)
  return { duration: u.ms(elapsed), samples }
}
