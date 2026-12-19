import {
  Axis, u, type Assembly, type Constraint, type Face, type FaceRef, type FeatureMap,
  type Joint, type JointMap, type Node3D, type Parts, type Shape2D, type ShapeOp, type Solid3D,
} from "./ModelBuilders.ts"

// Wire values match engine/bindings/scene_ir.cpp and engine/include/cad/assembly.hpp.
// Keep these explicit so reordering a declaration cannot change the protocol.
const SIGNATURE = 0x01444143 // CAD, version 1
const OP = {
  rect: 0, circle: 1, poly: 2, at: 3, flipX: 4, flipY: 5, symX: 6, symY: 7, symXY: 8,
  grid: 9, add: 10, cut: 11, intersect: 12,
} as const satisfies Record<ShapeOp, number>
const MATE = { fix: 0, flush: 1, coplanar: 2 } as const satisfies Record<Constraint["kind"], number>
const JOINT = { fixed: 0, slide: 1 } as const satisfies Record<Joint["kind"], number>
const FACE = {
  left: 0, right: 1, back: 2, front: 3, bottom: 4, top: 5,
} as const satisfies Record<Face, number>
const AXES = [Axis.X, Axis.Y, Axis.Z, Axis.NegX, Axis.NegY, Axis.NegZ]
const MAX_DEPTH = 96
const MAX_EDGES = 8192
const MAX_BODIES = 128
const MAX_LINKS = 1024
const EDGES = { rect: 4, circle: 1 }
const COPIES = { symX: 2, symY: 2, symXY: 4 }
const POINT_COMPONENTS = 2
const HEX_RADIX = 16
const INITIAL_BYTES = 1024
const LITTLE_ENDIAN = true
const BUDGET_ERROR = "Scene exceeds native bridge capacity"
const MISSING_MATERIAL = "Each solid needs a material before resolution"
const NESTED_LINKS = "Nested assemblies are rigid groups. Declare constraints and joints at the root"
const LIVE_GAS = "Chambers require a live mechanism slide"
const EMPTY_GROUP = "An assembly must contain at least one solid"
const FOREIGN_NODE = "Part does not belong to this assembly instance"
const FOREIGN_FACE = "Face does not belong to this assembly instance"
const REUSED_NODE = "Each body and child must have distinct instance identity"
const INVALID_AXIS = "Slide axes must follow a positive or negative coordinate axis"
const INVALID_NUMBER = "Nonfinite CAD scene value"

export interface Location { readonly body: number; readonly child: number }
export interface EncodedScene {
  readonly bytes: Uint8Array
  readonly location: (part: Node3D) => Location
  readonly jointIds: ReadonlyMap<Joint, number>
}

class Writer {
  private view = new DataView(new ArrayBuffer(INITIAL_BYTES))
  private used = 0

  private reserve(size: number) {
    const offset = this.used
    this.used += size
    if (this.used > this.view.byteLength) {
      const grown = new Uint8Array(this.view.byteLength * 2)
      grown.set(new Uint8Array(this.view.buffer))
      this.view = new DataView(grown.buffer)
    }
    return offset
  }
  u8(n: number) {
    const offset = this.reserve(Uint8Array.BYTES_PER_ELEMENT)
    this.view.setUint8(offset, n)
  }
  u32(n: number) {
    const offset = this.reserve(Uint32Array.BYTES_PER_ELEMENT)
    this.view.setUint32(offset, n, LITTLE_ENDIAN)
  }
  tag(id: bigint) {
    const offset = this.reserve(BigUint64Array.BYTES_PER_ELEMENT)
    this.view.setBigUint64(offset, id, LITTLE_ENDIAN)
  }
  f64(n: number) {
    if (!Number.isFinite(n)) throw new RangeError(INVALID_NUMBER)
    const offset = this.reserve(Float64Array.BYTES_PER_ELEMENT)
    this.view.setFloat64(offset, n, LITTLE_ENDIAN)
  }
  mm(length: number) { this.f64(u.mm(length)) }
  finish() { return new Uint8Array(this.view.buffer, 0, this.used) }
}

