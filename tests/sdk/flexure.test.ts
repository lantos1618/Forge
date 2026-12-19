import assert from "node:assert/strict"
import { test } from "node:test"
import createFlexure, { blade } from "../../examples/03-flexure.ts"
import { u, type MechanismState } from "../../sdk/index.ts"

const TIP = "tip"
const HOLD = u.ms(500), RETURN = u.ms(500)
const SMALL_PULL = 5, LARGE_PULL = 45
const THIN = 5, THICK = 9
const SECTION_FACTOR = 12
const MAX_RELATIVE_ERROR = 0.04
const POSITION_EPSILON = u.mm(0.03)

// The rigid translation is measured at the design origin. Rotate the design
// tip [L,0,0] as well to recover the actual pad displacement in metres.
function deflection(state: MechanismState, length: number) {
  const { rotation:[w,x,y,z], translation } = state.bodies[TIP]
  return translation[1] + 2*(x*y + w*z)*u.mm(length)
}

function pull(engine: ReturnType<typeof createFlexure>, offset: number) {
  const { length } = engine.settings
  const live = engine.mechanism!
  live.grab(TIP,[length,0,0])
  live.drag([length,offset,0])
  const state = live.step(HOLD)
  assert.deepEqual(state.contacts,[])
  return { state, displacement:deflection(state,length) }
}

function relativeError(actual: number, expected: number) {
  return Math.abs(actual/expected - 1)
}

test("small deflection approaches the continuum cantilever result as the mesh is refined", () => {
  const engine = createFlexure()
  const { length, width, thickness } = engine.settings
  const inertia = u.mm(width)*u.mm(thickness)**3/SECTION_FACTOR
  const rigidity = blade.youngsModulus*inertia
  function check() {
    const { state, displacement } = pull(engine, SMALL_PULL)
    const moment = -state.joints.root.springTorque
    // For a tip load, M = F L and y = F L³ / (3 E I).
    const expected = moment*u.mm(length)**2/(3*rigidity)
    assert.ok(displacement>0 && displacement<u.mm(SMALL_PULL))
    const surface = moment*u.mm(thickness)/(2*inertia)
    assert.ok(relativeError(state.joints.root.stress,surface)<MAX_RELATIVE_ERROR)
    return relativeError(displacement, expected)
  }
  const coarse = check()
  assert.ok(coarse<MAX_RELATIVE_ERROR)
  engine.set({links:engine.controls.links.max})
  assert.ok(check()<coarse)
})

test("a thicker blade resists the same pull according to its cubic section stiffness", () => {
  const engine = createFlexure()
  function rate(thickness:number) {
    engine.set({thickness})
    const { state, displacement } = pull(engine, SMALL_PULL)
    return -state.joints.root.springTorque/(u.mm(engine.settings.length)*displacement)
  }
  assert.ok(relativeError(rate(THICK)/rate(THIN), (THICK/THIN)**3)<MAX_RELATIVE_ERROR)
})

test("the bend is distributed, peak bending stress is at the clamp and release restores the beam", () => {
  const engine = createFlexure()
  const { length, links } = engine.settings
  const { state, displacement } = pull(engine, LARGE_PULL)
  const sections = Object.values(state.joints)
  assert.equal(sections.length,links)
  assert.ok(displacement>u.mm(LARGE_PULL)/2)
  for (const [i,j] of sections.entries()) {
    assert.ok(j.position>0 && j.springTorque<0 && j.stress>0)
    if (i) assert.ok(j.stress<sections[i-1].stress)
  }
  const live = engine.mechanism!
  live.release()
  const relaxed = live.step(RETURN)
  assert.ok(Math.abs(deflection(relaxed,length))<POSITION_EPSILON)
  assert.ok(relaxed.joints.root.peakStress>=state.joints.root.stress)
  assert.ok(relaxed.joints.root.stress<state.joints.root.stress*MAX_RELATIVE_ERROR)
  live.reset()
  assert.equal(live.state().joints.root.peakStress,0)
})

test("the shortest, thickest beam remains stable on release at the finest discretization", () => {
  const engine = createFlexure()
  const { length, thickness, width, links } = engine.controls
  engine.set({ length:length.min, thickness:thickness.max, width:width.max, links:links.max })
  pull(engine, SMALL_PULL)
  const live = engine.mechanism!
  live.release()
  const relaxed = live.step(RETURN)
  assert.ok(Math.abs(deflection(relaxed,length.min)) < POSITION_EPSILON)
})
