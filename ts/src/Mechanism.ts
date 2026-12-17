import { native } from "./Native.ts"
import { u, type HingeJoint, type Joint, type SlideJoint, type Seconds, type Acceleration, type Kilograms,
  type Pascals, type Stiffness, type Millimeters, type Length, type Velocity,
  type MountedCoil, type CoilMethod,
  type Node3D, type XYZ, type Vec3 } from "./ModelBuilders.ts"
import type { EncodedScene } from "./IrEncoder.ts"
import type { Model } from "./Studies.ts"

const BAD_BODY = "Expected a root body of this assembly"
const BAD_PAIR = "A joint needs two different bodies, at least one movable"
const BAD_COIL = "A coil needs a unique name, two different root bodies and two distinct seats"
const BAD_VALVE_LINKS = "Quick exhaust requires two distinct chamber slides declared in joints"
const BAD_PILOT = "Pilot slide must retract from a closed exhaust seat at zero travel"
const BAD_SUPPLY = "Supply must be a positive absolute pressure at least as high as ambient"
const BAD_PASSAGES = "Expected positive bores and lip gap with an exhaust smaller than the pilot bore"
const BAD_PASSAGE_SIZE = "Expected positive passage length and radius with a smaller, nonnegative inner radius"
const BAD_PASSAGE_AXIS = "Passage axis must be nonzero and perpendicular to the cylinder slice normal"
const BAD_PASSAGE_FLAGS = "Passage flags must be boolean and a square passage has no inner radius"
const BAD_OUTLET = "Expected a nonnegative jet spread and positive range in mm"
const BAD_OUTLET_AXIS = "Exhaust axis must be a nonzero finite direction"
const BAD_HOUSING = "A world-space exhaust outlet requires a fixed pilot housing"
const PERPENDICULAR_TOLERANCE = 1e-8
const BAD_VALVE = "Expected positive lip stiffness, discharge in (0, 1] and nonnegative dead volume"
const QUICK_EXHAUST_TAG = -1
const CUBIC_MM_TO_CUBIC_M = 1e-9
const NO_COIL = "Unknown compression spring"
const METHOD = { quick:0, beam:1 } as const
const MILLIMETRES = 1000
const BAD_POINT = "Expected three finite world coordinates in mm"
const BAD_LINKS = "Declare the live joints together in mechanism"
const BAD_RATE = "Viewer timeScale must be positive and at most one"
const BAD_GRAB = "Choose a movable root body"
const ASSEMBLY = "assembly", FIX = "fix", SLIDE = "slide", HINGE = "hinge", FIXED = "fixed"
const ZERO = [0,0,0] as const
const XYZ_LENGTH = 3
// Wire order matches cad::mechanism::Kind and readConfig in mechanism_config.hpp.
const KIND = { hinge: 0, slide: 1, fixed: 2 } as const
type LiveJoint = Joint | HingeJoint
/** Viewer cutaway in design-world mm. The base follows the housing by default. */
export interface ValvePassage {
  readonly base: XYZ
  readonly axis: Vec3
  readonly length: Millimeters
  /** Outer radius, or half-width for a square passage. */
  readonly radius: Millimeters
  readonly innerRadius?: Millimeters
  readonly square?: boolean
  /** Move the base with the pilot, keeping the far end fixed. */
  readonly followPilot?: boolean
}
/** Fixed exhaust exit in design-world mm. Spread is radial growth per distance. */
export interface JetOutlet {
  readonly origin: XYZ
  readonly axis: Vec3
  readonly spread: number
  readonly range: Millimeters
}
export interface QuickExhaustSpec {
  readonly pilot: SlideJoint
  readonly cylinder: SlideJoint
  readonly supply: Pascals
  readonly inletBore: Millimeters
  readonly ventBore: Millimeters
  readonly exhaustBore: Millimeters
  readonly maxLipGap: Millimeters
  readonly lipStiffness: Stiffness
  readonly discharge: number
  /** Additional volume of the downstream passages in mm³. */
  readonly deadVolume?: number
  readonly passages?: readonly ValvePassage[]
  readonly outlet?: JetOutlet
}
export interface MechanismSpec {
  readonly timeScale?: number
  readonly joints?: Readonly<Record<string, LiveJoint>>
  readonly gravity?: Vec3<Acceleration>
  readonly coils?: Readonly<Record<string,MountedCoil>>
  readonly quickExhaust?: QuickExhaustSpec
}

