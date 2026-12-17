import type { MeshPart } from "../src/index.ts"

const MM_PER_METRE = 1_000
const XYZ = 3
const FACE_WIDTH = 3 * XYZ
const MIN_NEIGHBOURS = 3
const BAD_DATA = "Expected a nonempty mesh of complete xyz triangles"
const BAD_COORDINATE = "Mesh coordinates must be finite in millimetres"
const BAD_AREA = "Mesh contains a degenerate triangle"
const BAD_EDGE = "Mesh contains a nonmanifold edge or inconsistent face winding"
const BAD_VERTEX = "Mesh must be closed with a single fan of faces at each vertex"
const BAD_VOLUME = "Each connected shell must have positive volume and outward winding"

export type Triple = [number, number, number]
type Ring = Map<number, number>

// A CCW triangle (a,b,c) contributes the directed link b -> c around a.
// A closed manifold has exactly one cycle of these links at every vertex.
// This also rejects two shells sharing only a point, missed by edge counts.
function link(ring: Ring, from: number, to: number) {
  if (ring.has(from)) throw new Error(BAD_EDGE)
  ring.set(from, to)
}

export function faceNormal(a: Triple, b: Triple, c: Triple): Triple {
  const x = b[0] - a[0], y = b[1] - a[1], z = b[2] - a[2]
  const u = c[0] - a[0], v = c[1] - a[1], w = c[2] - a[2]
  return [y*w - z*v, z*u - x*w, x*v - y*u]
}

function checkShells(vertices: Triple[], rings: Ring[]) {
  const seen = new Set<number>()
  for (const [start, origin] of vertices.entries()) {
    if (seen.has(start)) continue
    const stack = [start]
    seen.add(start)
    let volume6 = 0
    while (stack.length) {
      const a = stack.pop()!
      const ring = rings[a]
      if (ring.size < MIN_NEIGHBOURS) throw new Error(BAD_VERTEX)
      const first = ring.keys().next().value!
      let b = first, visits = 0
      do {
        const c = ring.get(b)
        if (c === undefined || ++visits > ring.size) throw new Error(BAD_VERTEX)
        if (!seen.has(b)) {
          seen.add(b)
          stack.push(b)
        }
        // Visit each face once. Integrate around a local origin so offsets
        // from assembly placement do not dominate a small part's volume.
        if (a < b && a < c) {
          const p = vertices[a]
          const [x,y,z] = faceNormal(p, vertices[b], vertices[c])
          if (!x && !y && !z) throw new Error(BAD_AREA)
          volume6 += (p[0]-origin[0])*x + (p[1]-origin[1])*y + (p[2]-origin[2])*z
        }
        b = c
      } while (b !== first)
      if (visits !== ring.size) throw new Error(BAD_VERTEX)
    }
    if (!(volume6 > 0)) throw new Error(BAD_VOLUME)
  }
}

/** Index the resolved world-space triangles once in millimetres. Validate
 * the actual Float32 export coordinates, keeping even very small gaps. */
export function indexedMesh(part: MeshPart) {
  const { triangles } = part
  if (!triangles.length || triangles.length % FACE_WIDTH) throw new Error(BAD_DATA)
  const vertices: Triple[] = [], faces: Triple[] = []
  const rings: Ring[] = []
  const indices = new Map<string, number>()
  function vertex(offset: number) {
    const point: Triple = [
      Math.fround(triangles[offset] * MM_PER_METRE),
      Math.fround(triangles[offset + 1] * MM_PER_METRE),
      Math.fround(triangles[offset + 2] * MM_PER_METRE),
    ]
    if (!point.every(Number.isFinite)) throw new Error(BAD_COORDINATE)
    const key = point.toString()
    const index = indices.get(key)
    if (index !== undefined) return index
    const next = vertices.length
    vertices.push(point)
    indices.set(key, next)
    rings.push(new Map())
    return next
  }
  for (let i = 0; i < triangles.length; i += FACE_WIDTH) {
    const a = vertex(i), b = vertex(i + XYZ), c = vertex(i + 2*XYZ)
    if (a === b || b === c || c === a) throw new Error(BAD_AREA)
    faces.push([a,b,c])
    link(rings[a], b, c)
    link(rings[b], c, a)
    link(rings[c], a, b)
  }
  checkShells(vertices, rings)
  return { vertices, faces }
}
