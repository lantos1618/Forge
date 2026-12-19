import { Axis, u, type Damping, type Density, type Length, type Millimeters, type Scalar,
  type Pascals, type Radians, type RotaryDamping, type Seconds, type Stiffness, type Vec3 } from "./Units.ts"
import { physics, stress, optimize } from "./Studies.ts"
import { housing, validatedHousing, type Housing } from "./Housing.ts"

export * from "./Units.ts"
export * from "./Studies.ts"
export type { Housing } from "./Housing.ts"

const FNV_OFFSET = 14695981039346656037n
const FNV_PRIME = 1099511628211n
const TAG_BITS = 64
const COLOR = /^#[0-9a-f]{6}$/i
const FACE_NORMALS = Object.freeze({
  left: Axis.NegX, right: Axis.X, back: Axis.NegY, front: Axis.Y,
  bottom: Axis.NegZ, top: Axis.Z,
})
const ROOT = 1n
const NO_DAMPING = u.NsPerM(0)
const NO_ROTARY_DAMPING = u.NmsPerRad(0)
const INVALID_HINGE = "Expected a nonzero hinge axis, limits within ±π containing zero and nonnegative damping"
const INVALID_OPTIONS = "Expected distinct, nonempty option labels and a valid initial index"
const INVALID_COUNT = "Expected integer input, minimum and maximum"
const INVALID_RANGE = "Default value outside input range"
const MM = "mm", BAR = "bar"
const INVALID_GAS = "Expected a positive chamber, absolute pressures, gamma > 1, Kelvin temperature and timed nonnegative heat"
const INVALID_TRAVEL = "The travel limits must leave a positive gas volume"
const INVALID_SLIDE = "Invalid slide axis, limits or damping"
const INVALID_BASE = "Expected a chamber base in world millimetres"
const INVALID_NORMAL = "Expected a nonzero chamber slice normal perpendicular to the slide axis"
const PERPENDICULAR_TOLERANCE = 1e-8
const ORIGIN = [0, 0, 0] as const
const INVALID_COIL = "Expected a round compression coil with positive free pitch clearance and 1–128 whole turns"
const MAX_COIL_TURNS = 128
const COUNT = "count", CHOICE = "choice", BEAM = "beam", QUICK = "quick"
const SKETCH = "sketch"
const JOINT_ERROR = "Joint endpoints must be distinct parts of this assembly"
const CONSTRAINT_ERROR = "Mate references must belong to this assembly"
const REF_ERROR = "Exposed features must belong to the solid"
const GRID_ERROR = "Grid counts must be positive integers and spans nonnegative"
const RECT = "rect"
const ROUND_SOURCE_ERROR = "Round requires a plain rectangle before transforms or booleans"
const ROUND_RADIUS_ERROR = "Corner radius must be positive and fit both sides"

// Unbound sketches get local identity. Assembly instances get deterministic
// path IDs independent of dimensions, sibling order and previous builds.
let nextLocal = ROOT
const localTag = () => ++nextLocal
const encoder = new TextEncoder()
function key(parent: bigint, name: string): bigint {
  let hash = FNV_OFFSET
  for (const byte of encoder.encode(name)) hash = BigInt.asUintN(TAG_BITS, (hash ^ BigInt(byte)) * FNV_PRIME)
  for (let shift = 0n; shift < BigInt(TAG_BITS); shift += 8n) {
    parent = BigInt.asUintN(TAG_BITS, (parent ^ ((hash >> shift) & 255n)) * FNV_PRIME)
  }
  return parent
}

function finite(...numbers: number[]) {
  if (!numbers.every(Number.isFinite)) throw new RangeError("Expected finite values")
}
function positive(...numbers: number[]) {
  finite(...numbers)
  if (numbers.some(x => x <= 0)) throw new RangeError("Expected positive values")
}

export interface Input {
  readonly unit: typeof MM | typeof BAR | typeof COUNT | typeof CHOICE
  readonly options?: readonly string[]
  readonly value: Scalar
  readonly min: Scalar
  readonly max: Scalar
  range(min: Scalar, max: Scalar): Input
}
export type Controls = Readonly<Record<string, Input>>
export type Infer<C extends Controls> = { -readonly [K in keyof C]: Scalar }

