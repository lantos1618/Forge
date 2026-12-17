import assert from "node:assert/strict"
import { test } from "node:test"
import createQev, { exhaustTop, mechanism, model, outlet } from "../examples/qev.ts"
import { airCell, b, createEngine, Mate, u, type AirOutlet, type AirState, type Mechanism } from "../src/index.ts"

const FILL = u.ms(24), SAMPLE = u.ms(1), UNSEAL = u.ms(5)
const MASS_TOL = u.kg(1e-14), PRESSURE_TOL = u.Pa(1)
const X = 0, Y = 1, Z = 2
const PLATE = 14, FILM = 0.6, THICK = 5, CLEAR = -40, OFFSET = 6, GAP = 6
const HOLE_RADIUS = 3.5
const FINE = {...outlet, spacing:2, width:23, depth:28}
const CENTRE = Math.floor(outlet.width / 2), UNDER = 3, ABOVE = 5, EDGE = 2, BEYOND = 3
const GATE = "gate", HANDLE_X = -25, GATE_HANDLE_Z = exhaustTop + 0.5, DRAG_X = -16

// No stand, slide, sheet, or object bindings in this scene. Only the CAD
// placement of an extra solid changes between the blockage trials.
function fixture(x:number, gap=0, thickness=FILM, grid:AirOutlet=outlet, holeRadius=0) {
  const parts = model().parts
  const blank = b.rect(PLATE,PLATE)
  const profile = holeRadius ? blank.cut(b.circle(holeRadius)) : blank
  const obstruction = profile.extrude(thickness).material(parts.ram.parts.face.mat!)
    .at(x,0,exhaustTop+gap)
  const scene = b.assembly({...parts,obstruction}).resolve(p => [Mate.fix(p.housing),Mate.fix(p.obstruction)])
  return createEngine({
    controls:b.inputs({}), model:()=>scene, mechanism: p => {
      const config = mechanism(p)
      return {...config,quickExhaust:{...config.quickExhaust,outlet:grid}}
    },
  }).mechanism!
}

function balance(air:AirState) {
  const residual = air.mass-air.initialMass-air.portMass+air.boundaryMass
  assert.ok(Math.abs(residual)<MASS_TOL, "Unaccounted gas in kg " + residual)
  return air
}

function pulse(live:Mechanism) {
  const start = live.step(FILL)
  live.setSupply(false)
  const early = live.step(SAMPLE)
  const late = live.step(SAMPLE)
  const discharged = SAMPLE*(early.quickExhaust!.exhaustFlow + late.quickExhaust!.exhaustFlow)
  const received = balance(late.air!).portMass-balance(start.air!).portMass
  assert.ok(Math.abs(received-discharged)<MASS_TOL)
  balance(early.air!)
  return {start,early,late}
}

test("blocking the nozzle raises back pressure, changes shuttle motion and retains cylinder gas", () => {
  const clear = pulse(fixture(CLEAR)), partial = pulse(fixture(OFFSET)), shut = pulse(fixture(0))
  for (const trial of [partial,shut]) {
    assert.ok(Math.abs(trial.start.joints.cylinder.pressure-clear.start.joints.cylinder.pressure)<PRESSURE_TOL)
    assert.ok(trial.early.joints.pilot.position<clear.early.joints.pilot.position)
  }
  const open = clear.late.air!, restricted = partial.late.air!, sealed = shut.late.air!
  assert.ok(open.outletPressure < restricted.outletPressure && restricted.outletPressure < sealed.outletPressure)
  assert.ok(open.boundaryMass > restricted.boundaryMass && restricted.boundaryMass > 0)
  assert.ok(Math.abs(sealed.boundaryMass)<MASS_TOL)
  assert.ok(sealed.portMass>0 && sealed.portMass<restricted.portMass)
  assert.ok(clear.late.joints.cylinder.pressure < partial.late.joints.cylinder.pressure)
  assert.ok(partial.late.joints.cylinder.pressure < shut.late.joints.cylinder.pressure)
  assert.ok(shut.late.quickExhaust!.exhaustFlow<0, "compressed air can flow back through the valve")
})

