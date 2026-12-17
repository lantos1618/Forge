import type { MeshPart } from "../src/index.ts"
import { indexedMesh, type Triple } from "./Mesh.ts"

const MM_DECIMALS = 6
const RESOLUTION = 10 ** -MM_DECIMALS
const FLOAT_EPSILON = 2 ** -23
const CLEARANCE_ULPS = 8
const MAX_SHIFT_STEPS = 32
const MIN_POINTS = 3
const BAD_PLANE = "No reliable horizontal section near the middle of this part"
const BAD_CHAIN = "Section contains an open or branching contour"
const BAD_LOOP = "Section has a collapsed contour or a feature below export precision"
const BAD_INTERSECTION = "Section contours touch, overlap or cross"
const BAD_WINDING = "Section has overlapping shells or inconsistent winding"

const SVG_NAMESPACE = "http://www.w3.org/2000/svg"
const SVG_STROKE_MM = 0.05
const DXF_HEADER = [
  0, "SECTION", 2, "HEADER", 9, "$ACADVER", 1, "AC1015",
  9, "$INSUNITS", 70, 4, // Millimetres
  0, "ENDSEC", 0, "SECTION", 2, "ENTITIES",
]
const DXF_POLYLINE = [0, "LWPOLYLINE"]
const DXF_ENTITY = [100, "AcDbEntity", 8, "0", 100, "AcDbPolyline"]
const DXF_CLOSED = [70, 1]
const DXF_END = [0, "ENDSEC", 0, "EOF"]
const DXF_HANDLE = 5, DXF_FIRST_HANDLE = 0x100, HEX = 16
const DXF_VERTEX_COUNT = 90, DXF_X = 10, DXF_Y = 20
const CRLF = "\r\n"

type Point = [number, number]
type Link = { point: Point; next: string }
const decimal = (x: number) => Number(x.toFixed(MM_DECIMALS))

// Avoid ambiguous intersections with vertices and coplanar faces. Move
// only as far as the nearest clear height within a few Float32 spacings.
function cutHeight(vertices: Triple[]) {
  const heights = vertices.map(p => p[2]).sort((a,b) => a-b)
  const low = heights[0], high = heights.at(-1)!
  const center = (low + high) / 2
  const clearance = CLEARANCE_ULPS * Math.max(RESOLUTION, Math.max(Math.abs(low), Math.abs(high)) * FLOAT_EPSILON)
  let above = center, below = center
  for (const h of heights) if (Math.abs(h-above) < clearance) above = h + clearance
  for (const h of heights.reverse()) if (Math.abs(h-below) < clearance) below = h - clearance
  const z = above-center <= center-below ? above : below
  if (z <= low || z >= high || Math.abs(z-center) > MAX_SHIFT_STEPS * clearance) throw new Error(BAD_PLANE)
  return z
}

// Index crossings by their mesh edge, never by a rounded XY coordinate.
// From a descending to an ascending edge the solid is on the left.
function cutEdges(vertices: Triple[], faces: Triple[], z: number) {
  const links = new Map<string, Link>()
  for (const face of faces) {
    let start: string | undefined, end: string | undefined, point: Point | undefined
    for (let i=0; i<face.length; ++i) {
      const a = face[i], b = face[(i+1) % face.length]
      const p = vertices[a], q = vertices[b]
      if ((p[2] < z) === (q[2] < z)) continue
      if (p[2] < z) {
        end = `${a}/${b}`
      } else {
        start = `${b}/${a}`
        const t = (z-p[2]) / (q[2]-p[2])
        point = [p[0]+t*(q[0]-p[0]), p[1]+t*(q[1]-p[1])]
      }
    }
    if (!start && !end) continue
    if (!start || !end || !point || links.has(start)) throw new Error(BAD_CHAIN)
    links.set(start, { point, next: end })
  }
  if (!links.size) throw new Error(BAD_PLANE)
  return links
}

const cross = (a: Point, b: Point, c: Point) =>
  (b[0]-a[0])*(c[1]-a[1]) - (b[1]-a[1])*(c[0]-a[0])
const length = (a: Point, b: Point) => Math.hypot(a[0]-b[0], a[1]-b[1])

function simplify(points: Point[]) {
  // Remove the extra samples where the plane crosses face diagonals.
  const redundant = (a: Point, b: Point, c: Point) =>
    Math.abs(cross(a,b,c)) <= RESOLUTION * length(a,c) &&
    (b[0]-a[0])*(c[0]-b[0]) + (b[1]-a[1])*(c[1]-b[1]) >= 0
  const loop: Point[] = []
  for (const [x,y] of points) {
    const p: Point = [decimal(x),decimal(y)]
    while (loop.length >= 2 && redundant(loop.at(-2)!,loop.at(-1)!,p)) loop.pop()
    loop.push(p)
  }
  while (loop.length >= MIN_POINTS && redundant(loop.at(-2)!,loop.at(-1)!,loop[0])) loop.pop()
  while (loop.length >= MIN_POINTS && redundant(loop.at(-1)!,loop[0],loop[1])) loop.shift()
  if (loop.length < MIN_POINTS) throw new Error(BAD_LOOP)
  return loop
}

