import { native } from "./Native.ts"
import { u, type HingeJoint, type Joint, type Seconds, type Acceleration, type Millimeters,
  type Node3D, type XYZ, type Vec3 } from "./ModelBuilders.ts"
import type { EncodedScene } from "./IrEncoder.ts"
import type { Model } from "./Studies.ts"

const BAD_BODY = "Expected a root body of this assembly"
const BAD_PAIR = "A joint needs two different bodies, at least one movable"
const BAD_COIL = "A spring coil needs two distinct anchors and positive radius"
const BAD_POINT = "Expected three finite world coordinates in mm"
const BAD_LINKS = "Declare the live joints together in mechanism"
const BAD_GRAB = "Choose a movable root body"
const ASSEMBLY = "assembly", FIX = "fix", SLIDE = "slide", HINGE = "hinge", FIXED = "fixed"
const ZERO = [0,0,0] as const
const XYZ_LENGTH = 3
// Wire order matches cad::mechanism::Kind and readConfig in mechanism_config.hpp.
const KIND = { hinge: 0, slide: 1, fixed: 2 } as const
type LiveJoint = Joint | HingeJoint
export interface MechanismSpec {
  readonly joints?: Readonly<Record<string, LiveJoint>>
  readonly gravity?: Vec3<Acceleration>
  /** Optional display coils. Each endpoint follows its own rigid body. */
  readonly coils?: readonly {
    a: Node3D; b: Node3D; start: XYZ; end: XYZ; radius: Millimeters
  }[]
}

export interface RigidPose {
  readonly translation: Vec3
  readonly rotation: readonly [number,number,number,number]
}
export interface RigidState extends RigidPose {
  readonly velocity: Vec3
  readonly angularVelocity: Vec3
}
export interface JointState {
  readonly position: number
  readonly speed: number
  readonly springForce: number
}
interface Patch {
  readonly point: Vec3
  readonly normal: Vec3
  readonly depth: number
}
export interface NativeState {
  readonly bodies: readonly RigidState[]
  readonly joints: readonly JointState[]
  readonly contacts: readonly (Patch & {a:number; b:number; childA:number; childB:number})[]
}
export interface MechanismState {
  readonly bodies: Readonly<Record<string,RigidState>>
  readonly joints: Readonly<Record<string,JointState>>
  readonly contacts: readonly (Patch & { a: readonly string[]; b: readonly string[] })[]
}

function metres(v: XYZ): Vec3 {
  if (v.length !== XYZ_LENGTH || !v.every(Number.isFinite)) throw new RangeError(BAD_POINT)
  return [u.mm(v[0]),u.mm(v[1]),u.mm(v[2])]
}
function paths(node: Node3D, path: string[]): string[][] {
  if (node.kind !== ASSEMBLY) return [path]
  return Object.entries(node.parts).flatMap(([key,part]) => paths(part,[...path,key]))
}

export function createMechanism(model: Model, spec: MechanismSpec, ir: EncodedScene) {
  if (Object.keys(model.jointsMap).length) throw new Error(BAD_LINKS)
  const roots = Object.values(model.parts)
  const bodies = Object.keys(model.parts)
  const fixed = roots.map(node => model.constraints.some(m => m.kind === FIX && m.a === node))
  const children = roots.map((node,i) => paths(node,[bodies[i]]))
  const index = (node: Node3D) => {
    const i = roots.indexOf(node)
    if (i < 0) throw new Error(BAD_BODY)
    return i
  }
  const links = Object.entries(spec.joints ?? {})
  const joints = links.map(([name,j]) => ({ name, kind:j.kind, a:index(j.a), b:index(j.b) }))
  const parameters: number[] = [...(spec.gravity ?? ZERO)]
  for (const [i,[,j]] of links.entries()) {
    const {a,b} = joints[i]
    if (a===b || (fixed[a] && fixed[b])) throw new Error(BAD_PAIR)
    const axis = j.kind===FIXED ? ZERO : j.axis
    const pivot = j.kind===HINGE ? metres(j.pivot) : ZERO
    const limits = j.kind===FIXED ? [0,0] : j.kind===SLIDE ? j.limits.map(u.mm) : j.limits
    const damping = j.kind===FIXED ? 0 : j.damping
    const spring = j.kind===SLIDE ? j.spring : undefined
    parameters.push(KIND[j.kind],a,b,...axis,...pivot,...limits,damping,spring?.rate ?? 0,spring?.freeLength ?? 0)
  }
  const coils = (spec.coils ?? []).map(({a,b,start,end,radius}) => {
    const finish = metres(end)
    if (!(radius>0 && Number.isFinite(radius)) || metres(start).every((v,i)=>v===finish[i]))
      throw new Error(BAD_COIL)
    return {a:index(a),b:index(b),start,end,radius}
  })
  const system = new native.Mechanism(ir.bytes,new Float64Array(parameters))
  const description = Object.freeze({bodies,fixed,children,joints,coils,parameters,
    scene: Buffer.from(ir.bytes).toString("base64")})
  const named = (s: NativeState): MechanismState => ({
    bodies: Object.fromEntries(bodies.map((name,i) => [name,s.bodies[i]])),
    joints: Object.fromEntries(joints.map(({name},i) => [name,s.joints[i]])),
    contacts: s.contacts.map(({a,b,childA,childB,point,normal,depth}) =>
      ({a:children[a][childA], b:children[b][childB], point,normal,depth})),
  })
  return {
    description,
    grab: (name:string, world: XYZ) => {
      const i = bodies.indexOf(name)
      if (i<0 || fixed[i]) throw new Error(BAD_GRAB)
      system.grab(i,...metres(world))
    },
    drag: (world: XYZ) => system.drag(...metres(world)),
    release: () => system.release(),
    reset: () => system.reset(),
    step: (dt: Seconds) => named(system.step(dt)),
    state: () => named(system.state()),
  }
}

export type Mechanism = ReturnType<typeof createMechanism>
export type MechanismDescription = Mechanism["description"]
