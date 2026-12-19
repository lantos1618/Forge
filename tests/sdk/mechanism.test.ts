import assert from "node:assert/strict"
import { test } from "node:test"
import createLever from "../../examples/04-lever.ts"
import { Axis, Mate, b, createEngine, u, definePlugin, type Mechanism, type MeshPart } from "../../sdk/index.ts"
import { session } from "../../sdk/viewer.ts"

const START = [0,90,30] as const
const PULL = [60,70,30] as const
const LIFT_BELOW_TOP = 4, LIFT_ABOVE_TOP = 6
const MISS = 36, LIMIT = 12, FULL = 30, SPRING_LENGTH = 58
const RETURN_SPRING = "returnSpring", BEAM = "beam", QUICK = "quick"
const QUICK_OPTION = 1, MATERIAL_G = 200e9/(2*(1+0.3))
const TORSIONAL_FACTOR = 8, DIAMETER_POWER = 4
const PLATE_GAP=20, PLATE_DEPTH=5, PLATE_SIZE=20, FREE_SPAN=22, PLATE_LIMITS=[-18,20] as const
const COMPRESS_Z=-30, LIFT_Z=40, SETTLE=u.ms(250)
const COIL_WIRE=0.7, COIL_TURNS=10, COIL_MEAN=8, GUIDE_DAMPING=u.NsPerM(3)
const HELD = u.ms(600), RETURN = u.ms(500), SAMPLE = u.ms(30)
const DISTANCE_TOLERANCE = u.mm(0.02)
const TOOL = "check-pose", ASSEMBLY_EXPORT = "3mf"
const LEVER = "lever", PIN = "lever/pin", SLIDER = "carriage", FRAME = "frame"
const XYZ = 3
const ALLOY = b.material({density:u.kgPerM3(2700), youngsModulus:u.GPa(69), poissonsRatio:0.33,
  yieldStrength:u.MPa(250), friction:0.2, restitution:0, color:"#125487"})

function near(actual: number, expected: number, tolerance:number=DISTANCE_TOLERANCE) {
  assert.ok(Math.abs(actual-expected)<tolerance, actual+" differs from "+expected)
}
function held(live: Mechanism) {
  live.grab(LEVER,START)
  live.drag(PULL)
  live.step(HELD)
  return live.step(SAMPLE)
}

test("the solver locates contact between the pin and carriage and the spring back-drives the hinge", () => {
  const engine = createLever()
  const live = engine.mechanism!
  const [coil] = live.description.coils
  near(engine.resolve().bodies.carriage.mass, 2700*u.mm(25)**2*u.mm(13))
  near(coil.end[0]-coil.start[0], SPRING_LENGTH)
  assert.throws(() => live.grab(FRAME,START))
  assert.deepEqual(live.step(SAMPLE).contacts,[])
  const compressed = held(live)
  const guide = compressed.joints.guide
  assert.ok(guide.position > u.mm(FULL-1) && guide.position < u.mm(FULL))
  near(guide.springForce,-coil.rate*guide.position)
  const wire=compressed.coils.returnSpring
  near(wire.force,-guide.springForce)
  near(wire.compression,guide.position)
  near(wire.span+wire.compression,u.mm(SPRING_LENGTH))
  assert.equal(coil.method, BEAM)
  assert.ok(wire.stress>u.MPa(900) && wire.stress<coil.yieldStrength)
  const field=live.wireStress(RETURN_SPRING)
  assert.equal(field[0].fraction,0)
  assert.equal(field.at(-1)?.fraction,1)
  assert.equal(Math.max(...field.flatMap(({inner,outer})=>[inner,outer])),wire.stress)
  assert.ok(new Set(field.map(s=>s.inner)).size>1)
  near(compressed.bodies.carriage.translation[0],guide.position)
  const contact = compressed.contacts.find(({a,b}) => [a.join("/"),b.join("/")].includes(PIN))
  assert.ok(contact && [contact.a[0],contact.b[0]].includes(SLIDER))
  near(Math.abs(contact.normal[0]),1,0.01)
  live.release()
  const returning = live.step(u.ms(5))
  assert.ok(returning.joints.guide.speed<0 && returning.joints.pivot.speed>0)
  live.step(RETURN)
  const free = live.step(SAMPLE)
  near(free.joints.guide.position, 0)
  assert.equal(free.contacts.length, 0)
  near(free.joints.guide.springForce, 0, 0.005)
  assert.ok(free.coils.returnSpring.stress<u.MPa(0.1))
  assert.ok(free.coils.returnSpring.peakStress>=wire.stress)
  live.reset()
  near(live.state().joints.pivot.position, 0)
  assert.equal(live.state().coils.returnSpring.peakStress,0)
})

