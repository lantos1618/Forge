import assert from "node:assert/strict"
import { test } from "node:test"
import createQev, { Exhaust, exhaustTop, Resolution } from "../../examples/07-qev.ts"
import { airCell, Solid3D, u, type AirState } from "../../sdk/index.ts"

const GRIDS = [3,2] as const
const FILL = u.ms(24), VENT = u.ms(2)
const CPU = "cpu", MASS_TOL = u.kg(1e-14), FP32_MASS_REL = 2e-6
const AMBIENT_TOL = u.Pa(1), MIN_RISE = u.bar(0.5)
// Probe positions in mm from the nozzle rim, away from solid boundaries.
const Z = 2, NECK = 3, CHAMBER = 18, LID = 33, ABOVE = 42, WALL = 12

function probe(air:AirState, height:number, radial=0) {
  const {first,width,spacing} = air.grid
  const centre = Math.floor(width/2)
  const z = Math.round((u.mm(exhaustTop+height)-first[Z])/spacing)
  return airCell(air,centre+Math.round(u.mm(radial)/spacing),centre,z)
}

function trial(airCellSize:number, exhaust:number) {
  const engine = createQev()
  engine.set({airCellSize,exhaust})
  const live = engine.mechanism!
  const charged = live.step(FILL)
  live.setSupply(false)
  const vented = live.step(VENT)
  const air = vented.air!
  assert.equal(air.grid.spacing,u.mm(GRIDS[airCellSize]))
  assert.equal(probe(air,NECK).solid,false)
  assert.equal(probe(air,CHAMBER,WALL).solid,true)
  assert.equal(probe(air,CHAMBER,-WALL).solid,true)
  assert.equal(probe(air,LID).solid,exhaust===Exhaust.closedReceiver)
  assert.ok(Math.abs(probe(charged.air!,CHAMBER).pressure-air.ambient)<AMBIENT_TOL)
  assert.ok(air.portMass>0 && vented.quickExhaust!.cylinderMass<charged.quickExhaust!.cylinderMass)
  const retained = air.mass-air.initialMass
  const tolerance = air.backend===CPU ? MASS_TOL : FP32_MASS_REL*air.initialMass
  assert.ok(Math.abs(retained-air.portMass+air.boundaryMass)<tolerance)
  return {air,retained,tolerance,cylinder:vented.joints.cylinder.pressure}
}

test("the receiver replaces the movable fixture and sits flush on the exhaust rim", () => {
  const engine = createQev()
  assert.equal(engine.settings.exhaust,Exhaust.free)
  assert.equal(engine.settings.resolution,Resolution.uniform)
  assert.ok("gate" in engine.resolve().parts)
  engine.set({exhaust:Exhaust.closedReceiver})
  const parts = engine.resolve().parts
  assert.ok(!("gate" in parts) && !("sheet" in parts))
  const housing = parts.housing.parts
  assert.ok("receiver" in housing)
  const cup = housing.receiver.parts
  assert.ok("lid" in cup && cup.lid instanceof Solid3D)
  assert.equal(cup.base.bottom,housing.exhaust.parts.rim.top)
  assert.equal(cup.shell.bottom,cup.base.top)
  assert.equal(cup.lid.bottom,cup.shell.top)
})

for (const [index,spacing] of GRIDS.entries()) {
  test(`adding the lid retains exhaust and raises back pressure on a ${spacing} mm grid`, () => {
    const open = trial(index,Exhaust.openReceiver)
    const closed = trial(index,Exhaust.closedReceiver)
    assert.ok(open.air.boundaryMass>0)
    assert.ok(Math.abs(closed.air.boundaryMass)<closed.tolerance)
    assert.ok(Math.abs(closed.retained-closed.air.portMass)<closed.tolerance)
    assert.ok(closed.retained>open.retained && closed.air.portMass<open.air.portMass)
    assert.ok(closed.cylinder>open.cylinder)
    assert.ok(closed.air.outletPressure-open.air.outletPressure>MIN_RISE)
    assert.ok(probe(closed.air,CHAMBER).pressure-probe(open.air,CHAMBER).pressure>MIN_RISE)
    assert.ok(Math.abs(probe(closed.air,ABOVE).pressure-closed.air.ambient)<AMBIENT_TOL)
  })
}