export interface CoilDescription {
  readonly name:string; readonly a:number; readonly b:number
  readonly start:XYZ; readonly end:XYZ
  readonly wireDiameter:number; readonly meanDiameter:number; readonly turns:number
  readonly freeLength:number; readonly solidHeight:number; readonly method:CoilMethod
  readonly color:string; readonly yieldStrength:number; readonly mass:Kilograms; readonly rate:number
  readonly peakStressPerMetre:number
  readonly inner:readonly number[]; readonly outer:readonly number[]
}
export interface CoilState {
  readonly span:number; readonly compression:number; readonly force:number
  readonly stress:number; readonly peakStress:number; readonly bound:boolean
}
/** Mass flows in kg/s, gap in m and chamber masses in kg. */
export interface ValveState {
  /** Maximum outward substep rates since the last change of pilot connection, in kg/s. */
  readonly peakVentFlow: number
  readonly peakExhaustFlow: number
  readonly supplying: boolean
  readonly inletFlow: number
  readonly ventFlow: number
  readonly transferFlow: number
  readonly exhaustFlow: number
  readonly lipGap: Length
  readonly pilotMass: Kilograms
  readonly cylinderMass: Kilograms
}
/** World position in m, velocity in m/s and mass in kg. */
export interface JetPacket {
  readonly position: Vec3<Length>
  readonly velocity: Vec3<Velocity>
  readonly mass: Kilograms
}
export interface JetState {
  readonly packets: readonly JetPacket[]
  readonly emittedMass: Kilograms
  readonly hitMass: Kilograms
  readonly escapedMass: Kilograms
  /** Impulse transferred to bodies, in N·s. */
  readonly hitImpulse: number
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
  readonly pressure: number
  readonly temperature: number
  readonly volume: number
  readonly gasForce: number
  readonly heatAdded: number
  readonly position: number
  readonly speed: number
  readonly springForce: number
  readonly springTorque: number
  readonly stress: number
  readonly peakStress: number
}
interface Patch {
  readonly point: Vec3
  readonly normal: Vec3
  readonly depth: number
}
export interface NativeState {
  readonly quickExhaust?: ValveState
  readonly jet?: JetState
  readonly coils:readonly CoilState[]
  readonly bodies: readonly RigidState[]
  readonly joints: readonly JointState[]
  readonly contacts: readonly (Patch & {a:number; b:number; childA:number; childB:number})[]
}
export interface MechanismState {
  readonly quickExhaust?: ValveState
  readonly jet?: JetState
  readonly coils:Readonly<Record<string,CoilState>>
  readonly bodies: Readonly<Record<string,RigidState>>
  readonly joints: Readonly<Record<string,JointState>>
  readonly contacts: readonly (Patch & { a: readonly string[]; b: readonly string[] })[]
}

function metres(v: XYZ): Vec3 {
  if (!Array.isArray(v) || v.length !== XYZ_LENGTH || !v.every(Number.isFinite)) throw new RangeError(BAD_POINT)
  return [u.mm(v[0]),u.mm(v[1]),u.mm(v[2])]
}
function paths(node: Node3D, path: string[]): string[][] {
  if (node.kind !== ASSEMBLY) return [path]
  return Object.entries(node.parts).flatMap(([key,part]) => paths(part,[...path,key]))
}

function unitAxis(axis: Vec3, error: string): Vec3 {
  if (!Array.isArray(axis) || axis.length!==XYZ_LENGTH || !axis.every(Number.isFinite))
    throw new RangeError(error)
  const magnitude = Math.hypot(...axis)
  if (!Number.isFinite(magnitude) || magnitude===0) throw new RangeError(error)
  return Object.freeze([axis[0]/magnitude,axis[1]/magnitude,axis[2]/magnitude] as const)
}

function displayPassage(passage: ValvePassage, normal: Vec3) {
  const {base, axis, length, radius, innerRadius=0, square=false, followPilot=false}=passage
  if (!Array.isArray(base) || base.length!==XYZ_LENGTH || !base.every(Number.isFinite))
    throw new RangeError(BAD_POINT)
  if (![length,radius,innerRadius].every(Number.isFinite) ||
      length<=0 || radius<=0 || innerRadius<0 || innerRadius>=radius)
    throw new RangeError(BAD_PASSAGE_SIZE)
  if (typeof square!=="boolean" || typeof followPilot!=="boolean" || (square && innerRadius!==0))
    throw new RangeError(BAD_PASSAGE_FLAGS)
  const direction=unitAxis(axis,BAD_PASSAGE_AXIS)
  if (Math.abs(direction.reduce((sum,x,i)=>sum+x*normal[i],0))>PERPENDICULAR_TOLERANCE)
    throw new RangeError(BAD_PASSAGE_AXIS)
  return Object.freeze({base:Object.freeze([...base] as const),axis:direction,
    length,radius,innerRadius,square,followPilot})
}