function continuous(unit:typeof MM | typeof BAR) {
  return function input(value:Scalar, min:Scalar = -Number.MAX_VALUE, max:Scalar = Number.MAX_VALUE): Input {
    finite(value, min, max)
    if (value < min || value > max) throw new RangeError(INVALID_RANGE)
    return Object.freeze({unit, value, min, max,
      range: (lo:Scalar, hi:Scalar) => input(value,lo,hi)})
  }
}
const mm = continuous(MM), bar = continuous(BAR)

function count(value:number, min=1, max=MAX_COIL_TURNS): Input {
  if (![value,min,max].every(Number.isSafeInteger)) throw new RangeError(INVALID_COUNT)
  return Object.freeze({ ...mm(value,min,max), unit:COUNT,
    range: (lo:number,hi:number) => count(value,lo,hi) })
}
function choice(labels:readonly string[], initial=0): Input {
  if (!labels.length || labels.some(v=>!v.trim()) || new Set(labels).size!==labels.length)
    throw new RangeError(INVALID_OPTIONS)
  return Object.freeze({ ...count(initial,0,labels.length-1), unit:CHOICE,
    options:Object.freeze([...labels]), range: () => { throw new RangeError(INVALID_OPTIONS) } })
}

export interface Material {
  readonly density: Density
  readonly youngsModulus: Pascals
  readonly poissonsRatio: number
  readonly yieldStrength: Pascals
  readonly friction: number
  readonly restitution: number
  readonly damping: number
  readonly color: string
}
type MaterialInput = Omit<Material, "damping"> & { readonly damping?: number }

function material(values: MaterialInput): Material {
  const mat = { ...values, damping: values.damping ?? 0 }
  positive(mat.density, mat.youngsModulus, mat.yieldStrength)
  finite(mat.poissonsRatio, mat.friction, mat.restitution, mat.damping)
  if (mat.poissonsRatio <= -1 || mat.poissonsRatio >= 0.5)
    throw new RangeError("Isotropic Poisson ratio must be between -1 and 0.5")
  if (mat.friction < 0 || mat.damping < 0 || mat.restitution < 0 || mat.restitution > 1)
    throw new RangeError("Invalid friction, damping or restitution")
  if (!COLOR.test(mat.color)) throw new TypeError("Expected #RRGGBB material color")
  return Object.freeze(mat)
}

export type ShapeOp = "rect" | "circle" | "poly" | "at" | "flipX" | "flipY"
  | "symX" | "symY" | "symXY" | "grid" | "add" | "cut" | "intersect"

export class Shape2D {
  readonly tagId: bigint
  readonly op: ShapeOp
  readonly args: readonly number[]
  readonly children: readonly Shape2D[]

  constructor(op: ShapeOp, args: readonly number[], children: readonly Shape2D[] = [], tagId = localTag()) {
    finite(...args)
    this.tagId = tagId
    this.op = op
    this.args = Object.freeze([...args])
    this.children = Object.freeze([...children])
    Object.freeze(this)
  }

  add(other: Shape2D) { return new Shape2D("add", [], [this, other]) }
  cut(other: Shape2D) { return new Shape2D("cut", [], [this, other]) }
  intersect(other: Shape2D) { return new Shape2D("intersect", [], [this, other]) }
  round(radius: Millimeters): Shape2D {
    if (this.op !== RECT) throw new TypeError(ROUND_SOURCE_ERROR)
    const [width, height] = this.args
    const dx = width - 2 * radius, dy = height - 2 * radius
    if (!(radius > 0 && dx >= 0 && dy >= 0)) throw new RangeError(ROUND_RADIUS_ERROR)
    let shape = b.circle(radius)
    if (dx > 0 || dy > 0) shape = shape.grid(dx > 0 ? 2 : 1, dy > 0 ? 2 : 1, dx, dy)
    if (dx > 0) shape = shape.add(b.rect(dx, height))
    if (dy > 0) shape = shape.add(b.rect(width, dy))
    return shape
  }
  at(x: Millimeters, y: Millimeters) { return new Shape2D("at", [x, y], [this]) }
  flipX() { return new Shape2D("flipX", [], [this]) }
  flipY() { return new Shape2D("flipY", [], [this]) }
  symX() { return new Shape2D("symX", [], [this]) }
  symY() { return new Shape2D("symY", [], [this]) }
  symXY() { return new Shape2D("symXY", [], [this]) }
  grid(nx: number, ny: number, spanX: Millimeters, spanY: Millimeters) {
    if (!Number.isSafeInteger(nx) || !Number.isSafeInteger(ny) || nx < 1 || ny < 1 || spanX < 0 || spanY < 0)
      throw new RangeError(GRID_ERROR)
    return new Shape2D("grid", [nx, ny, spanX, spanY], [this])
  }
  extrude(depth: Millimeters) { return new Solid3D(this, depth, 0, undefined, {}) }
}

