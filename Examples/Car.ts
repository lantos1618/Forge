enum BodyID { Front = "Front", Rear = "Rear", Chassis = "Chassis", Ground = "Ground" }
const displays = { mass: "Wheel mass", unit: "g", inertia: "Inertia", height: "Chassis Y" } as const
const radius = slider(mm(35)).range(mm(20), mm(55)).step(mm(1))
const wheelSpec = { boreRatio: 0.25, width: mm(20), friction: {static: 0.9, dynamic: 0.7} }
const frame = { length: mm(240), height: mm(40), depth: mm(20), elevation: mm(102) }
const axle = { front: mm(90), rear: mm(-90), offset: mm(-30) }
const floorSpec = { length: mm(620), height: mm(20), depth: mm(100), elevation: mm(-10) }
const centre = mm(0)

const tread = material(Materials.Rubber).friction(wheelSpec.friction)
function wheel(id: BodyID, radius: Signal<Length>) {
  return circle(tread, radius).subtract(circle(radius.mul(wheelSpec.boreRatio)))
    .extrude(wheelSpec.width).name(id)
}
const front = wheel(BodyID.Front, radius)
const rear = wheel(BodyID.Rear, radius)
const chassis = rectangle(Materials.Aluminium, frame.length, frame.height)
  .extrude(frame.depth).position(centre, frame.elevation).name(BodyID.Chassis).draggable()
  .joint(Joint.Axle, front, {anchor:[axle.front, axle.offset]})
  .joint(Joint.Axle, rear, {anchor:[axle.rear, axle.offset]})

const ground = rectangle(Materials.Concrete, floorSpec.length, floorSpec.height)
  .extrude(floorSpec.depth).position(centre, floorSpec.elevation).fixed().name(BodyID.Ground)

const engine = createEngine()
engine.register(radius, gauge(front.mass).unit(displays.unit).label(displays.mass),
  graph(front.inertia).label(displays.inertia), graph(chassis.height).label(displays.height))
engine.scene([ground, chassis])
engine.pause()