test("a cut through a solid leaves a fluid passage through the actual hole", () => {
  const {late} = pulse(fixture(0,0,THICK,outlet,HOLE_RADIUS))
  const air = late.air!
  const through = airCell(air,CENTRE,CENTRE,UNDER)
  const wall = airCell(air,CENTRE+EDGE,CENTRE,UNDER)
  assert.ok(!through.solid && through.velocity[Z]>0 && air.boundaryMass>0)
  assert.ok(wall.solid && wall.density===0)
})

test("air diverts in ±X and ±Y, then passes both edges of a suspended plate", () => {
  const open = pulse(fixture(CLEAR)).early.air!
  const plate = pulse(fixture(0,GAP)).early.air!
  const velocity = (a:AirState,x:number,y:number,z:number) => airCell(a,CENTRE+x,CENTRE+y,z).velocity
  for (const sign of [-1,1]) {
    assert.ok(sign*velocity(plate,sign*EDGE,0,UNDER)[X] > 10)
    assert.ok(sign*velocity(plate,0,sign*EDGE,UNDER)[Y] > 10)
    assert.ok(velocity(plate,sign*BEYOND,0,ABOVE)[Z] > 1)
    assert.ok(velocity(plate,0,sign*BEYOND,ABOVE)[Z] > 1)
  }
  assert.ok(velocity(open,0,0,ABOVE)[Z] > 10)
  assert.ok(Math.abs(velocity(plate,0,0,ABOVE)[Z]) < velocity(open,0,0,ABOVE)[Z]/4)
  assert.ok(plate.outletPressure > open.outletPressure)
})

test("a thin face and a thick solid both seal, including on a finer grid", () => {
  for (const [thickness,grid] of [[THICK,outlet],[FILM,FINE]] as const) {
    const {late} = pulse(fixture(0,0,thickness,grid))
    assert.ok(Math.abs(late.air!.boundaryMass)<MASS_TOL)
    assert.ok(late.air!.outletPressure>u.bar(2))
  }
  const open = pulse(fixture(CLEAR,0,FILM,FINE))
  assert.ok(open.late.air!.outletPressure<u.bar(2))
  assert.ok(open.late.air!.boundaryMass>0)
})

test("dragging a real slide away from a sealed outlet releases gas and lifts a loose sheet", () => {
  const engine = createQev()
  engine.set({gateX:0})
  const live = engine.mechanism!
  const index = live.description.bodies.indexOf("sheet")
  assert.ok(index>=0 && !live.description.fixed[index])
  assert.ok(live.description.joints.every(j=>j.a!==index && j.b!==index))
  const initial = live.state().air!
  const {late} = pulse(live)
  assert.ok(Math.abs(late.air!.boundaryMass)<MASS_TOL)
  assert.ok(Math.abs(late.bodies.sheet.translation[Z])<u.mm(0.01))
  live.grab(GATE,[HANDLE_X,0,GATE_HANDLE_Z])
  live.drag([HANDLE_X+DRAG_X,0,GATE_HANDLE_Z])
  const open = live.step(UNSEAL)
  live.release()
  assert.ok(open.bodies.gate.translation[X] < u.mm(-10))
  assert.ok(open.bodies.sheet.translation[Z] > u.mm(1))
  assert.ok(balance(open.air!).boundaryMass>0 && open.air!.outletPressure < late.air!.outletPressure)
  live.reset()
  assert.deepEqual(live.state().air,initial)
})

test("invalid grids fail before solving", () => {
  for (const invalid of [{width:8}, {spacing:6}, {depth:0}]) {
    assert.throws(()=>fixture(CLEAR,0,FILM,{...outlet,...invalid}),RangeError)
  }
})