export interface FeatureRef { readonly tagId: bigint; readonly owner: bigint }
export type Face = keyof typeof FACE_NORMALS
export interface FaceRef extends FeatureRef { readonly face: Face; readonly normal: Vec3 }
export type FaceMap = { readonly [F in Face]: FaceRef }
export type FeatureMap = Readonly<Record<string, FeatureRef>>
type Exposed = Readonly<Record<string, Shape2D | FeatureRef>>
type RefsOf<E> = { readonly [K in keyof E]: FeatureRef }

// Separate builds can assign the same path tag to differently sized sketches.
// Preserve the actual sketch behind a ref until the new owner has bound it.
const referencedShape = new WeakMap<FeatureRef, Shape2D>()
function shapeRef(owner: bigint, shape: Shape2D): FeatureRef {
  const ref = Object.freeze({ owner, tagId: shape.tagId })
  referencedShape.set(ref, shape)
  return ref
}

function facesOf(owner: bigint): FaceMap {
  const entries = Object.entries(FACE_NORMALS).map(([face, normal]) =>
    [face, Object.freeze({ face, normal, owner, tagId: key(owner, face) })])
  return Object.freeze(Object.fromEntries(entries)) as FaceMap
}

function contains(shape: Shape2D, feature: Shape2D): boolean {
  return shape === feature || shape.children.some(child => contains(child, feature))
}

export class Solid3D<R extends FeatureMap = {}> {
  readonly kind = "solid"
  readonly tagId: bigint
  readonly shape: Shape2D
  readonly depth: Millimeters
  readonly bottom: Millimeters
  readonly top: Millimeters
  readonly mat?: Material
  readonly refs: R
  readonly faces: FaceMap

  constructor(shape: Shape2D, depth: Millimeters, bottom: Millimeters, mat: Material | undefined,
              refs: R, tagId = localTag()) {
    positive(depth)
    finite(bottom, bottom + depth)
    this.shape = shape
    this.tagId = tagId
    this.depth = depth
    this.bottom = bottom
    this.top = bottom + depth
    if (mat) this.mat = material(mat)
    this.refs = Object.freeze({ ...refs })
    this.faces = facesOf(tagId)
    Object.freeze(this)
  }

  material(mat: Material) {
    return new Solid3D(this.shape, this.depth, this.bottom, mat, this.refs, this.tagId)
  }
  at(x: Millimeters, y: Millimeters, z: Millimeters = 0) {
    return new Solid3D(this.shape.at(x, y), this.depth, this.bottom + z, this.mat, this.refs, this.tagId)
  }
  on(z: Millimeters) {
    return new Solid3D(this.shape, this.depth, z, this.mat, this.refs, this.tagId)
  }
  flipX() {
    return new Solid3D(this.shape.flipX(), this.depth, this.bottom, this.mat, this.refs, this.tagId)
  }
  expose<E extends Exposed>(aliases: E): Solid3D<R & RefsOf<E>> {
    const entries = Object.entries(aliases).map(([name, feature]) => {
      if (Object.hasOwn(this.refs, name)) throw new Error("Duplicate feature name")
      if (feature instanceof Shape2D) {
        if (!contains(this.shape, feature)) throw new Error(REF_ERROR)
        return [name, shapeRef(this.tagId, feature)]
      }
      if (!Object.values(this.refs).includes(feature)) throw new Error(REF_ERROR)
      return [name, feature]
    })
    const refs = { ...this.refs, ...Object.fromEntries(entries) } as R & RefsOf<E>
    return new Solid3D(this.shape, this.depth, this.bottom, this.mat, refs, this.tagId)
  }
}

export type Node3D = Solid3D<FeatureMap> | Assembly<Parts, JointMap>
export interface Parts { readonly [name: string]: Node3D }
export interface JointMap { readonly [name: string]: Joint }
export type Constraint =
  | { readonly kind: "fix"; readonly a: Node3D }
  | { readonly kind: "flush" | "coplanar"; readonly a: FaceRef; readonly b: FaceRef }

