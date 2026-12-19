import assert from "node:assert/strict"
import { test } from "node:test"
import createQev, { exhaustTop, experiment, mechanism, model, outlet } from "../../examples/07-qev.ts"
import { AirChannel, airCell, Axis, b, createEngine, Mate, u,
  type AirOutlet, type AirState, type Mechanism } from "../../sdk/index.ts"

const FILL = u.ms(24), SAMPLE = u.ms(1), UNSEAL = u.ms(5)
const MASS_TOL = u.kg(1e-14), PRESSURE_TOL = u.Pa(1)
const X = 0, Y = 1, Z = 2
const PLATE = 14, FILM = 0.6, THICK = 5, CLEAR = -40, OFFSET = 6, GAP = 6
const HOLE_RADIUS = 3.5
const FINE = {...outlet, spacing:2, width:23, depth:28}
const CENTRE = Math.floor(outlet.width / 2), UNDER = 3, ABOVE = 5, EDGE = 2, BEYOND = 3
const GATE = "gate", HANDLE_X = -25, GATE_HANDLE_Z = exhaustTop + 0.5, DRAG_X = -16
const BACKEND = "FORGE_AIR_BACKEND", CPU = "cpu", METAL = "metal", COUPLED = "coupled"
const AUTO = "auto", DARWIN = "darwin"
const BAD_BACKEND = /FORGE_AIR_BACKEND must be auto, cpu, metal or coupled/
const UNAVAILABLE = /Metal air requested but no Metal device is available/
const UNSUPPORTED = /Coupled Metal requires independent fixed-frame slides/
const PIVOT_LIMITS = [u.deg(-45),u.deg(45)] as const
const NO_DEVICE = "Requires a supported Metal device"
const MAX_BAR = 300, GAMMA = 1.4
const CRITICAL_RATIO = (2/(GAMMA+1))**(GAMMA/(GAMMA-1))
const FP32_MASS_REL = 2e-6, FIELD_REL_RMS = 0.005, PORT_MASS_REL = 0.001
const SHEET_LIFT = u.mm(1), SHEET_TOL = u.mm(0.5)
const DROP_HEIGHT_MM = 10, DROP_INTERVAL = u.ms(5), AMBIENT_BAR = 1
const DROP_TOLERANCE = 0.15, DROP_SPEED = 9.80665 * DROP_INTERVAL
const DROP_DISTANCE = DROP_SPEED * DROP_INTERVAL / 2

// Backend selection happens when constructing or resetting a world. Don't
// leak an override to another test or to the caller's default configuration.
function withBackend<T>(backend:string|undefined, fn:()=>T):T {
  const original = process.env[BACKEND]
  const set = (value?:string) => {
    if (value===undefined) delete process.env[BACKEND]
    else process.env[BACKEND]=value
  }
  set(backend)
  try { return fn() } finally { set(original) }
}

// These geometry trials check the integrated discharge and closed-boundary
// mass against the double precision reference at 1e-14 kg.
function reference(name:string, run:()=>void) {
  test(name,()=>withBackend(CPU,run))
}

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
  // In the air-only Metal comparison the valve remains on the CPU.
  // The field and exterior flux reductions use single precision.
  const tolerance = air.backend===METAL
    ? FP32_MASS_REL*Math.max(air.initialMass,Math.abs(air.portMass)) : MASS_TOL
  assert.ok(Math.abs(residual)<tolerance, "Unaccounted gas in kg " + residual)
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

