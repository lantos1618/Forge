import { native, type Body, type Scene } from "./Native.ts"
import { u, type ContactPair, type HingeJoint, type SlideJoint, type Seconds,
  type Solid3D, type FeatureMap, type Millimeters, type Node3D, type XY, type Vec3 } from "./ModelBuilders.ts"
import type { EncodedScene } from "./IrEncoder.ts"
import type { Model } from "./Studies.ts"

const BAD_BODY = "Expected distinct root bodies hinged and sliding on the same fixed frame"
const BAD_LINKS = "Declare the hinge and slide together in mechanism, without separate motion joints"
const BAD_PROFILE = "Contact requires a circular pin on the hinge and an uncut rectangular slider face"
const BAD_AXIS = "The slide must follow +X and its travel range must contain zero"
const BAD_SEAT = "The spring seat must be on the frame, opposite the slider and clear of its full stroke"
const BAD_RADIUS = "The spring radius must fit on both faces"
const AT = "at", DISK = "circle", BOX = "rect", FIX = "fix"
const MM = 1_000
const X = 0, Y = 1, Z = 2
type Solid = Solid3D<FeatureMap>

/** The hinge and slide share a ground. The selected solids supply collision
 * geometry and the spring endpoints come from the two opposing faces. */
export interface MechanismSpec {
  readonly hinge: HingeJoint
  readonly slide: SlideJoint
  readonly contact: ContactPair
  readonly seat: Solid
  readonly springRadius: Millimeters
}

export interface ParametersSI {
  pivotX: number; pivotY: number; rollerX: number; rollerY: number; radius: number
  minX: number; maxX: number; minY: number; maxY: number
  inertia: number; mass: number; minAngle: number; maxAngle: number
  minTravel: number; maxTravel: number; springRate: number; restTravel: number
  slideDamping: number; hingeDamping: number; friction: number; contactEnabled: number
}
export interface MechanismState {
  readonly angle: number
  readonly angularVelocity: number
  readonly travel: number
  readonly velocity: number
  readonly springForce: number
  readonly contactForce: number
  readonly contactTorque: number
  readonly gap: number
  readonly grabTorque: number
}

function base(solid: Solid) {
  let shape = solid.shape
  while (shape.op === AT) shape = shape.children[0]
  return shape.op
}

export function createMechanism(model: Model, spec: MechanismSpec, ir: EncodedScene,
                                scene: Scene, bodies: Readonly<Record<string, Body>>) {
  const { hinge, slide, contact: { roller, face }, seat, springRadius } = spec
  if (Object.keys(model.jointsMap).length) throw new Error(BAD_LINKS)
  const name = (node: Node3D) => {
    const entry = Object.keys(model.parts).find(key => model.parts[key] === node)
    if (entry === undefined) throw new Error(BAD_BODY)
    return entry
  }
  const lever = name(hinge.b), carriage = name(slide.b)
  const frame = name(hinge.a)
  const grounded = (n: Node3D) => model.constraints.some(c => c.kind === FIX && c.a === n)
  if (slide.a !== hinge.a || new Set([frame, lever, carriage]).size !== 3 ||
      !grounded(hinge.a) || grounded(slide.b) || grounded(hinge.b)) throw new Error(BAD_BODY)
  if (slide.axis[X] !== 1 || slide.axis[Y] || slide.axis[Z] || slide.limits[0] > 0 || slide.limits[1] < 0)
    throw new Error(BAD_AXIS)
  if (ir.location(roller).body !== ir.location(hinge.b).body || ir.location(face).body !== ir.location(slide.b).body ||
      base(roller) !== DISK || base(face) !== BOX) throw new Error(BAD_PROFILE)
  if (ir.location(seat).body !== ir.location(hinge.a).body || base(seat) !== BOX) throw new Error(BAD_SEAT)

  const [pivotX,pivotY] = hinge.pivot.map(x => u.mm(x))
  const bounds = (part: Solid) => {
    const {body,child} = ir.location(part)
    return scene.planar(body,child,pivotX,pivotY)
  }
  const pin = bounds(roller), block = bounds(face), support = bounds(seat)
  const [minX,minY,minZ] = block.low, [maxX,maxY,maxZ] = block.high
  const y = (minY+maxY)/2, z = (minZ+maxZ)/2
  const [minTravel,maxTravel] = slide.limits.map(x => u.mm(x))
  const radius = u.mm(springRadius)
  if (support.low[X] <= maxX+maxTravel) throw new Error(BAD_SEAT)
  if (!(radius > 0) || radius > Math.min(y-minY,z-minZ,y-support.low[Y],support.high[Y]-y,
      z-support.low[Z],support.high[Z]-z)) throw new Error(BAD_RADIUS)
  const parameters = Object.freeze({
    pivotX, pivotY, minX, minY, maxX, maxY,
    rollerX: (pin.low[X]+pin.high[X])/2, rollerY: (pin.low[Y]+pin.high[Y])/2,
    radius: (pin.high[X]-pin.low[X])/2, inertia: pin.moment, mass: bodies[carriage].mass,
    minAngle: hinge.limits[0], maxAngle: hinge.limits[1], minTravel, maxTravel,
    springRate: slide.spring?.rate ?? 0, restTravel: slide.spring?.freeLength ?? 0,
    slideDamping: slide.damping, hingeDamping: hinge.damping,
    friction: Math.sqrt(roller.mat!.friction * face.mat!.friction),
    contactEnabled: Number(pin.high[Z] > minZ && pin.low[Z] < maxZ),
  })
  const point = (x: number): Vec3 => Object.freeze([x*MM,y*MM,z*MM])
  const description = Object.freeze({
    lever, carriage, pivot: hinge.pivot, springStart: point(maxX), springEnd: point(support.low[X]),
    springRadius: slide.spring ? springRadius : 0, maxTravel: slide.limits[1], parameters,
  })
  const system = new native.Mechanism(parameters)
  return {
    description,
    grab: ([x,y]: XY) => system.grab(u.mm(x),u.mm(y)),
    drag: ([x,y]: XY) => system.drag(u.mm(x),u.mm(y)),
    release: () => system.release(),
    reset: () => system.reset(),
    step: (dt: Seconds) => system.step(dt),
    state: () => system.state(),
  }
}

export type Mechanism = ReturnType<typeof createMechanism>
export type MechanismDescription = Mechanism["description"]
