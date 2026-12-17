import assert from "node:assert/strict"
import { test } from "node:test"
import createPneumatic from "../examples/pneumatic.ts"
import createPowerStroke from "../examples/power-stroke.ts"
import { u } from "../src/index.ts"

const AMBIENT = u.bar(1), CHARGED = u.bar(2.5), GAMMA = 1.4
const SETTLE = u.ms(200), EARLY = u.ms(6), HALF_PULSE = u.ms(10)
const PULSE_J = 4, Z = 2
const RELATIVE_ERROR = 1e-6, TRAVEL_TOLERANCE = u.mm(0.001), BALANCE = u.N(0.01)

function near(actual:number, expected:number, tolerance = RELATIVE_ERROR * Math.abs(expected)) {
  assert.ok(Math.abs(actual-expected)<=tolerance, actual+" differs from "+expected)
}

test("the sealed charge expands, cools and settles against its physical coil", () => {
  const engine = createPneumatic()
  const {bore,initialLength} = engine.settings
  const area = Math.PI * (u.mm(bore)/2)**2
  const live = engine.mechanism!
  const initial = live.state().joints.stroke
  near(initial.pressure, CHARGED)
  near(initial.volume, area*u.mm(initialLength))
  near(initial.gasForce, (CHARGED-AMBIENT)*area)
  const moving = live.step(EARLY)
  const j = moving.joints.stroke
  assert.ok(j.position>0 && j.speed>0 && j.temperature<initial.temperature)
  near(moving.bodies.piston.translation[Z], j.position, TRAVEL_TOLERANCE)
  near(j.volume, area*(u.mm(initialLength)+j.position))
  near(j.pressure, initial.pressure*(initial.volume/j.volume)**GAMMA)
  near(j.gasForce, (j.pressure-AMBIENT)*area)
  assert.equal(j.heatAdded, 0)
  assert.deepEqual(moving.contacts, [])

  const rest = live.step(SETTLE)
  const {stroke} = rest.joints
  const coil = rest.coils.returnSpring
  near(coil.compression, stroke.position, TRAVEL_TOLERANCE)
  near(coil.force, stroke.gasForce, BALANCE)
  assert.ok(coil.stress>0 && coil.peakStress>coil.stress && !coil.bound)
  assert.deepEqual(rest.contacts, [])
  live.reset()
  near(live.state().joints.stroke.pressure, CHARGED)
  near(live.state().joints.stroke.position, 0, TRAVEL_TOLERANCE)
})

test("at balanced pressure the piston moves only when the heat pulse adds energy", () => {
  const engine = createPowerStroke()
  const live = engine.mechanism!
  const initial = live.state().joints.stroke
  near(initial.pressure, AMBIENT)
  assert.equal(initial.gasForce, 0)
  const mid = live.step(HALF_PULSE).joints.stroke
  near(mid.heatAdded, PULSE_J/2)
  assert.ok(mid.temperature>initial.temperature && mid.gasForce>0 && mid.position>0)
  const end = live.step(HALF_PULSE).joints.stroke
  near(end.heatAdded, PULSE_J)
  near(end.pressure*end.volume/end.temperature, initial.pressure*initial.volume/initial.temperature)
  // The expanding charge spends some of the supplied energy doing work.
  const energyChange = (end.pressure*end.volume-initial.pressure*initial.volume)/(GAMMA-1)
  assert.ok(energyChange>0 && energyChange<end.heatAdded)
  const settled = live.step(SETTLE)
  near(settled.joints.stroke.heatAdded, PULSE_J)
  near(settled.coils.returnSpring.force, settled.joints.stroke.gasForce, BALANCE)
  assert.deepEqual(settled.contacts, [])
  live.reset()
  assert.equal(live.state().joints.stroke.heatAdded, 0)
  engine.set({heat:engine.controls.heat.min})
  near(engine.mechanism!.step(SETTLE).joints.stroke.position, 0, TRAVEL_TOLERANCE)
})

test("bore changes gas thrust, wire diameter changes travel and playback leaves the dynamics alone", () => {
  const engine = createPneumatic()
  const {bore,wireDiameter,playback,chargeBarAbs} = engine.controls
  const baseline = engine.mechanism!
  const force = baseline.state().joints.stroke.gasForce
  const travel = baseline.step(SETTLE).joints.stroke.position
  engine.set({playback:playback.min})
  near(engine.mechanism!.step(SETTLE).joints.stroke.position, travel, TRAVEL_TOLERANCE)
  engine.set({wireDiameter:wireDiameter.max})
  assert.ok(engine.mechanism!.step(SETTLE).joints.stroke.position<travel)
  engine.set({bore:bore.max})
  near(engine.mechanism!.state().joints.stroke.gasForce, force*(bore.max/bore.value)**2)
  engine.set({chargeBarAbs:chargeBarAbs.min})
  near(engine.mechanism!.step(SETTLE).joints.stroke.position, 0, TRAVEL_TOLERANCE)
})
