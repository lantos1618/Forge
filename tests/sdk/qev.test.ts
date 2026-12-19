import assert from "node:assert/strict"
import { test } from "node:test"
import createQev, { cavityTop, exhaustDiameter, lift, lipTop, model, padDiameter,
  pilotBore, pilotDiameter, pilotLength, portSize, ramBase, ramBore, ramLength,
  seatZ, springLength, stroke } from "../../examples/07-qev.ts"
import { Axis, b, createEngine, u, type Mechanism, type QuickExhaustSpec,
  type Seconds, type ValvePassage } from "../../sdk/index.ts"

const ATM = u.bar(1), SUPPLY = u.bar(3), AIR_R = 287.05, INITIAL_K = 293.15, GAMMA = 1.4
const BACKEND = "FORGE_AIR_BACKEND", CPU = "cpu"
const ATM_BAR = 1, LOWER_SUPPLY_BAR = 2
const MAX_BAR = 300, MID_BAR = 60, FRACTIONAL_BAR = 60.25, BAR = "bar"
const CHARGE = u.ms(24), VENT_INTERVAL = u.ms(2)
const FILL = u.ms(80), CRACK = u.ms(0.3), OPEN = u.ms(0.8), RETURN = u.ms(30)
const MASS_TOL = 1e-14, VOLUME_TOL = 1e-15, FORCE_TOL = 1e-8, FLOW_TOL = 1e-11
const PRESSURE_TOL = u.Pa(5), FILL_TOL = u.bar(0.05), TRAVEL_TOL = u.mm(0.05)
const SPRING_TOL = u.N(0.3), SEAT_TOL = u.mm(0.02)
const MIN_TRAVEL = u.mm(0.8*stroke), BALANCE_TOL = u.mm(0.5)
const CUBIC_MM = 1e-9, RADIAL_SCALE = 2
const LIP_GAP = 0.5, STIFFNESS = u.NPerM(20000), DISCHARGE = 0.7
const FACE = "ram/face", ROD = "ram/rod", PAD = "shuttle/pad", LIP = "shuttle/lip"
const SEAT = "housing/exhaust/seat", GUIDE = "housing/actuator/guide"
const PASSAGE = "housing/manifold/passage", COIL = "returnSpring"
const area = (diameter: number) => Math.PI * (diameter/2)**2
const PILOT_AREA = area(u.mm(pilotBore)), RAM_AREA = area(u.mm(ramBore))
const ANNULAR_AREA = PILOT_AREA - area(u.mm(exhaustDiameter))

// Independently integrate the varying length between the two circular bores
// with midpoint slices across the square port. Only the section at y=0 has
// the exact length of the passage displayed in the cutaway.
const SLICES = 8192
function portVolume() {
  const dy = portSize/SLICES
  let volume = 0
  for (let i=0; i<SLICES; ++i) {
    const y = (i+0.5)*dy-portSize/2
    const start = Math.sqrt((pilotBore/2)**2-y*y)
    const end = ramBase[0]-Math.sqrt((ramBore/2)**2-y*y)
    volume += (end-start)*dy*portSize
  }
  return volume
}
const DEAD_MM3 = (area(pilotBore)-area(padDiameter))*(cavityTop-lipTop) + portVolume()

function near(actual: number, target: number, tolerance: number) {
  assert.ok(Math.abs(actual-target)<=tolerance, actual+" differs from "+target)
}

// Chamber mass, volume and force identities below require double precision.
// Slider and live pressure controls also run on the default selected backend.
function reference(name:string, run:()=>void) {
  test(name,()=>{
    const original = process.env[BACKEND]
    process.env[BACKEND] = CPU
    try { run() } finally {
      if (original===undefined) delete process.env[BACKEND]
      else process.env[BACKEND] = original
    }
  })
}

// Per-step mean flow must account for each chamber separately. A positive
// internal transfer leaves the pilot and enters the cylinder exactly once.
function advance(live: Mechanism, duration: Seconds) {
  const old = live.state().quickExhaust!
  const state = live.step(duration)
  const q = state.quickExhaust!, {pilot, cylinder} = state.joints
  near(q.pilotMass-old.pilotMass, duration*(q.inletFlow-q.ventFlow-q.transferFlow), MASS_TOL)
  near(q.cylinderMass-old.cylinderMass, duration*(q.transferFlow-q.exhaustFlow), MASS_TOL)
  near(q.pilotMass, pilot.pressure*pilot.volume/(AIR_R*pilot.temperature), MASS_TOL)
  near(q.cylinderMass, cylinder.pressure*cylinder.volume/(AIR_R*cylinder.temperature), MASS_TOL)
  const opening = Math.max(0,-pilot.position)
  near(pilot.volume, PILOT_AREA*(u.mm(pilotLength)-opening), VOLUME_TOL)
  near(cylinder.volume, RAM_AREA*(u.mm(ramLength)+cylinder.position)
    + DEAD_MM3*CUBIC_MM + ANNULAR_AREA*opening, VOLUME_TOL)
  near(cylinder.gasForce, RAM_AREA*(cylinder.pressure-ATM), FORCE_TOL)
  const outletLoad = (PILOT_AREA-ANNULAR_AREA)*((state.air?.outletPressure??ATM)-ATM)
  near(pilot.gasForce, PILOT_AREA*(pilot.pressure-ATM)-ANNULAR_AREA*(cylinder.pressure-ATM)-outletLoad, FORCE_TOL)
  return state
}