test("changing the wire and calculation method rebuilds the native spring", () => {
  const engine=createLever()
  const expected=(d:number,D:number,n:number)=>MATERIAL_G*u.mm(d)**DIAMETER_POWER/(TORSIONAL_FACTOR*u.mm(D)**3*n)
  engine.set({springModel:QUICK_OPTION})
  const [wire]=engine.mechanism!.description.coils
  assert.equal(wire.method,QUICK)
  near(wire.rate,expected(wire.wireDiameter,wire.meanDiameter,wire.turns))
  engine.set({wireDiameter:1, turns:12, meanDiameter:9})
  const [thicker]=engine.mechanism!.description.coils
  near(thicker.rate,expected(1,9,12))
  assert.ok(thicker.rate>wire.rate && thicker.mass>wire.mass)
  const compressed=held(engine.mechanism!)
  assert.ok(compressed.joints.guide.position<u.mm(FULL-1))
  near(compressed.coils.returnSpring.force,thicker.rate*compressed.coils.returnSpring.compression)
  assert.throws(()=>engine.set({springModel:0.5}),RangeError)
  assert.throws(()=>engine.set({turns:7.5}),RangeError)
  assert.throws(()=>b.coil(ALLOY,{wireDiameter:2,meanDiameter:10,turns:10,freeLength:20}),RangeError)
})

test("an independent vertical coil preloads the plate, stops at solid height and lifts off", () => {
  const block=()=>b.rect(PLATE_SIZE,PLATE_SIZE).extrude(PLATE_DEPTH).material(ALLOY)
  const model=()=>b.assembly({wall:block().on(-PLATE_DEPTH),plate:block().on(PLATE_GAP)})
    .resolve(p=>[Mate.fix(p.wall)])
  const spring=b.coil(ALLOY,{wireDiameter:COIL_WIRE,meanDiameter:COIL_MEAN,turns:COIL_TURNS,freeLength:FREE_SPAN})
  const engine=createEngine({controls:b.inputs({}),model,mechanism:({wall,plate})=>({
    joints:{z:b.joint.slide(wall,plate,{axis:Axis.Z,limits:PLATE_LIMITS,damping:GUIDE_DAMPING})},
    coils:{compression:spring.between(plate,[0,0,PLATE_GAP],wall,[0,0,0])},
  })})
  const live=engine.mechanism!
  const [description]=live.description.coils
  const initial=live.state().coils.compression
  near(initial.force,description.rate*u.mm(FREE_SPAN-PLATE_GAP))
  live.grab("plate",[0,0,PLATE_GAP+PLATE_DEPTH])
  live.drag([0,0,COMPRESS_Z])
  const bound=live.step(SETTLE)
  assert.equal(bound.coils.compression.bound,true)
  near(bound.coils.compression.span,u.mm((COIL_TURNS+1)*COIL_WIRE))
  assert.ok(bound.joints.z.position>u.mm(PLATE_LIMITS[0]))
  assert.ok(bound.joints.z.springForce>initial.force)
  live.drag([0,0,LIFT_Z])
  const lifted=live.step(SETTLE).coils.compression
  assert.ok(lifted.span>u.mm(FREE_SPAN))
  assert.equal(lifted.force,0)
  assert.equal(lifted.stress,0)
  assert.equal(lifted.bound,false)
  assert.ok(lifted.peakStress>=bound.coils.compression.stress)
})

test("lifting the lever in Z clears the carriage without changing the XY sweep", () => {
  const engine = createLever()
  function pullAtHeight(leverLift:number) {
    engine.set({leverLift})
    const live = engine.mechanism!
    live.grab(LEVER, [START[0], START[1], START[2] + leverLift])
    live.drag([PULL[0], PULL[1], PULL[2] + leverLift])
    return live.step(HELD)
  }
  const low = pullAtHeight(LIFT_BELOW_TOP)
  assert.ok(low.joints.guide.position > u.mm(FULL-1))
  assert.ok(low.contacts.some(({a,b}) => [a.join("/"),b.join("/")].includes(PIN)))
  const high = pullAtHeight(LIFT_ABOVE_TOP)
  assert.ok(high.joints.pivot.position < low.joints.pivot.position)
  assert.deepEqual(high.contacts, [])
  near(high.joints.guide.position, 0)
  near(high.joints.guide.springForce, 0)
})

