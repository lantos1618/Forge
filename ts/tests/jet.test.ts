import assert from "node:assert/strict"
import { test } from "node:test"
import createQev, { catchRise, exhaustTop, targetKind } from "../examples/qev.ts"
import { u, type MechanismState } from "../src/index.ts"

const FILL = u.ms(80), OPEN = u.ms(1), PULSE = u.ms(4), VENT = u.ms(25)
const STILL = u.mm(0.01), MASS_TOLERANCE = u.kg(1e-14)
const FILL_IMPULSE_TOLERANCE = 1e-10 // N s, sub-micron/s velocity change
const CATCH = u.ms(10), FALL = u.ms(170)
const DROOP_TOLERANCE = u.deg(0.1), MIN_LEAF_BEND = u.deg(10)
const ATMOSPHERIC = 0, Z = 2

function balance(state:MechanismState) {
  const jet = state.jet!
  const airborne = jet.packets.reduce((mass,packet) => {
    assert.ok(packet.position[Z]>=u.mm(exhaustTop) && packet.velocity[Z]>0 && packet.mass>0)
    return mass+packet.mass
  },0)
  const error = jet.emittedMass - jet.hitMass - jet.escapedMass - airborne
  assert.ok(Math.abs(error)<MASS_TOLERANCE, `Jet mass imbalance ${error} kg`)
  return jet
}

test("exhaust lifts an unjointed sheet through its collision shape and accounts for the gas", () => {
  const engine = createQev()
  const live = engine.mechanism!
  const index = live.description.bodies.indexOf("sheet")
  assert.ok(index>=0 && !live.description.fixed[index])
  assert.ok(live.description.joints.every(j => j.a!==index && j.b!==index))
  const charged = live.step(FILL)
  assert.ok(Math.abs(charged.bodies.sheet.translation[Z]) < STILL)
  assert.ok(balance(charged).hitImpulse < FILL_IMPULSE_TOLERANCE)
  live.setSupply(false)
  const opening = live.step(OPEN)
  const hit = balance(opening)
  assert.ok(hit.hitImpulse>0 && hit.hitMass>0 && opening.bodies.sheet.velocity[Z]>0)
  const moving = live.step(PULSE)
  assert.ok(moving.bodies.sheet.translation[Z]>STILL)
  assert.ok(balance(moving).hitImpulse>=hit.hitImpulse)
  const stopped = live.step(CATCH)
  assert.ok(stopped.bodies.sheet.translation[Z]<u.mm(catchRise))
  assert.ok(stopped.bodies.sheet.translation[Z]>moving.bodies.sheet.translation[Z])
  const landed = live.step(FALL)
  assert.ok(Math.abs(landed.bodies.sheet.translation[Z])<STILL)
  assert.equal(balance(landed).packets.length,0)
  live.reset()
  assert.equal(live.state().jet!.emittedMass,0)
  assert.equal(live.state().jet!.hitImpulse,0)
  assert.equal(live.state().jet!.packets.length,0)
})

test("removing the upper rails lets the same sheet fly past them", () => {
  const engine = createQev()
  engine.set({target:targetKind.free})
  const live = engine.mechanism!
  live.step(FILL)
  live.setSupply(false)
  const flight = live.step(CATCH)
  assert.ok(flight.bodies.sheet.translation[Z]>u.mm(catchRise))
  assert.ok(flight.bodies.sheet.velocity[Z]>0)
  assert.ok(balance(flight).hitImpulse>0)
})

test("a sheet beside the outlet stays on the rails and a clear jet leaves the domain", () => {
  const engine = createQev()
  for (const target of [targetKind.beside, targetKind.remove]) {
    engine.set({target})
    const live = engine.mechanism!
    live.step(FILL)
    live.setSupply(false)
    const out = live.step(OPEN)
    const plume = balance(out)
    assert.ok(plume.emittedMass>0 && plume.packets.length>0)
    const settled = live.step(VENT)
    const jet = balance(settled)
    assert.ok(jet.escapedMass>0)
    assert.equal(jet.hitImpulse,0)
    if (target===targetKind.beside) assert.ok(Math.abs(settled.bodies.sheet.translation[Z])<STILL)
    else assert.equal(settled.bodies.sheet,undefined)
  }
})

test("switching at atmospheric pressure cannot lift the paper", () => {
  const engine = createQev()
  engine.set({supplyBarAbs:ATMOSPHERIC})
  const live = engine.mechanism!
  live.step(FILL)
  live.setSupply(false)
  const end=live.step(VENT)
  assert.ok(Math.abs(end.bodies.sheet.translation[Z])<STILL)
  assert.equal(balance(end).hitImpulse,0)
})

test("the same jet bends a different body's elastic stem and the leaf springs back", () => {
  const engine = createQev()
  engine.set({target:targetKind.leaf})
  const live = engine.mechanism!
  const filled = live.step(FILL)
  assert.ok(!filled.bodies.sheet && filled.bodies.leaf)
  assert.ok(balance(filled).hitImpulse<FILL_IMPULSE_TOLERANCE)
  live.setSupply(false)
  const moving = live.step(PULSE)
  assert.ok(balance(moving).hitImpulse>0)
  assert.ok(moving.joints.stem.position < -MIN_LEAF_BEND)
  assert.ok(moving.joints.stem.springTorque>0)
  assert.ok(moving.joints.stem.stress>filled.joints.stem.peakStress)
  const settled = live.step(FILL)
  assert.ok(Math.abs(settled.joints.stem.position-filled.joints.stem.position)<DROOP_TOLERANCE)
  assert.ok(settled.joints.stem.peakStress>=moving.joints.stem.stress)
})
