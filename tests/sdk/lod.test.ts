import assert from "node:assert/strict"
import { test } from "node:test"
import createQev, { Exhaust, exhaustTop, Resolution } from "../../examples/07-qev.ts"
import { AirChannel, u, type AirState, type Mechanism } from "../../sdk/index.ts"

const BACKEND = "FORGE_AIR_BACKEND", CPU = "cpu", COUPLED = "coupled"
const NO_DEVICE = "Requires a supported Metal device", DARWIN = "darwin"
const UNAVAILABLE = /Metal air requested but no Metal device is available/
const FILL = u.ms(24), VENT = u.ms(2), DRAG = u.ms(5), RELEASE = u.ms(1)
const MAX_BAR = 300, FINE_GRID = 1, CHILDREN = 2**3
const CPU_MASS_TOL = u.kg(1e-14), GPU_MASS_REL = 2e-6, PORT_REL = 0.02, PRESSURE_REL = 0.05
const RAM_TOL = u.mm(1), SHEET_TOL = u.mm(2), MIN_LIFT = u.mm(1)
const GATE = "gate", HANDLE = [-25,0,exhaustTop+0.5] as const, TRAVEL = 16, Z = 2
type Settings = Parameters<ReturnType<typeof createQev>["set"]>[0]

function setup(backend:typeof CPU | typeof COUPLED, settings:Settings={}) {
  const previous = process.env[BACKEND]
  process.env[BACKEND] = backend
  try {
    const engine = createQev()
    engine.set({resolution:Resolution.adaptive,...settings})
    const live = engine.mechanism!
    const air = live.state().air!
    assert.equal(air.backend,backend)
    assert.equal(air.adaptive,backend===COUPLED && engine.settings.resolution===Resolution.adaptive)
    return live
  } finally {
    if (previous===undefined) delete process.env[BACKEND]
    else process.env[BACKEND]=previous
  }
}

function gpu(name:string, run:()=>void) {
  test(name,t=>{
    if (process.platform!==DARWIN) return t.skip(NO_DEVICE)
    try { run() } catch (error) {
      if (error instanceof Error && UNAVAILABLE.test(error.message)) return t.skip(NO_DEVICE)
      throw error
    }
  })
}

function check(air:AirState) {
  const residual = air.mass-air.initialMass-air.portMass+air.boundaryMass
  const tolerance = air.backend===CPU ? CPU_MASS_TOL : GPU_MASS_REL*Math.max(air.initialMass,air.portMass)
  assert.ok(Math.abs(residual)<tolerance)
  // Every coarse leaf must account for eight fluid cells in the output field.
  let fluid = 0
  for (let i=AirChannel.density;i<air.field.length;i+=AirChannel.stride) if (air.field[i]>0) fluid++
  assert.equal(fluid,air.leafCells+(CHILDREN-1)*air.coarseCells)
  assert.ok(air.field.every(Number.isFinite))
}

function pulse(live:Mechanism) {
  const filled = live.step(FILL)
  live.setSupply(false)
  const vented = live.step(VENT)
  const air = vented.air!
  check(air)
  assert.ok(air.portMass>0 && air.cellUpdates>0)
  assert.ok(vented.joints.cylinder.pressure<filled.joints.cylinder.pressure)
  if (air.adaptive) {
    assert.ok(filled.air!.coarseCells>0 && air.remeshes>filled.air!.remeshes)
    assert.ok(air.cellUpdates<air.uniformUpdates)
  } else {
    assert.equal(air.remeshes,0)
    assert.equal(air.cellUpdates,air.uniformUpdates)
  }
  return vented
}

test("CPU preserves the adaptive request but reports uniform transport",()=>{
  const live = setup(CPU)
  assert.equal(live.description.quickExhaust!.outlet!.adaptive,true)
  const air = pulse(live).air!
  assert.equal(air.coarseCells,0)
  assert.ok(air.boundaryMass>0)
})

gpu("adaptive transport preserves discharge and sheet motion at 300 bar",()=>{
  const settings = {supplyBarAbs:MAX_BAR,airCellSize:FINE_GRID}
  const ref = pulse(setup(COUPLED,{...settings,resolution:Resolution.uniform}))
  const lod = pulse(setup(COUPLED,settings))
  assert.deepEqual(lod.air!.grid,ref.air!.grid)
  assert.ok(Math.abs(lod.air!.portMass/ref.air!.portMass-1)<PORT_REL)
  assert.ok(Math.abs(lod.joints.cylinder.pressure/ref.joints.cylinder.pressure-1)<PRESSURE_REL)
  assert.ok(Math.abs(lod.joints.cylinder.position-ref.joints.cylinder.position)<RAM_TOL)
  assert.ok(lod.bodies.sheet.translation[Z]>MIN_LIFT && lod.air!.boundaryMass>0)
  assert.ok(Math.abs(lod.bodies.sheet.translation[Z]-ref.bodies.sheet.translation[Z])<SHEET_TOL)
})

gpu("adaptive geometry retains air in a closed receiver and vents through the open one",()=>{
  const open = pulse(setup(COUPLED,{exhaust:Exhaust.openReceiver})).air!
  const closed = pulse(setup(COUPLED,{exhaust:Exhaust.closedReceiver})).air!
  assert.ok(Math.abs(closed.boundaryMass)<GPU_MASS_REL*closed.initialMass)
  assert.ok(open.boundaryMass>0 && open.portMass>closed.portMass)
  assert.ok(closed.outletPressure>open.outletPressure)
})

gpu("grabbing the gate expands coarse cells and releasing it restores adaptive updates",()=>{
  const live = setup(COUPLED,{gateX:0})
  const sealed = pulse(live).air!
  live.grab(GATE,HANDLE)
  live.drag([HANDLE[0]-TRAVEL,HANDLE[1],HANDLE[Z]])
  const held = live.step(DRAG).air!
  live.release()
  const free = live.step(RELEASE).air!
  check(held)
  check(free)
  assert.equal(held.coarseCells,0)
  assert.equal(held.rigidSteps,sealed.rigidSteps)
  assert.equal(held.cellUpdates-sealed.cellUpdates,held.uniformUpdates-sealed.uniformUpdates)
  assert.ok(held.boundaryMass>0 && held.outletPressure<sealed.outletPressure)
  assert.ok(free.remeshes>held.remeshes && free.coarseCells>0)
  assert.ok(free.cellUpdates-held.cellUpdates<free.uniformUpdates-held.uniformUpdates)
})