function outletSettings(outlet: JetOutlet, parameters: number[]): JetOutlet {
  const {origin, spread, range} = outlet
  if (!Number.isFinite(spread) || spread<0 || !Number.isFinite(range) || range<=0)
    throw new RangeError(BAD_OUTLET)
  const axis = unitAxis(outlet.axis,BAD_OUTLET_AXIS)
  parameters.push(...metres(origin), ...axis, spread, u.mm(range))
  return Object.freeze({origin:Object.freeze([...origin] as const),axis,spread,range})
}

function valveSettings(valve: QuickExhaustSpec, links: readonly [string, LiveJoint][], parameters: number[]) {
  const {pilot, cylinder, supply, inletBore, ventBore, exhaustBore, maxLipGap,
    lipStiffness, discharge, deadVolume=0} = valve
  const pilotIndex = links.findIndex(([,joint]) => joint===pilot)
  const cylinderIndex = links.findIndex(([,joint]) => joint===cylinder)
  if (pilotIndex<0 || cylinderIndex<0 || pilotIndex===cylinderIndex ||
      pilot.kind!==SLIDE || cylinder.kind!==SLIDE || !pilot.chamber || !cylinder.chamber)
    throw new Error(BAD_VALVE_LINKS)
  if (pilot.limits[0]>=0 || pilot.limits[1]!==0) throw new RangeError(BAD_PILOT)
  if (!Number.isFinite(supply) || supply<=0 || supply<pilot.chamber.backPressure)
    throw new RangeError(BAD_SUPPLY)
  if (![inletBore, ventBore, exhaustBore, maxLipGap].every(n => Number.isFinite(n) && n>0) ||
      exhaustBore>=pilot.chamber.bore)
    throw new RangeError(BAD_PASSAGES)
  if (!Number.isFinite(lipStiffness) || lipStiffness<=0 ||
      !Number.isFinite(discharge) || discharge<=0 || discharge>1 ||
      !Number.isFinite(deadVolume) || deadVolume<0)
    throw new RangeError(BAD_VALVE)
  const normal=cylinder.chamber.sliceNormal
  const passages=Object.freeze((valve.passages ?? []).map(p=>displayPassage(p,normal)))
  // Optional suffix after all coil records. Native dimensions use SI.
  parameters.push(QUICK_EXHAUST_TAG, pilotIndex, cylinderIndex, supply,
    u.mm(inletBore), u.mm(ventBore), u.mm(exhaustBore), u.mm(maxLipGap),
    lipStiffness, discharge, deadVolume*CUBIC_MM_TO_CUBIC_M)
  const outlet = valve.outlet === undefined ? undefined : outletSettings(valve.outlet,parameters)
  return Object.freeze({pilot:pilotIndex, cylinder:cylinderIndex, supply, inletBore, ventBore,
    exhaustBore, maxLipGap, lipStiffness, discharge, deadVolume, passages, ...(outlet && {outlet})})
}