export const Mate = Object.freeze({
  fix: (a: Node3D): Constraint => Object.freeze({ kind: "fix", a }),
  flush: (a: FaceRef, b: FaceRef): Constraint => Object.freeze({ kind: "flush", a, b }),
  coplanar: (a: FaceRef, b: FaceRef): Constraint => Object.freeze({ kind: "coplanar", a, b }),
})

export interface Spring { readonly rate: Stiffness; readonly freeLength: Length }
export interface Chamber {
  /** Optional wall and end plate for the pressure-driven exterior audio. */
  readonly housing?: Housing
  /** Centre of the end cap on the gas side at zero travel, in design world mm. */
  readonly base?: XYZ
  /** Direction of the cutaway in design world coordinates, perpendicular to the slide. */
  readonly sliceNormal?: Vec3
  readonly bore: Millimeters
  readonly initialLength: Millimeters
  readonly pressure: Pascals
  readonly backPressure: Pascals
  readonly gamma: number
  readonly temperature: number
  readonly heatJ?: number
  readonly heatDuration?: Seconds
}
function checkVector(v: Vec3, error: string) {
  if (!Array.isArray(v) || v.length !== ORIGIN.length) throw new RangeError(error)
  finite(...v)
}
function unitDirection(v: Vec3, error: string): Vec3 {
  checkVector(v, error)
  const magnitude = Math.hypot(...v)
  if (!Number.isFinite(magnitude) || magnitude === 0) throw new RangeError(error)
  return Object.freeze([v[0]/magnitude, v[1]/magnitude, v[2]/magnitude] as const)
}
function chamber(c: Chamber) {
  const {base = ORIGIN, sliceNormal} = c
  checkVector(base, INVALID_BASE)
  const {bore, initialLength, pressure, backPressure, gamma, temperature, heatJ=0, heatDuration=0}=c
  finite(bore,initialLength,pressure,backPressure,gamma,temperature,heatJ,heatDuration)
  if (bore<=0 || initialLength<=0 || pressure<=0 || backPressure<0 || gamma<=1 ||
      temperature<=0 || heatJ<0 || heatDuration<0 || (heatJ>0 && !heatDuration))
    throw new RangeError(INVALID_GAS)
  return Object.freeze({...c, base:Object.freeze([...base] as const),
    ...(c.housing!==undefined && {housing:validatedHousing(c.housing)}),
    ...(sliceNormal !== undefined && {sliceNormal:unitDirection(sliceNormal, INVALID_NORMAL)})})
}
function placeChamber(c: Chamber, axis: Vec3) {
  const gas = chamber(c)
  const [x,y,z] = axis
  // Use whichever of X and Z is less parallel to the slide for a stable cross product.
  const sliceNormal = gas.sliceNormal ?? unitDirection(
    Math.abs(x) > Math.abs(z) ? [y,-x,0] : [0,-z,y], INVALID_NORMAL)
  if (Math.abs(x*sliceNormal[0] + y*sliceNormal[1] + z*sliceNormal[2]) > PERPENDICULAR_TOLERANCE)
    throw new RangeError(INVALID_NORMAL)
  return Object.freeze({...gas, sliceNormal})
}
export interface SlideOptions {
  readonly axis: Vec3
  readonly limits: readonly [Millimeters, Millimeters]
  readonly damping?: Damping
  readonly spring?: Spring
  readonly chamber?: Chamber
}
export type SlideJoint = Readonly<Omit<SlideOptions, "chamber"> & {
  chamber?: ReturnType<typeof placeChamber>
  kind: "slide"; a: Node3D; b: Node3D; damping: Damping
}>
export type FixedJoint = Readonly<{ kind: "fixed"; a: Node3D; b: Node3D }>
export type Joint = SlideJoint | FixedJoint

function slide(a: Node3D, b: Node3D, options: SlideOptions): SlideJoint {
  const { axis, limits, damping = NO_DAMPING, spring } = options
  const direction = unitDirection(axis, INVALID_SLIDE)
  finite(...limits, damping)
  if (limits[0] > limits[1] || damping < 0) throw new RangeError(INVALID_SLIDE)
  if (spring) {
    positive(spring.rate)
    finite(spring.freeLength)
    if (spring.freeLength < 0) throw new RangeError("Negative spring length")
  }
  if (options.chamber && options.chamber.initialLength+limits[0]<=0) throw new RangeError(INVALID_TRAVEL)
  return Object.freeze({
    kind: "slide", a, b, damping,
    axis: direction, limits: Object.freeze([...limits] as const),
    ...(spring && { spring: Object.freeze({ ...spring }) }),
    ...(options.chamber && { chamber:placeChamber(options.chamber, direction) }),
  })
}