// Preorder op and tag, followed by child profiles and then numeric arguments.
// Count expanded edges even when a small expression represents a huge pattern.
function writeSolids(out: Writer) {
  let remaining = MAX_EDGES
  function take(count: number) {
    if (!Number.isSafeInteger(count) || count < 0 || count > remaining) throw new RangeError(BUDGET_ERROR)
    remaining -= count
  }

  function profile(shape: Shape2D, depth = 0): number {
    if (depth >= MAX_DEPTH) throw new RangeError(BUDGET_ERROR)
    const { op, args, children } = shape
    out.u8(OP[op])
    out.tag(shape.tagId)
    switch (op) {
      case "rect": case "circle": case "poly": {
        const edges = op === "poly" ? args.length / POINT_COMPONENTS : EDGES[op]
        take(edges)
        if (op === "poly") out.u32(edges)
        for (const length of args) out.mm(length)
        return edges
      }
    }
    const edges = profile(children[0], depth + 1)
    switch (op) {
      case "add": case "cut": case "intersect": return edges + profile(children[1], depth + 1)
      case "flipX": case "flipY": return edges
      case "at":
        out.mm(args[0])
        out.mm(args[1])
        return edges
      case "grid": case "symX": case "symY": case "symXY": {
        const copies = op === "grid" ? args[0] * args[1] : COPIES[op]
        take((copies - 1) * edges)
        if (op === "grid") {
          out.u32(args[0])
          out.u32(args[1])
          out.mm(args[2])
          out.mm(args[3])
        }
        return edges * copies
      }
    }
  }

  return (solid: Solid3D<FeatureMap>) => {
    const { shape, depth, bottom, mat } = solid
    if (!mat) throw new TypeError(MISSING_MATERIAL)
    profile(shape)
    out.mm(depth)
    out.mm(bottom)
    out.f64(mat.density)
    out.f64(mat.youngsModulus)
    out.f64(mat.poissonsRatio)
    out.f64(mat.yieldStrength)
    out.f64(mat.friction)
    out.f64(mat.restitution)
    out.f64(mat.damping)
    out.u32(Number.parseInt(mat.color.slice(1), HEX_RADIX))
  }
}

export function encode(model: Assembly<Parts, JointMap>): EncodedScene {
  const bodies = Object.values(model.parts)
  const joints = Object.values(model.jointsMap)
  if (!bodies.length) throw new Error(EMPTY_GROUP)
  if (bodies.length > MAX_BODIES || joints.length > MAX_LINKS || model.constraints.length > MAX_LINKS)
    throw new RangeError(BUDGET_ERROR)

  const out = new Writer()
  const writeSolid = writeSolids(out)
  const nodes = new Map<Node3D, Location>()
  const faces = new Map<FaceRef, Location>()
  const jointIds = new Map<Joint, number>()

  // Named instances can share stable tags across builds. Use object identity
  // here so stale callbacks cannot silently target the next build.
  function location(part: Node3D): Location {
    const at = nodes.get(part)
    if (!at) throw new Error(FOREIGN_NODE)
    return at
  }
  function writeFace(face: FaceRef) {
    const at = faces.get(face)
    if (!at) throw new Error(FOREIGN_FACE)
    out.u32(at.body)
    out.u32(at.child)
    out.u8(FACE[face.face])
  }

  out.u32(SIGNATURE)
  out.u32(bodies.length)
  bodies.forEach((root, body) => {
    const solids: Solid3D<FeatureMap>[] = []
    function collect(node: Node3D) {
      if (nodes.has(node)) throw new Error(REUSED_NODE)
      const at = Object.freeze({ body, child: solids.length })
      nodes.set(node, at)
      if (node.kind === "solid") {
        solids.push(node)
        for (const face of Object.values(node.faces)) faces.set(face, at)
        return
      }
      if (node.constraints.length || Object.keys(node.jointsMap).length) throw new Error(NESTED_LINKS)
      const children = Object.values(node.parts)
      if (!children.length) throw new Error(EMPTY_GROUP)
      children.forEach(collect)
    }
    collect(root)
    out.u32(solids.length)
    solids.forEach(writeSolid)
  })

  out.u32(model.constraints.length)
  for (const mate of model.constraints) {
    out.u8(MATE[mate.kind])
    if (mate.kind === "fix") out.u32(location(mate.a).body)
    else {
      writeFace(mate.a)
      writeFace(mate.b)
    }
  }
  out.u32(joints.length)
  joints.forEach((joint, index) => {
    jointIds.set(joint, index)
    out.u8(JOINT[joint.kind])
    out.u32(location(joint.a).body)
    out.u32(location(joint.b).body)
    if (joint.kind === "fixed") return
    if (joint.chamber) throw new Error(LIVE_GAS)
    const axis = AXES.findIndex(a => a.every((component, i) => component === joint.axis[i]))
    if (axis < 0) throw new Error(INVALID_AXIS)
    out.u8(axis)
    out.mm(joint.limits[0])
    out.mm(joint.limits[1])
    out.f64(joint.damping)
    out.f64(joint.spring?.rate ?? 0)
    out.f64(joint.spring?.freeLength ?? 0)
  })
  return { bytes: out.finish(), location, jointIds }
}