function contains(loop: Point[], [x,y]: Point) {
  let inside = false
  for (const [i,a] of loop.entries()) {
    const b = loop[(i+1) % loop.length]
    if ((a[1]>y) !== (b[1]>y) && x < a[0] + (y-a[1])*(b[0]-a[0])/(b[1]-a[1])) inside = !inside
  }
  return inside
}

function validate(loops: Point[][]) {
  // Check the final exported coordinates, including intersections introduced
  // by rounding. Only adjacent segments may share an endpoint.
  const edges = loops.flatMap(loop => loop.map((a,i) => {
    const b = loop[(i+1) % loop.length], c = loop[(i+2) % loop.length]
    if (length(a,b) <= RESOLUTION || Math.abs(cross(a,b,c)) <= RESOLUTION * length(a,c))
      throw new Error(BAD_LOOP)
    return { a, b, left: Math.min(a[0],b[0]), right: Math.max(a[0],b[0]) }
  })).sort((a,b) => a.left-b.left)
  const sameSide = (a: Point, b: Point, c: Point, d: Point) => {
    const distance = RESOLUTION * length(a,b)
    const p = cross(a,b,c), q = cross(a,b,d)
    return (p > distance && q > distance) || (p < -distance && q < -distance)
  }
  for (const [i,{ a,b,right }] of edges.entries()) {
    for (let j=i+1; j<edges.length && edges[j].left <= right + RESOLUTION; ++j) {
      const { a: c, b: d } = edges[j]
      if (a === d || b === c || Math.min(a[1],b[1]) > Math.max(c[1],d[1]) + RESOLUTION ||
          Math.min(c[1],d[1]) > Math.max(a[1],b[1]) + RESOLUTION) continue
      if (!sameSide(a,b,c,d) && !sameSide(c,d,a,b)) throw new Error(BAD_INTERSECTION)
    }
  }
  for (const loop of loops) {
    const area = loop.reduce((sum,a,i) => sum+cross(loop[0],a,loop[(i+1)%loop.length]),0)
    const depth = loops.filter(other => other !== loop && contains(other,loop[0])).length
    if (!area || (area < 0) !== Boolean(depth % 2)) throw new Error(BAD_WINDING)
  }
}

/** Horizontal section in world millimetres. Closure is implicit. Outer
 * boundaries run counterclockwise and hole boundaries clockwise. */
export function section(part: MeshPart): { z: number; loops: Point[][] } {
  const { vertices, faces } = indexedMesh(part)
  const z = cutHeight(vertices)
  const links = cutEdges(vertices,faces,z)
  const loops: Point[][] = []
  while (links.size) {
    const start = links.keys().next().value!
    const points: Point[] = []
    let key = start
    do {
      const link = links.get(key)
      if (!link) throw new Error(BAD_CHAIN)
      links.delete(key)
      points.push(link.point)
      key = link.next
    } while (key !== start)
    loops.push(simplify(points))
  }
  validate(loops)
  return { z, loops }
}

export function svg(part: MeshPart): string {
  const { loops } = section(part)
  let left = Infinity, right = -Infinity, top = Infinity, bottom = -Infinity
  const paths = loops.map(loop => {
    const points = loop.map(([x,y]) => {
      // SVG uses a downward Y axis. Keep the same view from positive Z.
      left = Math.min(left,x)
      right = Math.max(right,x)
      top = Math.min(top,-y)
      bottom = Math.max(bottom,-y)
      return `${x} ${-y}`
    })
    return `  <path d="M ${points.join(" L ")} Z"/>`
  })
  const width = decimal(right-left), height = decimal(bottom-top)
  return `<svg xmlns="${SVG_NAMESPACE}" width="${width}mm" height="${height}mm" viewBox="${left} ${top} ${width} ${height}" fill="none" stroke="black" stroke-width="${SVG_STROKE_MM}" overflow="visible">
${paths.join("\n")}
</svg>
`
}

export function dxf(part: MeshPart): string {
  const records = [...DXF_HEADER]
  for (const [i,loop] of section(part).loops.entries()) {
    const handle = (DXF_FIRST_HANDLE+i).toString(HEX).toUpperCase()
    records.push(...DXF_POLYLINE, DXF_HANDLE, handle, ...DXF_ENTITY, DXF_VERTEX_COUNT, loop.length, ...DXF_CLOSED)
    for (const [x,y] of loop) records.push(DXF_X,x,DXF_Y,y)
  }
  return [...records, ...DXF_END].join(CRLF) + CRLF
}