function select(live: Mechanism, supplying: boolean) {
  const before = live.state()
  live.setSupply(supplying)
  const after = live.state()
  const q = after.quickExhaust!
  assert.equal(q.supplying, supplying)
  assert.deepEqual(after.bodies,before.bodies)
  near(q.pilotMass,before.quickExhaust!.pilotMass,MASS_TOL)
  near(q.cylinderMass,before.quickExhaust!.cylinderMass,MASS_TOL)
  near(after.joints.pilot.pressure,before.joints.pilot.pressure,PRESSURE_TOL)
  near(after.joints.cylinder.pressure,before.joints.cylinder.pressure,PRESSURE_TOL)
  assert.equal(q.peakVentFlow,0)
  assert.equal(q.peakExhaustFlow,0)
  return q
}

reference("QEV seats, passage volumes, slide bindings and spring agree with the section geometry", () => {
  const engine = createQev()
  const names = engine.mesh().map(part=>part.path.join("/"))
  for (const path of [FACE,ROD,PAD,LIP,SEAT,GUIDE,PASSAGE,COIL]) assert.ok(names.includes(path),path)
  const {housing,shuttle,ram} = engine.resolve().parts
  assert.equal(shuttle.parts.pad.top, housing.parts.exhaust.parts.seat.bottom)
  assert.equal(shuttle.parts.pad.top, seatZ)
  assert.equal(ram.parts.face.bottom, ramLength)
  const live = engine.mechanism!
  const {quickExhaust:q, joints, coils} = live.description
  assert.ok(q)
  assert.equal(joints[q.pilot].name,"pilot")
  assert.equal(joints[q.cylinder].name,"cylinder")
  const pilotShell=joints[q.pilot].chamber!.housing!, ramShell=joints[q.cylinder].chamber!.housing!
  assert.equal(pilotShell.radiusMM,pilotBore/2)
  assert.equal(pilotShell.lengthMM,cavityTop)
  assert.equal(ramShell.radiusMM,ramBore/2)
  assert.equal(ramShell.lengthMM,housing.parts.actuator.parts.guide.bottom-ramBase[2])
  assert.equal(ramShell.capMM,housing.parts.foot.depth)
  assert.equal(q.supply,SUPPLY)
  assert.equal(q.exhaustBore,exhaustDiameter)
  assert.equal(q.inletBore,pilotDiameter)
  assert.equal(coils[0].freeLength,springLength)
  const [annulus, conduit] = q.passages
  assert.ok(annulus.followPilot && !annulus.square && conduit.square && !conduit.followPilot)
  assert.equal(annulus.base[2],lipTop)
  assert.equal(annulus.innerRadius,padDiameter/2)
  assert.equal(conduit.base[0]+conduit.length,ramBase[0]-ramBore/2)
  near(q.deadVolume, DEAD_MM3, VOLUME_TOL/CUBIC_MM)
  near(live.state().joints.cylinder.volume,RAM_AREA*u.mm(ramLength)+DEAD_MM3*CUBIC_MM,VOLUME_TOL)
})