export type XYZ = Vec3<Millimeters>
export type CoilMethod = typeof BEAM | typeof QUICK
export interface CoilOptions {
  readonly wireDiameter: Millimeters
  readonly meanDiameter: Millimeters
  readonly turns: number
  readonly freeLength: Millimeters
  readonly method?: CoilMethod
}
export interface MountedCoil extends Required<CoilOptions> {
  readonly material: Material
  readonly a: Node3D
  readonly b: Node3D
  readonly start: XYZ
  readonly end: XYZ
}

/** A compression spring seats on two bodies. All geometry is expressed in world mm. */
function coil(mat:Material, {wireDiameter,meanDiameter,turns,freeLength,method=BEAM}:CoilOptions) {
  positive(wireDiameter,meanDiameter,freeLength)
  if (!(meanDiameter>wireDiameter && Number.isSafeInteger(turns) && turns>=1 && turns<=MAX_COIL_TURNS &&
        freeLength>(turns+1)*wireDiameter && (method===QUICK || method===BEAM))) throw new RangeError(INVALID_COIL)
  const wire=material(mat)
  return Object.freeze({
    between(a:Node3D, start:XYZ, b:Node3D, end:XYZ):MountedCoil {
      return Object.freeze({a,b,start:Object.freeze([...start] as const),end:Object.freeze([...end] as const),
        material:wire,wireDiameter,meanDiameter,turns,freeLength,method})
    },
  })
}

export interface FlexureSection {
  readonly width:Millimeters
  readonly thickness:Millimeters
  readonly length:Millimeters
}
function flexure(mat:Material, {width,thickness,length}:FlexureSection) {
  positive(width,thickness,length)
  return Object.freeze({material:material(mat),width,thickness,length})
}
export interface HingeOptions {
  readonly pivot: XYZ
  readonly axis: Vec3
  readonly limits: readonly [Radians, Radians]
  readonly damping?: RotaryDamping
  readonly flexure?:ReturnType<typeof flexure>
}
function hinge(a: Node3D, b: Node3D, { pivot, axis, limits, damping = NO_ROTARY_DAMPING, flexure }: HingeOptions) {
  finite(...pivot, ...axis, ...limits, damping)
  const length = Math.hypot(...axis)
  if (!Number.isFinite(length) || !length || limits[0] < -Math.PI || limits[1] > Math.PI ||
      limits[0] > 0 || limits[1] < 0 || damping < 0) throw new RangeError(INVALID_HINGE)
  const direction: Vec3 = [axis[0]/length, axis[1]/length, axis[2]/length]
  return Object.freeze({ kind: "hinge" as const, a, b, damping, flexure, axis: Object.freeze(direction),
    pivot: Object.freeze([...pivot] as const), limits: Object.freeze([...limits] as const) })
}
export type HingeJoint = ReturnType<typeof hinge>
const joint = Object.freeze({
  hinge,
  slide,
  fixed: (a: Node3D, b: Node3D): FixedJoint => Object.freeze({ kind: "fixed", a, b }),
})

// A reusable subassembly is a template. When mounted twice, each instance
// must point to its own faces and bodies, including nested joint endpoints.
function bindSolid(source: Solid3D<FeatureMap>, owner: bigint): Solid3D<FeatureMap> {
  const copies = new Map<Shape2D, Shape2D>()
  function bindProfile(profile: Shape2D, id: bigint): Shape2D {
    const prior = copies.get(profile)
    if (prior) return prior
    const children = profile.children.map((child, index) => bindProfile(child, key(id, String(index))))
    const copy = new Shape2D(profile.op, profile.args, children, id)
    copies.set(profile, copy)
    return copy
  }
  const shape = bindProfile(source.shape, key(owner, SKETCH))
  const refs = Object.fromEntries(Object.entries(source.refs).map(([name, ref]) => {
    const sketch = referencedShape.get(ref)
    const feature = sketch && copies.get(sketch)
    if (!feature) throw new Error(REF_ERROR)
    return [name, shapeRef(owner, feature)]
  }))
  return new Solid3D(shape, source.depth, source.bottom, source.mat, refs, owner)
}