export function createMechanism(model: Model, spec: MechanismSpec, ir: EncodedScene) {
  const timeScale=spec.timeScale??1
  if (!(timeScale>0 && timeScale<=1)) throw new RangeError(BAD_RATE)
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
  const joints = links.map(([name,j]) => ({ name, kind:j.kind, a:index(j.a), b:index(j.b),
    ...(j.kind===SLIDE && j.chamber ? {axis:j.axis, chamber:j.chamber} : {}),
    ...(j.kind===HINGE && j.flexure ? {yieldStrength:j.flexure.material.yieldStrength} : {}) }))
  const parameters: number[] = [...(spec.gravity ?? ZERO),links.length]
  // A slide relative to ground has known travel in world mm. Include both
  // ends in the viewer fit so the first stroke stays in view.
  const travel:number[][][]=bodies.map(()=>[])
  for (const [i,[,j]] of links.entries()) {
    const {a,b} = joints[i]
    if (a===b || (fixed[a] && fixed[b])) throw new Error(BAD_PAIR)
    const axis = j.kind===FIXED ? ZERO : j.axis
    if (j.kind===SLIDE && (fixed[a] || fixed[b])) {
      const moving=fixed[a]?b:a, sign=fixed[a]?1:-1
      for (const limit of j.limits) travel[moving].push(axis.map(component=>component*limit*sign))
    }
    const pivot = j.kind===HINGE ? metres(j.pivot) : ZERO
    const limits = j.kind===FIXED ? [0,0] : j.kind===SLIDE ? j.limits.map(u.mm) : j.limits
    const damping = j.kind===FIXED ? 0 : j.damping
    const spring = j.kind===SLIDE ? j.spring : undefined
    const f=j.kind===HINGE ? j.flexure : undefined
    const c=j.kind===SLIDE ? j.chamber : undefined
    parameters.push(KIND[j.kind],a,b,...axis,...pivot,...limits,damping,spring?.rate ?? 0,spring?.freeLength ?? 0,
      u.mm(f?.width??0),u.mm(f?.thickness??0),u.mm(f?.length??0),f?.material.youngsModulus??0,
      u.mm(c?.bore??0),u.mm(c?.initialLength??0),c?.pressure??0,c?.backPressure??0,c?.gamma??0,
      c?.temperature??0,c?.heatJ??0,c?.heatDuration??0)
  }
  const wires = Object.entries(spec.coils ?? {}).map(([name,c]) => {
    const {a,b,start,end,material,wireDiameter,meanDiameter,turns,freeLength,method}=c
    const from=metres(start), to=metres(end)
    if (!name.trim() || bodies.includes(name) || a===b || from.every((v,i)=>v===to[i])) throw new Error(BAD_COIL)
    parameters.push(index(a),index(b),...from,...to,METHOD[method],u.mm(wireDiameter),u.mm(meanDiameter),
      turns,u.mm(freeLength),material.youngsModulus,material.poissonsRatio,material.density)
    return {name,a:index(a),b:index(b),start,end,wireDiameter,meanDiameter,turns,freeLength,method,
      color:material.color,yieldStrength:material.yieldStrength}
  })
  const quickExhaust = spec.quickExhaust === undefined ? undefined : valveSettings(spec.quickExhaust,links,parameters)
  if (quickExhaust?.outlet && !fixed[joints[quickExhaust.pilot].a]) throw new RangeError(BAD_HOUSING)
  const system = new native.Mechanism(ir.bytes,new Float64Array(parameters))
  const coils:CoilDescription[] = wires.map((wire,i) => {
    const {rate,mass,solidHeight,peakStressPerMetre,inner,outer}=system.coilProperties(i)
    return Object.freeze({...wire,rate,mass,solidHeight:solidHeight*MILLIMETRES,peakStressPerMetre,
      inner:Object.freeze([...inner]),outer:Object.freeze([...outer])})
  })
  const description = Object.freeze({bodies,fixed,children,joints,coils,parameters,timeScale,travel,
    ...(quickExhaust && {quickExhaust}),
    scene: Buffer.from(ir.bytes).toString("base64")})
  const named = (s: NativeState): MechanismState => ({
    ...(s.quickExhaust && {quickExhaust:s.quickExhaust}),
    ...(s.jet && {jet:s.jet}),
    coils: Object.fromEntries(coils.map(({name},i) => [name,s.coils[i]])),
    bodies: Object.fromEntries(bodies.map((name,i) => [name,s.bodies[i]])),
    joints: Object.fromEntries(joints.map(({name},i) => [name,s.joints[i]])),
    contacts: s.contacts.map(({a,b,childA,childB,point,normal,depth}) =>
      ({a:children[a][childA], b:children[b][childB], point,normal,depth})),
  })
  return {
    description,
    wireStress(name:string) {
      const i=coils.findIndex(coil=>coil.name===name)
      if (i<0) throw new Error(NO_COIL)
      const {compression}=system.state().coils[i]
      const {inner,outer}=coils[i]
      return inner.map((value,j)=>({fraction:j/(inner.length-1),inner:value*compression,outer:outer[j]*compression}))
    },
    grab: (name:string, world: XYZ) => {
      const i = bodies.indexOf(name)
      if (i<0 || fixed[i]) throw new Error(BAD_GRAB)
      system.grab(i,...metres(world))
    },
    drag: (world: XYZ) => system.drag(...metres(world)),
    setSupply: (supplying:boolean) => system.setSupply(supplying),
    release: () => system.release(),
    reset: () => system.reset(),
    step: (dt: Seconds) => named(system.step(dt)),
    state: () => named(system.state()),
  }
}

export type Mechanism = ReturnType<typeof createMechanism>
export type MechanismDescription = Mechanism["description"]