test("changing clearance and stroke alters contact and the physical stop", () => {
  const engine = createLever()
  engine.set({ clearance:MISS })
  const free = held(engine.mechanism!)
  assert.ok(free.joints.pivot.position < 0)
  assert.deepEqual(free.contacts,[])
  near(free.joints.guide.position,0)
  engine.set({ clearance:3, stroke:LIMIT })
  const atStop = held(engine.mechanism!)
  near(atStop.joints.guide.position, u.mm(LIMIT))
  near(atStop.joints.guide.springForce, -engine.mechanism!.description.coils[0].rate*u.mm(LIMIT), 0.01)
  assert.throws(() => engine.mechanism!.step(u.ms(0)), /duration/)
  const {frame,lever} = engine.resolve().parts
  assert.throws(() => b.joint.hinge(frame, lever, {axis:Axis.Z,pivot:START,limits:[u.deg(1),u.deg(2)]}), RangeError)
})

test("two unjointed solids fall along Z and only the solid above the rim collides", () => {
  const model = () => {
    const ring = b.circle(40).cut(b.circle(12)).extrude(4).material(ALLOY)
    const piece = () => b.rect(8,8).extrude(6).material(ALLOY)
    return b.assembly({ring,centre:piece().on(30),outer:piece().at(24,0,30)})
      .resolve(p => [Mate.fix(p.ring)])
  }
  const engine = createEngine({controls:b.inputs({}),model,
    mechanism: () => ({gravity:Axis.NegZ.scale(u.mPerS2(9.81))})})
  const live = engine.mechanism!
  live.step(u.ms(180))
  const {bodies,contacts} = live.step(SAMPLE)
  near(bodies.outer.translation[2], u.mm(-26))
  assert.ok(bodies.centre.translation[2] < u.mm(-190))
  assert.equal(contacts.length,1)
  assert.deepEqual([contacts[0].a[0],contacts[0].b[0]].sort(),["outer","ring"])
})

test("a different pivot axis moves the part out of XY and tools export its live 3D pose", async () => {
  const model = () => {
    const base = b.rect(10,10).extrude(3).material(ALLOY).on(-50)
    const flap = b.rect(40,15).extrude(4).material(ALLOY).at(20,0,-2)
    return b.assembly({base,flap}).resolve(p => [Mate.fix(p.base)])
  }
  const engine = createEngine({controls:b.inputs({}),model,
    mechanism: ({base,flap}) => ({joints:{
      axis:b.joint.hinge(base,flap,{axis:Axis.Y,pivot:[0,0,0],limits:[u.deg(-90),u.deg(90)]}),
    }})})
  const initial = engine.mesh()
  let output: readonly MeshPart[] = []
  const worker = session(engine,[definePlugin({
    id:TOOL, label:TOOL, scope:"assembly",
    run: ({parts}) => { output=parts; return TOOL },
  })])
  const scene = await worker({})
  assert.ok("mechanism" in scene)
  const live = engine.mechanism!
  assert.deepEqual(scene.mechanism,live.description)
  live.grab("flap",[35,0,0])
  live.drag([25,0,25])
  const current = live.step(HELD)
  near(current.joints.axis.position, -Math.PI/4,0.01)
  const pose = live.description.bodies.map(name=>current.bodies[name])
  await worker({tool:TOOL,pose})
  assert.equal(output.length,initial.length)
  assert.deepEqual(output[0],initial[0])
  for (const key of ["edges","triangles"] as const) {
    const input=initial[1][key], result=output[1][key]
    const alpha=current.joints.axis.position
    for(let j=0;j<input.length;j+=XYZ) {
      near(result[j],input[j]*Math.cos(alpha)+input[j+2]*Math.sin(alpha))
      near(result[j+1],input[j+1])
      near(result[j+2],-input[j]*Math.sin(alpha)+input[j+2]*Math.cos(alpha))
    }
  }
  await assert.rejects(worker({tool:TOOL,pose:[]}), /rigid transform/)
  assert.deepEqual(engine.mesh(),initial)
})

test("the lever exports in both resting and compressed poses", async () => {
  const engine=createLever()
  const worker=session(engine)
  const live=engine.mechanism!
  const state=held(live)
  const pose=live.description.bodies.map(name=>state.bodies[name])
  const relaxed=await worker({tool:ASSEMBLY_EXPORT})
  const compressed=await worker({tool:ASSEMBLY_EXPORT,pose})
  assert.ok("data" in relaxed && "data" in compressed)
  assert.notEqual(relaxed.data,compressed.data)
})
