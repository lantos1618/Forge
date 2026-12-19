import { native } from "./Native.ts"
import { u, type HingeJoint, type Joint, type SlideJoint, type Seconds, type Acceleration, type Kilograms,
  type Pascals, type Stiffness, type Millimeters, type Length, type Velocity,
  type MountedCoil, type CoilMethod,
  type Node3D, type XYZ, type Vec3 } from "./ModelBuilders.ts"
import type { EncodedScene } from "./IrEncoder.ts"
import type { Model } from "./Studies.ts"
import type { PressureField } from "./Systems.ts"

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
const AIR_GRID = {minWidth:7, maxWidth:63, minDepth:5, maxDepth:96, minBore:2, margin:1} as const
const BAD_OUTLET = `Expected positive air cell spacing in mm, odd width ${AIR_GRID.minWidth}–${AIR_GRID.maxWidth} and depth ${AIR_GRID.minDepth}–${AIR_GRID.maxDepth} cells`
const BAD_OUTLET_BORE = "The exhaust bore must span at least two cells and leave one cell of air on each side"
const BAD_OUTLET_AXIS = "Exhaust axis must be a nonzero finite direction"
const BAD_CELL = "Expected three integer cell coordinates inside the air grid"
const AIR_UNITS="Pa"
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
/** Outlet centre and cubic cell spacing in design-world mm. Cell counts are dimensionless. */
export interface AirOutlet {
  /** Allow smooth blocks of eight cells to merge on coupled Metal. */
  readonly adaptive?: boolean
  readonly origin: XYZ
  readonly axis: Vec3
  readonly spacing: Millimeters
  /** Odd number of cells across each transverse dimension. */
  readonly width: number
  /** Number of cells along the outlet axis. */
  readonly depth: number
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
  readonly outlet?: AirOutlet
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
/** World-space cell centre at (0,0,0) and spacing in metres. */
export interface AirGrid {
  readonly first: Vec3<Length>
  readonly axes: readonly [Vec3,Vec3,Vec3]
  readonly width: number
  readonly depth: number
  readonly spacing: Length
}
export interface AirDiagnostics {
  readonly backend: "cpu" | "metal" | "coupled"
  readonly device: string
  /** Accepted, non-idle acoustic passes and actual GPU submissions since reset. */
  readonly transportSteps: number
  readonly submissions: number
  /** Metal motion and chamber integrator steps, plus CPU contact updates since reset. */
  readonly rigidSteps: number
  readonly chamberSteps: number
  readonly contactSteps: number
  /** Sum of GPU command execution intervals, excluding host submission and wait overhead. */
  readonly gpuSeconds: Seconds
  readonly adaptive: boolean
  readonly leafCells: number
  readonly coarseCells: number
  readonly cellUpdates: number
  readonly uniformUpdates: number
  readonly remeshes: number
  /** Metal stage timestamps when FORGE_AIR_PROFILE=1. */
  readonly controllerSeconds: Seconds
  readonly transportSeconds: Seconds
  readonly bodySeconds: Seconds
  readonly grid: AirGrid
  readonly ambient: Pascals
  readonly outletPressure: Pascals
  /** Peak outlet pressure since reset. */
  readonly peakPressure: Pascals
  /** Current maximum speed anywhere in the grid. */
  readonly peakSpeed: Velocity
  /** Net mass through the valve into the grid since reset. */
  readonly portMass: Kilograms
  /** Net mass leaving through atmospheric boundaries since reset. */
  readonly boundaryMass: Kilograms
  readonly mass: Kilograms
  readonly initialMass: Kilograms
  readonly active: boolean
}
export const AirChannel = Object.freeze({pressure:0, velocityX:1, velocityY:2, velocityZ:3, density:4, stride:5})
export interface AirState extends AirDiagnostics {
  /** Interleaved Pa, world velocity in m/s and kg/m³. A solid cell contains only zeros.
   * Offset = AirChannel.stride * (x + width * (y + width * z)). */
  readonly field: Float32Array
}

/** Uniform pressure interface for connected studies. Coordinates follow
 * the outlet axes. Solid cells have no pressure reading. */
export function airPressure(air:Pick<AirState,"grid"|"field">):PressureField {
  const {width,depth}=air.grid
  return {shape:[width,width,depth],units:AIR_UNITS,pressure(x,y,z) {
    const cell=airCell(air,x,y,z)
    return cell.solid ? NaN : cell.pressure
  }}
}

/** Inspect a single grid cell. All returned values use world coordinates and SI units. */
export function airCell({grid,field}: Pick<AirState,"grid"|"field">, x:number, y:number, z:number) {
  const {first, axes, spacing, width, depth} = grid
  if (!Number.isInteger(x) || !Number.isInteger(y) || !Number.isInteger(z) ||
      x<0 || x>=width || y<0 || y>=width || z<0 || z>=depth) throw new RangeError(BAD_CELL)
  const i = AirChannel.stride * (x + width * (y + width * z))
  const [a,b,c] = axes
  const centre = (d:number) => u.m(first[d] + spacing * (x*a[d] + y*b[d] + z*c[d]))
  const density = u.kgPerM3(field[i+AirChannel.density])
  return {
    position:[centre(0),centre(1),centre(2)] as const,
    pressure:u.Pa(field[i+AirChannel.pressure]),
    velocity:[u.mPerS(field[i+AirChannel.velocityX]),u.mPerS(field[i+AirChannel.velocityY]),
              u.mPerS(field[i+AirChannel.velocityZ])] as const,
    density, solid:density===0,
  }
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
export interface NativeState<Field extends boolean = true> {
  readonly quickExhaust?: ValveState
  readonly air?: Field extends true ? AirState : AirDiagnostics
  readonly coils:readonly CoilState[]
  readonly bodies: readonly RigidState[]
  readonly joints: readonly JointState[]
  readonly contacts: readonly (Patch & {a:number; b:number; childA:number; childB:number})[]
}
export interface MechanismState<Field extends boolean = true> {
  readonly quickExhaust?: ValveState
  readonly air?: Field extends true ? AirState : AirDiagnostics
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

function outletSettings(outlet: AirOutlet, bore: Millimeters, parameters: number[]): AirOutlet {
  const {origin, spacing, width, depth} = outlet
  if (!Number.isFinite(spacing) || spacing<=0 ||
      !Number.isInteger(width) || width<AIR_GRID.minWidth || width>AIR_GRID.maxWidth || width%2===0 ||
      !Number.isInteger(depth) || depth<AIR_GRID.minDepth || depth>AIR_GRID.maxDepth)
    throw new RangeError(BAD_OUTLET)
  if (bore<AIR_GRID.minBore*spacing || bore>(width-2*AIR_GRID.margin)*spacing)
    throw new RangeError(BAD_OUTLET_BORE)
  const axis = unitAxis(outlet.axis,BAD_OUTLET_AXIS)
  parameters.push(...metres(origin), ...axis, u.mm(spacing), width, depth)
  if (outlet.adaptive) parameters.push(1)
  return Object.freeze({origin:Object.freeze([...origin] as const),axis,spacing,width,depth,
    ...(outlet.adaptive && {adaptive:true})})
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
  const outlet = valve.outlet === undefined ? undefined : outletSettings(valve.outlet,exhaustBore,parameters)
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
  const named = <Field extends boolean>(s: NativeState<Field>): MechanismState<Field> => ({
    ...(s.quickExhaust && {quickExhaust:s.quickExhaust}),
    ...(s.air && {air:s.air}),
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
      const {compression}=system.state(false).coils[i]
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
    setSupplyPressure: (pressure:Pascals) => system.setSupplyPressure(pressure),
    release: () => system.release(),
    reset: () => system.reset(),
    step: <Field extends boolean = true>(dt: Seconds, options?: {airField:Field}) =>
      named(system.step<Field>(dt,options?.airField)),
    state: <Field extends boolean = true>(options?: {airField:Field}) =>
      named(system.state<Field>(options?.airField)),
  }
}

export type Mechanism = ReturnType<typeof createMechanism>
export type MechanismDescription = Mechanism["description"]
