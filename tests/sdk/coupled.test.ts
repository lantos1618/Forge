import assert from "node:assert/strict"
import { test } from "node:test"
import createQev, { stroke } from "../../examples/07-qev.ts"
import { u, type AirDiagnostics, type MechanismState } from "../../sdk/index.ts"

const BACKEND = "FORGE_AIR_BACKEND", CPU = "cpu", METAL = "metal", COUPLED = "coupled"
const DARWIN = "darwin", NO_DEVICE = "Requires a supported Metal device"
const UNAVAILABLE = /Metal air requested but no Metal device is available/
const BAR_ABS = 300, Z = 2
const STROKE_SAMPLE = u.ms(1), FILL = u.ms(24), PULSE = u.ms(2), VENT = u.ms(8)
const PRESSURE_REL = 0.05, PORT_MASS_REL = 0.02, FP32_MASS_REL = 2e-6, CPU_MASS_TOL = u.kg(1e-14)
const RAM_TOL = u.mm(1), SHEET_TOL = u.mm(2), MIN_LIFT = u.mm(1)
const CYLINDER = "cylinder", PILOT = "pilot", DISCHARGE = "discharged mass"
const HOLD_SAMPLES = 5, HELD_PRESSURE_TOL = u.Pa(5), HELD_POSITION_TOL = u.mm(0.001)

function create(backend:AirDiagnostics["backend"]) {
  const previous = process.env[BACKEND]
  process.env[BACKEND] = backend
  try {
    const engine = createQev()
    engine.set({supplyBarAbs:BAR_ABS})
    const live = engine.mechanism!
    assert.equal(live.state().air!.backend,backend)
    return live
  } finally {
    if (previous===undefined) delete process.env[BACKEND]
    else process.env[BACKEND] = previous
  }
}

// Probe the existing air-only backend so a broken coupled solver cannot
// turn this regression into a skip on a machine that has a working GPU.
function hasMetal() {
  if (process.platform!==DARWIN) return false
  try {
    create(METAL)
    return true
  } catch (error) {
    if (error instanceof Error && UNAVAILABLE.test(error.message)) return false
    throw error
  }
}

function relative(actual:number, expected:number, tolerance:number, label:string) {
  assert.ok(expected>0 && Math.abs(actual/expected-1)<=tolerance,
    `${label} measured ${actual}, expected ${expected} within ${tolerance*100}%`)
}

function cycle(backend:typeof CPU | typeof COUPLED) {
  const live = create(backend)
  const moving = live.step(STROKE_SAMPLE)
  const charged = live.step(u.s(FILL-STROKE_SAMPLE))
  live.setSupply(false)
  const pulse = live.step(PULSE)
  const vented = live.step(u.s(VENT-PULSE))

  for (const name of [CYLINDER,PILOT]) {
    assert.ok(moving.joints[name].pressure<charged.joints[name].pressure)
    assert.ok(charged.joints[name].pressure>pulse.joints[name].pressure)
    assert.ok(pulse.joints[name].pressure>vented.joints[name].pressure)
    relative(charged.joints[name].pressure,u.bar(BAR_ABS),PRESSURE_REL,name)
  }
  const travel = moving.joints.cylinder.position
  assert.ok(travel>0 && travel<charged.joints.cylinder.position)
  assert.ok(Math.abs(charged.joints.cylinder.position-u.mm(stroke))<=RAM_TOL)
  assert.ok(pulse.bodies.sheet.translation[Z]-charged.bodies.sheet.translation[Z]>MIN_LIFT)
  assert.ok(charged.quickExhaust!.cylinderMass>pulse.quickExhaust!.cylinderMass)
  assert.ok(pulse.quickExhaust!.cylinderMass>vented.quickExhaust!.cylinderMass)
  assert.ok(pulse.air!.portMass>0 && vented.air!.portMass>pulse.air!.portMass)
  assert.ok(vented.air!.boundaryMass>0)

  for (const state of [pulse,vented]) {
    const air = state.air!
    assert.equal(air.backend,backend)
    assert.ok(air.transportSteps>0 && state.quickExhaust!.exhaustFlow>0)
    const residual = air.mass-air.initialMass-air.portMass+air.boundaryMass
    const scale = Math.max(air.initialMass,air.portMass)
    assert.ok(Math.abs(residual)<(backend===CPU ? CPU_MASS_TOL : FP32_MASS_REL*scale))
    if (backend===COUPLED) {
      // Check batching by work counts, independent of GPU clock and wall time.
      assert.ok(air.contactSteps>0 && air.contactSteps<air.rigidSteps)
      assert.ok(air.submissions>0 && air.submissions<air.chamberSteps)
    }
  }
  return {moving,charged,pulse,vented}
}

function compare(reference:MechanismState, candidate:MechanismState) {
  for (const name of [CYLINDER,PILOT]) {
    relative(candidate.joints[name].pressure,reference.joints[name].pressure,PRESSURE_REL,name)
  }
  assert.ok(Math.abs(reference.joints.cylinder.position-candidate.joints.cylinder.position)<=RAM_TOL)
  assert.ok(Math.abs(reference.bodies.sheet.translation[Z]-candidate.bodies.sheet.translation[Z])<=SHEET_TOL)
}

test("a stationary ram at full charge gains no compression work across Metal batches", t=>{
  if (!hasMetal()) {
    t.skip(NO_DEVICE)
    return
  }
  const live = create(COUPLED)
  const full = live.step(FILL)
  const supply = u.bar(BAR_ABS)
  for (let i=0;i<HOLD_SAMPLES;++i) {
    const held = live.step(PULSE)
    assert.ok(Math.abs(held.joints.cylinder.position-full.joints.cylinder.position)<HELD_POSITION_TOL)
    assert.ok(Math.abs(held.joints.cylinder.pressure-supply)<HELD_PRESSURE_TOL)
    assert.ok(Math.abs(held.joints.pilot.pressure-supply)<HELD_PRESSURE_TOL)
    assert.equal(held.air!.portMass,full.air!.portMass)
  }
})

test("coupled Metal follows CPU ram travel, pressure, exhaust and sheet lift at 300 bar", t=>{
  if (!hasMetal()) {
    t.skip(NO_DEVICE)
    return
  }
  const cpu = cycle(CPU), gpu = cycle(COUPLED)
  compare(cpu.moving,gpu.moving)
  compare(cpu.charged,gpu.charged)
  compare(cpu.pulse,gpu.pulse)
  compare(cpu.vented,gpu.vented)
  relative(gpu.pulse.air!.portMass,cpu.pulse.air!.portMass,PORT_MASS_REL,DISCHARGE)
  relative(gpu.vented.air!.portMass,cpu.vented.air!.portMass,PORT_MASS_REL,DISCHARGE)
})