function bindings(source: Parts, target: Parts) {
  const nodes = new Map<Node3D, Node3D>()
  const faces = new Map<FaceRef, FaceRef>()
  function visit(from: Parts, to: Parts) {
    for (const [name, node] of Object.entries(from)) {
      const copy = to[name]
      nodes.set(node, copy)
      if (node.kind === "assembly" && copy.kind === "assembly") visit(node.parts, copy.parts)
      if (node.kind === "solid" && copy.kind === "solid") {
        for (const face of Object.values(node.faces)) faces.set(face, copy.faces[face.face])
      }
    }
  }
  visit(source, target)
  return {
    constraint(c: Constraint): Constraint {
      if (c.kind === "fix") {
        const a = nodes.get(c.a)
        if (!a) throw new Error(CONSTRAINT_ERROR)
        return Mate.fix(a)
      }
      const a = faces.get(c.a), b = faces.get(c.b)
      if (!a || !b) throw new Error(CONSTRAINT_ERROR)
      return Mate[c.kind](a, b)
    },
    joint(j: Joint): Joint {
      const a = nodes.get(j.a), b = nodes.get(j.b)
      if (!a || !b || a === b) throw new Error(JOINT_ERROR)
      return j.kind === "slide" ? slide(a, b, j) : joint.fixed(a, b)
    },
  }
}

function bindParts<P extends Parts>(parts: P, parent: bigint): P {
  const entries = Object.entries(parts).map(([name, source]) => {
    const tagId = key(parent, name)
    if (source.kind === "solid") return [name, bindSolid(source, tagId)]
    const children = bindParts(source.parts, tagId)
    const bound = bindings(source.parts, children)
    const constraints = source.constraints.map(bound.constraint)
    const joints = Object.fromEntries(Object.entries(source.jointsMap).map(([id, j]) => [id, bound.joint(j)]))
    return [name, new Assembly(children, constraints, joints, tagId)]
  })
  return Object.freeze(Object.fromEntries(entries)) as P
}

export class Assembly<P extends Parts, J extends JointMap = {}> {
  readonly kind = "assembly"
  readonly tagId: bigint
  readonly parts: P
  readonly jointsMap: J
  readonly constraints: readonly Constraint[]

  constructor(parts: P, constraints: readonly Constraint[], jointsMap: J, tagId: bigint) {
    this.tagId = tagId
    this.parts = Object.freeze({ ...parts })
    this.jointsMap = Object.freeze({ ...jointsMap })
    this.constraints = Object.freeze([...constraints])
    Object.freeze(this)
  }
  resolve(fn: (parts: P) => readonly Constraint[]): Assembly<P, J> {
    const bound = bindings(this.parts, this.parts)
    const constraints = [...this.constraints, ...fn(this.parts).map(bound.constraint)]
    return new Assembly(this.parts, constraints, this.jointsMap, this.tagId)
  }
  joints<K extends JointMap>(fn: (parts: P) => K): Assembly<P, J & K> {
    const bound = bindings(this.parts, this.parts)
    const entries = Object.entries(fn(this.parts)).map(([name, j]) => {
      if (Object.hasOwn(this.jointsMap, name)) throw new Error("Duplicate joint name")
      return [name, bound.joint(j)]
    })
    const jointsMap = { ...this.jointsMap, ...Object.fromEntries(entries) } as J & K
    return new Assembly(this.parts, this.constraints, jointsMap, this.tagId)
  }
}

export const b = Object.freeze({
  inputs: <C extends Controls>(schema: C): Readonly<C> => Object.freeze({ ...schema }),
  mm, bar, count, choice, material, coil, flexure, chamber, housing, joint, physics, stress, optimize,
  rect(width: Millimeters, height: Millimeters) {
    positive(width, height)
    return new Shape2D(RECT, [width, height])
  },
  circle(radius: Millimeters) {
    positive(radius)
    return new Shape2D("circle", [radius])
  },
  poly(vertices: readonly (readonly [Millimeters, Millimeters])[]) {
    if (vertices.length < 3) throw new RangeError("Polygon requires at least three vertices")
    let previous = vertices[vertices.length - 1]
    for (const vertex of vertices) {
      if (vertex[0] === previous[0] && vertex[1] === previous[1]) throw new RangeError("Zero-length polygon edge")
      previous = vertex
    }
    return new Shape2D("poly", vertices.flat())
  },
  assembly<const P extends Parts>(parts: P): Assembly<P> {
    return new Assembly(bindParts(parts, ROOT), [], {}, ROOT)
  },
})
