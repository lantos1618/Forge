import assert from "node:assert/strict"
import { test } from "node:test"
import createPneumatic, { model } from "../../examples/05-pneumatic.ts"
import { Axis, b, createEngine, u, type Chamber, type Vec3 } from "../../sdk/index.ts"

const AMBIENT = u.bar(1), CHARGED = u.bar(2.5), GAMMA = 1.4
const SETTLE = u.ms(200), EARLY = u.ms(6), HALF_PULSE = u.ms(10)
const PULSE_J = 4, Z = 2
const RELATIVE_ERROR = 1e-6, TRAVEL_TOLERANCE = u.mm(0.001), BALANCE = u.N(0.01)
const ORIGIN = [0,0,0] as const, OFFSET = [2,-4,7] as const
const CHARGE = { bore:24, initialLength:28, pressure:CHARGED, backPressure:AMBIENT,
  gamma:GAMMA, temperature:293.15 } as const
const LIMITS = [0,30] as const
const HEATED = {chargeBarAbs:0,heat:3,pulse:1}
const AXES = [...Object.values(Axis), [2,-3,4]] as const
const ALTERNATE_DAMPING=0.04

function near(actual:number, expected:number, tolerance = RELATIVE_ERROR * Math.abs(expected)) {
  assert.ok(Math.abs(actual-expected)<=tolerance, actual+" differs from "+expected)
}

test("chambers share the cutaway plane and provide a unit slide axis without changing the solver input", () => {
  for (const setting of [{}, HEATED]) {
    const study=createPneumatic()
    study.set(setting)
    const [stroke] = study.mechanism!.description.joints
    assert.deepEqual(stroke.axis, Axis.Z)
    assert.deepEqual(stroke.chamber!.base, ORIGIN)
    assert.deepEqual(stroke.chamber!.sliceNormal, Axis.NegY)
  }
  const {controls} = createPneumatic()
  const describe = (chamber: Chamber) => createEngine({
    controls, model,
    mechanism: ({cylinder, piston}) => ({joints:{
      stroke:b.joint.slide(cylinder, piston, {axis:Axis.Z.scale(3), limits:LIMITS, chamber}),
    }}),
  }).mechanism!.description
  const placed = describe({...CHARGE, base:OFFSET, sliceNormal:Axis.X.scale(5)})
  const [joint] = placed.joints
  assert.deepEqual(joint.axis, Axis.Z)
  assert.deepEqual(joint.chamber!.base, OFFSET)
  assert.deepEqual(joint.chamber!.sliceNormal, Axis.X)
  assert.deepEqual(placed.parameters, describe(CHARGE).parameters)
})

test("default chamber cuts are perpendicular to every slide direction", () => {
  const {cylinder,piston} = createPneumatic().resolve().parts
  for (const axis of AXES) {
    const joint = b.joint.slide(cylinder, piston, {axis, limits:LIMITS, chamber:CHARGE})
    const {base, sliceNormal} = joint.chamber!
    assert.deepEqual(base, ORIGIN)
    near(Math.hypot(...sliceNormal), 1)
    near(sliceNormal.reduce((dot,n,i) => dot + n*joint.axis[i], 0), 0, RELATIVE_ERROR)
  }
})

test("the acoustic housing follows the CAD barrel and validates custom wall properties", () => {
  const engine=createPneumatic()
  engine.set({bore:engine.controls.bore.max,initialLength:engine.controls.initialLength.min})
  const {barrel,foot}=engine.resolve().parts.cylinder.parts
  const housing=engine.mechanism!.description.joints[0].chamber!.housing!
  assert.equal(housing.radiusMM,engine.settings.bore/2)
  assert.equal(housing.lengthMM,barrel.depth)
  assert.equal(housing.capMM,foot.depth)
  assert.equal(housing.densityKgM3,barrel.mat!.density)
  assert.equal(housing.youngPa,barrel.mat!.youngsModulus)
  assert.equal(housing.poisson,barrel.mat!.poissonsRatio)
  const custom=b.housing(barrel.mat!,{...housing,capMaterial:foot.mat,dampingRatio:ALTERNATE_DAMPING})
  assert.equal(custom.dampingRatio,ALTERNATE_DAMPING)
  assert.ok(Object.isFrozen(custom) && Object.isFrozen(custom.capMaterial))
  for (const patch of [{thicknessMM:0},{lengthMM:Infinity},{radiusMM:-1},{capMM:NaN},
    {dampingRatio:1},{dampingRatio:0},{poisson:-1},{densityKgM3:u.kgPerM3(0)},
    {capMaterial:{...custom.capMaterial!,youngPa:u.Pa(0)}}]) {
    assert.throws(()=>b.chamber({...CHARGE,housing:{...custom,...patch}}),RangeError)
  }
})

test("malformed chamber vectors and oblique cuts are rejected", () => {
  const {cylinder,piston} = createPneumatic().resolve().parts
  const mount = (axis:Vec3, chamber:Chamber) => b.joint.slide(cylinder, piston, {axis, limits:LIMITS, chamber})
  for (const vector of [[0,1], [1,0,0,0], [NaN,1,0], [1,0,Infinity]]) {
    const invalid = vector as unknown as Vec3
    assert.throws(() => b.chamber({...CHARGE, base:invalid}), RangeError)
    assert.throws(() => b.chamber({...CHARGE, sliceNormal:invalid}), RangeError)
    assert.throws(() => mount(invalid, CHARGE), RangeError)
  }
  assert.throws(() => mount(ORIGIN, CHARGE), RangeError)
  assert.throws(() => mount(Axis.Z, {...CHARGE, sliceNormal:ORIGIN}), RangeError)
  assert.throws(() => mount(Axis.Z, {...CHARGE, sliceNormal:[0,1,1]}), RangeError)
})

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
  const engine = createPneumatic()
  engine.set(HEATED)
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
