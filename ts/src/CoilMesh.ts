import type { MeshPart } from "./Engine.ts"
import type { CoilDescription, RigidPose } from "./Mechanism.ts"
import { Axis, u, type Vec3 } from "./Units.ts"

// Match the Metal sweep in Viewport.mm and Viewport.metal. Coordinates and
// dimensions stay in mm until writing the mesh snapshot (metres).
const RINGS_PER_TURN = 48, SIDES = 16
const XYZ = 3, QUAD_VERTICES = 6, ENDS = 2, SEGMENT_VERTICES = 2
const VERTICAL = 0.9, EPSILON = 1e-6
const REVOLUTION = 2 * Math.PI, METRES_PER_MM = u.mm(1)
const BAD_SPAN = "Coincident spring seats have no axial direction"
const CIRCLE = Array.from({length:SIDES}, (_,i) => {
  const phase = i * REVOLUTION / SIDES
  return [Math.cos(phase), Math.sin(phase)] as const
})

function add(a: Vec3, b: Vec3, scale = 1): Vec3 {
  return [a[0]+scale*b[0], a[1]+scale*b[1], a[2]+scale*b[2]]
}
function cross([x,y,z]: Vec3, [a,b,c]: Vec3): Vec3 {
  return [y*c-z*b, z*a-x*c, x*b-y*a]
}
function unit(v: Vec3): Vec3 {
  const length = Math.hypot(...v)
  if (!(length > EPSILON)) throw new RangeError(BAD_SPAN)
  return [v[0]/length, v[1]/length, v[2]/length]
}
function reference(axis: Vec3) {
  return unit(cross(axis, Math.abs(axis[2]) < VERTICAL ? Axis.Z : Axis.Y))
}

// Scalar-first quaternion. Directions rotate without the pose translation.
export function direction(q: Float64Array | readonly number[], [a,b,c]: Vec3): Vec3 {
  const [w,x,y,z] = q
  const i = y*c - z*b, j = z*a - x*c, k = x*b - y*a
  return [a + 2*(w*i + y*k - z*j),
          b + 2*(w*j + z*i - x*k),
          c + 2*(w*k + x*j - y*i)]
}
function seat(point: Vec3, pose?: RigidPose) {
  return pose ? add(direction(pose.rotation, point), pose.translation, 1/METRES_PER_MM) : point
}

/** Sweep a circular section perpendicular to the helical centreline. Each
 * end is a planar wire cut. Only the cut rims are sharp feature edges. */
export function coilMesh(coil: CoilDescription, poses?: readonly RigidPose[]): MeshPart {
  const { start, end, wireDiameter, meanDiameter, turns } = coil
  const b = poses?.[coil.b]
  const to = seat(end,b)
  const delta = add(to, seat(start, poses?.[coil.a]), -1)
  const gap = Math.hypot(...delta)
  const design = unit(add(end,start,-1))
  const axis = gap > EPSILON ? unit(delta) : b ? direction(b.rotation,design) : design
  const span = Math.max(coil.solidHeight, Math.min(gap, coil.freeLength))
  // When the moving seat lifts off, the wire remains on the second seat.
  const from = add(to,axis,-span)
  const rest = reference(design)
  const r = b ? direction(b.rotation,rest) : rest
  const projected = cross(cross(axis,r),axis)
  const x = Math.hypot(...projected) > EPSILON ? unit(projected) : reference(axis)
  const y = cross(axis,x)
  const radius = meanDiameter/2, gauge = wireDiameter/2
  const advance = span - wireDiameter
  const winding = REVOLUTION * turns
  const rings = RINGS_PER_TURN * turns
  // Two cap fans together use as many vertices as one strip of quads.
  const triangles = new Float32Array((rings+1)*SIDES*QUAD_VERTICES*XYZ)
  const edges = new Float32Array(ENDS*SIDES*SEGMENT_VERTICES*XYZ)
  let v = 0, e = 0
  function vertex(buffer: Float32Array, i: number, point: Vec3) {
    for (const component of point) buffer[i++] = component * METRES_PER_MM
    return i
  }
  function triangle(a: Vec3,b: Vec3,c: Vec3) {
    v = vertex(triangles,v,a)
    v = vertex(triangles,v,b)
    v = vertex(triangles,v,c)
  }
  let previous: Vec3[] = []
  for (let i=0; i<=rings; ++i) {
    const t = i/rings
    const cos = Math.cos(winding*t), sin = Math.sin(winding*t)
    const radial: Vec3 = [x[0]*cos+y[0]*sin, x[1]*cos+y[1]*sin, x[2]*cos+y[2]*sin]
    const center = add(add(from,axis,gauge + advance*t),radial,radius)
    const tangent = unit(add(axis,cross(axis,radial),winding*radius/advance))
    const binormal = cross(tangent,radial)
    const ring = CIRCLE.map(([c,s]) => add(add(center,radial,gauge*c),binormal,gauge*s))
    for (let j=0; j<SIDES; ++j) {
      const next = (j+1)%SIDES
      if (i) {
        triangle(previous[j],previous[next],ring[next])
        triangle(previous[j],ring[next],ring[j])
      }
      if (i===0 || i===rings) {
        if (i===0) triangle(center,ring[next],ring[j])
        else triangle(center,ring[j],ring[next])
        e = vertex(edges,e,ring[j])
        e = vertex(edges,e,ring[next])
      }
    }
    previous = ring
  }
  return { path:[coil.name], color:coil.color, mass:coil.mass, triangles, edges }
}