reference("pilot pressure opens the lip, venting lifts the shuttle and the coil returns the ram twice", () => {
  const live = createQev().mechanism!
  const initial = live.state()
  assert.equal(initial.quickExhaust!.supplying,true)
  const charging = advance(live,CRACK)
  assert.ok(charging.quickExhaust!.inletFlow>0 && charging.quickExhaust!.transferFlow>0)
  assert.ok(charging.quickExhaust!.lipGap>0 && charging.quickExhaust!.lipGap<=u.mm(LIP_GAP))
  assert.ok(charging.joints.pilot.pressure>charging.joints.cylinder.pressure)
  const full = advance(live,u.s(FILL-CRACK))
  const ram = full.joints.cylinder
  near(full.joints.pilot.pressure,SUPPLY,FILL_TOL)
  near(ram.pressure,SUPPLY,FILL_TOL)
  near(full.joints.pilot.position,0,SEAT_TOL)
  assert.ok(ram.position>MIN_TRAVEL && ram.position<=u.mm(stroke)+TRAVEL_TOL)
  near(ram.position,full.coils.returnSpring.compression,TRAVEL_TOL)
  near(ram.gasForce,-ram.springForce,SPRING_TOL)
  const stress = full.coils.returnSpring.stress
  assert.ok(stress>0 && stress<live.description.coils[0].yieldStrength)
  const vent = select(live,false)
  assert.ok(vent.ventFlow>0 && vent.inletFlow===0)
  const opening = advance(live,OPEN)
  assert.ok(opening.joints.pilot.position < -SEAT_TOL && opening.joints.pilot.position >= -u.mm(lift)-TRAVEL_TOL)
  assert.ok(opening.joints.pilot.pressure<opening.joints.cylinder.pressure)
  assert.equal(opening.quickExhaust!.lipGap,0)
  assert.ok(opening.quickExhaust!.exhaustFlow>0 && opening.quickExhaust!.ventFlow>0)
  live.setSupply(false)
  assert.equal(live.state().quickExhaust!.peakExhaustFlow,opening.quickExhaust!.peakExhaustFlow)
  const returned = advance(live,u.s(RETURN-OPEN))
  const out = returned.quickExhaust!
  assert.ok(out.peakExhaustFlow>out.peakVentFlow && out.peakVentFlow>0)
  assert.ok(out.cylinderMass<full.quickExhaust!.cylinderMass)
  near(returned.joints.cylinder.pressure,ATM,PRESSURE_TOL)
  near(returned.joints.cylinder.position,0,TRAVEL_TOL)
  near(returned.coils.returnSpring.force,0,SPRING_TOL)
  assert.ok(select(live,true).inletFlow>0)
  const recharged = advance(live,FILL)
  near(recharged.joints.cylinder.pressure,SUPPLY,FILL_TOL)
  near(recharged.joints.pilot.position,0,SEAT_TOL)
  assert.ok(recharged.joints.cylinder.position>MIN_TRAVEL)
  select(live,false)
  const second = advance(live,RETURN)
  near(second.joints.cylinder.position,0,TRAVEL_TOL)
  assert.ok(second.quickExhaust!.peakExhaustFlow>second.quickExhaust!.exhaustFlow)
  live.reset()
  assert.deepEqual(live.state().quickExhaust,initial.quickExhaust)
})

test("the pressure slider uses bar directly, including fractional values and the upper limit", () => {
  const engine=createQev()
  const {unit,min,max,options}=engine.controls.supplyBarAbs
  assert.equal(unit,BAR)
  assert.equal(options,undefined)
  assert.equal(min,ATM_BAR)
  assert.equal(max,MAX_BAR)
  engine.set({supplyBarAbs:FRACTIONAL_BAR})
  assert.equal(engine.mechanism!.description.quickExhaust!.supply,u.bar(FRACTIONAL_BAR))
  for (const supplyBarAbs of [MID_BAR,MAX_BAR]) {
    engine.set({supplyBarAbs})
    const live=engine.mechanism!
    const charged=live.step(CHARGE)
    near(charged.joints.cylinder.pressure,u.bar(supplyBarAbs),FILL_TOL)
    live.setSupply(false)
    const vented=live.step(VENT_INTERVAL)
    assert.ok(vented.air!.boundaryMass>0 && vented.joints.cylinder.pressure<charged.joints.cylinder.pressure)
    assert.ok(vented.air!.field.every(Number.isFinite))
  }
  assert.throws(()=>engine.set({supplyBarAbs:MAX_BAR+1}),RangeError)
  assert.throws(()=>engine.set({supplyBarAbs:0}),RangeError)
  assert.equal(engine.settings.supplyBarAbs,MAX_BAR)
})

test("changing live supply preserves the mechanism and takes effect on the next inlet step", () => {
  const live=createQev().mechanism!
  live.step(CHARGE)
  live.setSupply(false)
  const paused=live.step(OPEN)
  live.setSupplyPressure(u.bar(MAX_BAR))
  assert.deepEqual(live.state(),paused)
  assert.throws(()=>live.setSupplyPressure(u.bar(0)))
  live.setSupply(true)
  const full=live.step(CHARGE)
  near(full.joints.pilot.pressure,u.bar(MAX_BAR),FILL_TOL)
  live.setSupplyPressure(u.bar(FRACTIONAL_BAR))
  live.reset()
  near(live.step(CHARGE).joints.pilot.pressure,u.bar(FRACTIONAL_BAR),FILL_TOL)
})