reference("blocking the nozzle raises back pressure, changes shuttle motion and retains cylinder gas", () => {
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

reference("a cut through a solid leaves a fluid passage through the actual hole", () => {
  const {late} = pulse(fixture(0,0,THICK,outlet,HOLE_RADIUS))
  const air = late.air!
  const through = airCell(air,CENTRE,CENTRE,UNDER)
  const wall = airCell(air,CENTRE+EDGE,CENTRE,UNDER)
  assert.ok(!through.solid && through.velocity[Z]>0 && air.boundaryMass>0)
  assert.ok(wall.solid && wall.density===0)
})

reference("air diverts in ±X and ±Y, then passes both edges of a suspended plate", () => {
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

reference("a thin face and a thick solid both seal, including on a finer grid", () => {
  for (const [thickness,grid] of [[THICK,outlet],[FILM,FINE]] as const) {
    const {late} = pulse(fixture(0,0,thickness,grid))
    assert.ok(Math.abs(late.air!.boundaryMass)<MASS_TOL)
    assert.ok(late.air!.outletPressure>u.bar(2))
  }
  const open = pulse(fixture(CLEAR,0,FILM,FINE))
  assert.ok(open.late.air!.outletPressure<u.bar(2))
  assert.ok(open.late.air!.boundaryMass>0)
})

// Lift the same paperboard clear of its rails, still fully inside the air grid.
// Early motion should be close to free fall. Full acoustic viscosity used to
// arrest the sheet at ~0.02 m/s even with no air jet and no solid contact.
for (const backend of [CPU, METAL, COUPLED]) test(`a loose sheet falls through still air on ${backend}`, t => {
  if (backend!==CPU && withBackend(AUTO,()=>createQev().mechanism!.state().air!.backend)===CPU) {
    t.skip(NO_DEVICE)
    return
  }
  const engine=createQev()
  engine.set({supplyBarAbs:AMBIENT_BAR,sheetLift:DROP_HEIGHT_MM})
  const live=withBackend(backend,()=>engine.mechanism!)
  live.setSupply(false)
  const {bodies,air,contacts}=live.step(DROP_INTERVAL)
  assert.equal(air!.backend,backend)
  assert.ok(!contacts.some(c=>c.a[0]==="sheet" || c.b[0]==="sheet"))
  assert.ok(Math.abs(-bodies.sheet.velocity[Z]/DROP_SPEED-1)<DROP_TOLERANCE)
  assert.ok(Math.abs(-bodies.sheet.translation[Z]/DROP_DISTANCE-1)<DROP_TOLERANCE)
  assert.ok(air!.peakSpeed>0)
  const residual=air!.mass-air!.initialMass-air!.portMass+air!.boundaryMass
  assert.ok(Math.abs(residual)<(backend===CPU ? MASS_TOL : FP32_MASS_REL*air!.initialMass))
})

reference("dragging a real slide away from a sealed outlet releases gas and lifts a loose sheet", () => {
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

test("coupled pressure survives obstruction, dragging and release across solver batches", t => {
  if (withBackend(AUTO,()=>createQev().mechanism!.state().air!.backend)===CPU) {
    t.skip(NO_DEVICE)
    return
  }
  const engine = createQev()
  engine.set({gateX:0})
  const live = withBackend(COUPLED,()=>engine.mechanism!)
  live.step(FILL)
  live.setSupply(false)
  live.step(SAMPLE)
  const shut = live.step(SAMPLE)
  assert.ok(shut.air!.outletPressure>u.bar(2))
  assert.ok(Math.abs(shut.air!.boundaryMass)<MASS_TOL)
  assert.ok(shut.quickExhaust!.exhaustFlow<0)
  live.grab(GATE,[HANDLE_X,0,GATE_HANDLE_Z])
  live.drag([HANDLE_X+DRAG_X,0,GATE_HANDLE_Z])
  const dragged = live.step(UNSEAL)
  live.release()
  const free = live.step(SAMPLE)
  assert.ok(dragged.bodies.gate.translation[X]<u.mm(-10))
  assert.ok(free.bodies.sheet.translation[Z]>SHEET_LIFT)
  assert.ok(free.air!.outletPressure<shut.air!.outletPressure)
  assert.ok(free.air!.rigidSteps>dragged.air!.rigidSteps)
  for (const {air} of [shut, dragged, free]) {
    const residual=air!.mass-air!.initialMass-air!.portMass+air!.boundaryMass
    assert.ok(Math.abs(residual)<FP32_MASS_REL*air!.initialMass)
  }
})

test("auto keeps hinged mechanisms on the CPU for motion and a forced coupled request fails", () => {
  const hinged = () => createEngine({
    controls:b.inputs({}), model:()=>experiment(0),
    mechanism:parts=>{
      const spec = mechanism(parts)
      const gate = b.joint.hinge(parts.housing,parts.gate,{
        axis:Axis.Y, pivot:[HANDLE_X,0,GATE_HANDLE_Z], limits:PIVOT_LIMITS,
      })
      return {...spec,joints:{...spec.joints,gate}}
    },
  }).mechanism!
  assert.throws(()=>withBackend(COUPLED,hinged),UNSUPPORTED)
  const regular = withBackend(AUTO,()=>createQev().mechanism!.state().air!)
  const air = withBackend(AUTO,hinged).step(SAMPLE).air!
  assert.equal(air.backend,regular.backend===CPU ? CPU : METAL)
  assert.equal(air.chamberSteps,0)
  assert.equal(air.rigidSteps,0)
  assert.ok(air.contactSteps>0)
})

test("invalid grids fail before solving", () => {
  for (const invalid of [{width:8}, {spacing:6}, {depth:0}]) {
    assert.throws(()=>fixture(CLEAR,0,FILM,{...outlet,...invalid}),RangeError)
  }
})

test("air backend selection is explicit, re-evaluated at reset and rejects unsupported requests", () => {
  const create = () => createQev().mechanism!
  assert.throws(()=>withBackend("unknown",create),BAD_BACKEND)
  const live = withBackend(CPU,create)
  const initial = live.state().air!
  assert.equal(initial.backend,CPU)
  assert.ok(initial.device.length>0)
  assert.equal(initial.transportSteps,0)
  assert.equal(initial.submissions,0)
  withBackend(AUTO,()=>live.reset())
  const automatic = live.state().air!
  assert.equal(automatic.backend,withBackend(undefined,create).state().air!.backend)
  if (automatic.backend===CPU) {
    assert.throws(()=>withBackend(METAL,create),UNAVAILABLE)
    assert.throws(()=>withBackend(COUPLED,create),UNAVAILABLE)
  } else {
    assert.equal(process.platform,DARWIN)
    assert.equal(automatic.backend,COUPLED)
    assert.ok(automatic.device.length>0 && automatic.device!==initial.device)
    assert.equal(withBackend(METAL,create).state().air!.device,automatic.device)
  }
  // Selection must survive a complete solve, including a switch to vent.
  const charged = live.step(FILL)
  live.setSupply(false)
  const vented = live.step(SAMPLE)
  const air = vented.air!
  assert.equal(air.backend,automatic.backend)
  assert.ok(air.transportSteps>0 && air.portMass>0 && air.boundaryMass>0)
  assert.ok(vented.joints.cylinder.pressure<charged.joints.cylinder.pressure)
  assert.equal(air.rigidSteps>0,air.backend===COUPLED)
  assert.equal(air.chamberSteps>0,air.backend===COUPLED)
  assert.equal(air.submissions>0,air.backend===COUPLED)
  withBackend(CPU,()=>live.reset())
  assert.deepEqual(live.state().air,initial)
})

// Normalise by the pressure perturbation and the vector velocity. Counting
// the ambient pressure as signal would hide errors in a weak plume.
function compareFields(cpu:AirState, metal:AirState) {
  const {pressure,velocityX,velocityY,velocityZ,density,stride} = AirChannel
  const a=cpu.field, b=metal.field
  assert.deepEqual(metal.grid,cpu.grid)
  assert.equal(a.length,b.length)
  let pressureError=0, pressureNorm=0, velocityError=0, velocityNorm=0
  for (let i=0;i<a.length;i+=stride) {
    assert.equal(a[i+density]===0,b[i+density]===0)
    if (!a[i+density]) continue
    assert.ok(a[i+density]>0 && b[i+density]>0 && a[i+pressure]>0 && b[i+pressure]>0)
    pressureError+=(a[i+pressure]-b[i+pressure])**2
    pressureNorm+=(a[i+pressure]-cpu.ambient)**2
    for (const axis of [velocityX,velocityY,velocityZ]) {
      velocityError+=(a[i+axis]-b[i+axis])**2
      velocityNorm+=a[i+axis]**2
    }
  }
  const pressureRms = Math.sqrt(pressureError/pressureNorm)
  const velocityRms = Math.sqrt(velocityError/velocityNorm)
  assert.ok(pressureRms<FIELD_REL_RMS,"Relative pressure RMS error " + pressureRms)
  assert.ok(velocityRms<FIELD_REL_RMS,"Relative velocity RMS error " + velocityRms)
}

test("air-only Metal resolves choked discharge and sheet motion at 300 bar, then reverse flow in a capped outlet", t => {
  if (process.platform!==DARWIN || withBackend(AUTO,()=>createQev().mechanism!.state().air!.backend)===CPU) {
    t.skip(NO_DEVICE)
    return
  }
  function discharge(backend:typeof CPU | typeof METAL) {
    const engine = createQev()
    engine.set({supplyBarAbs:MAX_BAR})
    const live = withBackend(backend,()=>engine.mechanism!)
    const {start,late} = pulse(live)
    const air = late.air!
    assert.equal(air.backend,backend)
    assert.equal(air.rigidSteps,0)
    assert.equal(air.chamberSteps,0)
    assert.ok(air.transportSteps>0)
    if (backend===CPU) assert.equal(air.submissions,0)
    else assert.ok(air.submissions>0 && air.submissions<=air.transportSteps)
    assert.ok(start.joints.cylinder.pressure>u.bar(MAX_BAR-1))
    assert.ok(air.peakPressure/late.joints.cylinder.pressure<CRITICAL_RATIO)
    assert.ok(air.portMass>0 && air.boundaryMass>0 && late.quickExhaust!.exhaustFlow>0)
    assert.ok(late.bodies.sheet.translation[Z]-start.bodies.sheet.translation[Z]>SHEET_LIFT)
    return late
  }
  const cpu = discharge(CPU), metal = discharge(METAL)
  compareFields(cpu.air!,metal.air!)
  assert.ok(Math.abs(metal.air!.portMass/cpu.air!.portMass-1)<PORT_MASS_REL)
  assert.ok(Math.abs(cpu.bodies.sheet.translation[Z]-metal.bodies.sheet.translation[Z])<SHEET_TOL)

  const {early,late} = pulse(withBackend(METAL,()=>fixture(0)))
  assert.equal(late.air!.backend,METAL)
  assert.ok(early.quickExhaust!.exhaustFlow>0 && late.quickExhaust!.exhaustFlow<0)
  assert.ok(late.air!.portMass<early.air!.portMass)
  assert.ok(Math.abs(late.air!.boundaryMass)<MASS_TOL)
})
