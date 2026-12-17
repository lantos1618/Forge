import type { Mechanism, MechanismState } from "./Mechanism.ts"
import type { XYZ } from "./ModelBuilders.ts"
import { u } from "./Units.ts"

const ACTION = { grab: "grab", drag: "drag", release: "release", supply: "supply", ms: "ms" } as const
const MAX_ACTIONS = 128
const MAX_MS = 10_000
const SAMPLE_MS = 5
const MAX_COORD_MM = 1_000
const POINT_SIZE = 3
const GRAB_FIELDS = 2
const NO_MECHANISM = "This model has no mechanism"
const BAD_ACTIONS = `Expected 1 to ${MAX_ACTIONS} actions`
const BAD_ACTION = "Each action must specify only grab, drag, release, supply or ms"
const BAD_SUPPLY = "Expected supply to be a boolean"
const NO_VALVE = "This mechanism has no quick exhaust valve"
const BAD_POINT = `Expected [x,y,z] coordinates within ±${MAX_COORD_MM} mm`
const BAD_TARGET = "Expected grab to name a body and a world point"
const BAD_GRAB = "Release the current grab before grabbing again"
const BAD_DRAG = "Grab before dragging"
const BAD_RELEASE = "Expected release: true during a grab"
const BAD_TIME = `Use positive integer ms actions totalling 1 to ${MAX_MS} ms`

function point(value: unknown): XYZ {
  if (!Array.isArray(value) || value.length !== POINT_SIZE ||
      !value.every(x => Number.isFinite(x) && Math.abs(x) <= MAX_COORD_MM))
    throw new RangeError(BAD_POINT)
  return [value[0], value[1], value[2]]
}

// Keep jet samples bounded even when many packets are in flight.
function sample(ms: number, {jet, ...state}: MechanismState) {
  const time = u.ms(ms)
  if (!jet) return {time, ...state}
  const {packets, ...totals} = jet
  const inFlightMass = packets.reduce((mass, packet) => mass + packet.mass, 0)
  return {time, ...state, jet: {...totals, inFlightMass, packetCount:packets.length}}
}

/** Pointer and supply actions change inputs. Only elapsed time advances motion. */
export function runMechanism(system: Mechanism | undefined, actions: unknown) {
  if (!system) throw new Error(NO_MECHANISM)
  if (!Array.isArray(actions) || !actions.length || actions.length > MAX_ACTIONS)
    throw new RangeError(BAD_ACTIONS)
  const samples = [sample(0, system.state())]
  let held = false, elapsed = 0
  for (const action of actions) {
    if (!action || typeof action !== "object" || Array.isArray(action) || Object.keys(action).length !== 1)
      throw new TypeError(BAD_ACTION)
    const [key, value] = Object.entries(action)[0]
    switch (key) {
      case ACTION.grab:
        if (held) throw new Error(BAD_GRAB)
        if (!value || typeof value !== "object" || Array.isArray(value) ||
            Object.keys(value).length !== GRAB_FIELDS || !("body" in value) ||
            typeof value.body !== "string" || !("point" in value)) throw new TypeError(BAD_TARGET)
        system.grab(value.body, point(value.point))
        held = true
        break
      case ACTION.drag:
        if (!held) throw new Error(BAD_DRAG)
        system.drag(point(value))
        break
      case ACTION.release:
        if (value !== true || !held) throw new Error(BAD_RELEASE)
        system.release()
        held = false
        break
      case ACTION.supply:
        if (typeof value !== "boolean") throw new TypeError(BAD_SUPPLY)
        if (!system.description.quickExhaust) throw new Error(NO_VALVE)
        system.setSupply(value)
        break
      case ACTION.ms: {
        if (typeof value !== "number" || !Number.isSafeInteger(value) || value <= 0 || value > MAX_MS - elapsed)
          throw new RangeError(BAD_TIME)
        const end = elapsed + value
        while (elapsed < end) {
          const dt = Math.min(SAMPLE_MS, end - elapsed)
          const state = system.step(u.ms(dt))
          elapsed += dt
          samples.push(sample(elapsed, state))
        }
        break
      }
      default: throw new TypeError(BAD_ACTION)
    }
  }
  if (!elapsed) throw new RangeError(BAD_TIME)
  return { duration: u.ms(elapsed), samples }
}