reference("an atmospheric supply leaves the ram at rest and an intermediate pressure gives a partial stroke", () => {
  const engine = createQev()
  engine.set({supplyBarAbs:ATM_BAR})
  const idle = advance(engine.mechanism!,FILL)
  // The unsupported shuttle falls under gravity, displacing pilot air
  // back through the inlet and drawing ambient air into the cylinder.
  assert.ok(idle.joints.pilot.position<0 && idle.quickExhaust!.inletFlow<0)
  assert.ok(idle.quickExhaust!.exhaustFlow<0)
  near(idle.joints.pilot.pressure,ATM,PRESSURE_TOL)
  // Intake through the open bore creates a small local pressure drop.
  const nozzle = idle.air!.outletPressure
  assert.ok(nozzle<ATM)
  near(idle.joints.cylinder.pressure,nozzle,PRESSURE_TOL)
  near(idle.joints.cylinder.gasForce,RAM_AREA*(nozzle-ATM),RAM_AREA*PRESSURE_TOL)
  near(idle.joints.cylinder.position,0,TRAVEL_TOL)
  engine.set({supplyBarAbs:LOWER_SUPPLY_BAR})
  const partial = advance(engine.mechanism!,FILL)
  near(partial.joints.cylinder.pressure,u.bar(2),FILL_TOL)
  const rate = engine.mechanism!.description.coils[0].rate
  near(partial.joints.cylinder.position,RAM_AREA*(u.bar(2)-ATM)/rate,BALANCE_TOL)
})

// Keep the model unchanged and perturb one valve parameter at a time. Register
// the joints in reverse order to exercise binding by object identity.
function variant(patch: Partial<QuickExhaustSpec>={}, prefilled=false) {
  const engine = createEngine({model,controls:b.inputs({}),mechanism:({housing,shuttle,ram})=>{
    const gas = {pressure:prefilled ? SUPPLY : ATM,backPressure:ATM,gamma:GAMMA,temperature:INITIAL_K,sliceNormal:Axis.NegY}
    const pilot = b.joint.slide(housing,shuttle,{axis:Axis.Z,limits:[-lift,0],
      chamber:{...gas,bore:pilotBore,initialLength:pilotLength}})
    const cylinder = b.joint.slide(housing,ram,{axis:Axis.Z,limits:[0,stroke],
      chamber:{...gas,bore:ramBore,initialLength:ramLength}})
    return {joints:{cylinder,pilot}, quickExhaust:{pilot,cylinder,supply:SUPPLY,
      inletBore:pilotDiameter,ventBore:pilotDiameter,exhaustBore:exhaustDiameter,
      maxLipGap:LIP_GAP,lipStiffness:STIFFNESS,discharge:DISCHARGE,...patch}}
  }})
  return engine.mechanism!
}

test("each bore sets its own flow area and the exhaust seat sets the seated force", () => {
  const ratio=RADIAL_SCALE**2
  const narrow = variant({inletBore:pilotDiameter/RADIAL_SCALE})
  const original = variant()
  near(narrow.state().quickExhaust!.inletFlow*ratio,original.state().quickExhaust!.inletFlow,FLOW_TOL)
  const full = variant({},true), reduced = variant({ventBore:pilotDiameter/RADIAL_SCALE},true)
  near(select(reduced,false).ventFlow*ratio,select(full,false).ventFlow,FLOW_TOL)
  const smaller = variant({exhaustBore:exhaustDiameter/RADIAL_SCALE},true)
  near(smaller.state().joints.pilot.gasForce*ratio,full.state().joints.pilot.gasForce,FORCE_TOL)
  assert.equal(original.description.quickExhaust!.deadVolume,0)
})

test("valve rejects foreign slides, impossible passages, nonphysical parameters and invalid selector values", () => {
  const {housing, shuttle} = model().parts
  const pilot = b.joint.slide(housing,shuttle,{axis:Axis.Z,limits:[-lift,0]})
  const passage:ValvePassage = {base:ramBase,axis:Axis.X,length:portSize,radius:portSize/2}
  assert.throws(()=>variant({pilot}),/distinct chamber slides/)
  for (const patch of [{supply:u.bar(0.5)},{inletBore:0},{exhaustBore:pilotBore},{ventBore:-1},
    {discharge:1.1},{maxLipGap:0},{lipStiffness:u.NPerM(0)},{deadVolume:Number.NaN}])
    assert.throws(()=>variant(patch),RangeError)
  for (const patch of [{length:0},{axis:Axis.NegY},{radius:0},{innerRadius:passage.radius},
    {square:true,innerRadius:1}])
    assert.throws(()=>variant({passages:[{...passage,...patch}]}),RangeError)
  const live=variant()
  assert.throws(()=>Reflect.apply(live.setSupply,live,[1]),/boolean/)
})
