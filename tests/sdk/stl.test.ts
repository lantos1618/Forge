import assert from "node:assert/strict"
import { test } from "node:test"
import { createEnclosure } from "../../examples/02-enclosure.ts"
import { stl } from "../../plugins/Stl.ts"
import type { MeshPart } from "../../sdk/index.ts"

const HEADER = 80, FIRST_FACET = 84, FACET = 50, ATTRIBUTES = 48
const POINT = 12, COMPONENTS = 3, TRIANGLE = 9
const MM = 1_000
const LE = true
const NORMAL_ERROR = 1e-6
const VOLUME_ERROR = 2e-4 // Circular boundaries are chordal approximations.
const DENSITIES = [2700, 2700, 950, 2700, 2700, 2700]
const ORIGIN = [0, 0, 0]
type Vector = number[]
const sub = (a: Vector, b: Vector) => a.map((x, i) => x - b[i])
const dot = (a: Vector, b: Vector) => a.reduce((sum, x, i) => sum + x*b[i], 0)
const cross = ([x,y,z]: Vector, [u,v,w]: Vector) => [y*w-z*v, z*u-x*w, x*v-y*u]

// Parse bytes independently of the plugin, checking the serialized surface.
function verify(part: MeshPart) {
  const bytes = stl(part)
  const data = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
  const count = data.getUint32(HEADER, LE)
  const faces = [], directed = new Set<string>()
  const point = (at: number) => [0, 4, 8].map(i => data.getFloat32(at + i, LE))
  let volume = 0
  assert.equal(count, part.triangles.length / TRIANGLE)
  assert.equal(bytes.length, FIRST_FACET + FACET * count)
  for (let i = 0; i < count; ++i) {
    const start = FIRST_FACET + i * FACET
    const n = point(start)
    const face = [1, 2, 3].map(j => point(start + j*POINT))
    const [a,b,c] = face
    const area = cross(sub(b,a), sub(c,a))
    assert.ok(Math.abs(Math.hypot(...n) - 1) < NORMAL_ERROR)
    assert.ok(dot(n,area) / Math.hypot(...area) > 1 - NORMAL_ERROR)
    assert.equal(data.getUint16(start + ATTRIBUTES, LE), 0)
    volume += dot(a, area) / 6
    for (const [j, p] of face.entries()) {
      const src = i*TRIANGLE + j*COMPONENTS
      assert.deepEqual(p, Array.from(part.triangles.slice(src, src+COMPONENTS), x => Math.fround(x*MM)))
      const q = face[(j+1) % face.length]
      const edge = `${p}>${q}`
      assert.ok(!directed.has(edge))
      directed.add(edge)
    }
    faces.push(face)
  }
  for (const edge of directed) assert.ok(directed.has(edge.split(">").reverse().join(">")))
  return { volume, faces }
}

test("binary STL retains each solved part's shape, orientation, world placement and mm volume", () => {
  const parts = createEnclosure().mesh()
  assert.equal(parts.length, DENSITIES.length)
  for (const [i,part] of parts.entries()) {
    const { volume } = verify(part)
    const expected = part.mass / DENSITIES[i] * MM**3
    assert.ok(Math.abs(volume/expected - 1) < VOLUME_ERROR, `${part.path} ${volume} vs ${expected}`)
  }
})

test("the frame has four through holes, a through opening and material around each mount", () => {
  const [frame] = createEnclosure().mesh()
  const { faces } = verify(frame)
  function materialAt(x: number, y: number) {
    const p = [x, y, 0]
    return faces.some(([a,b,c]) => {
      if (a[2] !== b[2] || b[2] !== c[2] || a[2] <= 0) return false
      return cross(sub(b,a), sub(p,a))[2] >= 0 &&
             cross(sub(c,b), sub(p,b))[2] >= 0 &&
             cross(sub(a,c), sub(p,c))[2] >= 0
    })
  }
  assert.equal(materialAt(0,0), false)
  for (const x of [-35,35]) for (const y of [-20,20]) {
    assert.equal(materialAt(x,y), false)
    assert.equal(materialAt(x+1.9,y), false)
    assert.equal(materialAt(x+2.1,y), true)
  }
})

test("reject malformed triangles, open boundaries, duplicate faces and inside-out shells", () => {
  const part = createEnclosure().mesh().at(-1)!
  const raw = part.triangles
  const reject = (triangles: Float32Array) => assert.throws(() => stl({ ...part, triangles }))
  reject(new Float32Array())
  reject(raw.slice(1))
  reject(raw.slice(TRIANGLE))
  reject(new Float32Array([...raw, ...raw.slice(0, TRIANGLE)]))
  reject(raw.slice().fill(NaN, 0, 1))
  reject(raw.slice().fill(Infinity, 0, 1))
  reject(raw.slice().fill(0, 0, TRIANGLE))
  const flipped = raw.slice()
  for (let i = 0; i < raw.length; i += TRIANGLE) {
    flipped.set(raw.subarray(i + COMPONENTS, i + 2*COMPONENTS), i)
    flipped.set(raw.subarray(i, i + COMPONENTS), i + COMPONENTS)
  }
  reject(flipped)
  // A small inverted component must fail even when the total volume is positive.
  reject(new Float32Array([...raw, ...flipped.map(v => v/2)]))
})

test("reject closed tetrahedra sharing a lone nonmanifold vertex", () => {
  const x = [1,0,0], y = [0,1,0], z = [0,0,1]
  const left = [ORIGIN,y,x, ORIGIN,z,y, ORIGIN,x,z, x,y,z].flat()
  const right = [ORIGIN,x,y, ORIGIN,y,z, ORIGIN,z,x, x,z,y].flat().map(v => -v)
  const part = createEnclosure().mesh().at(-1)!
  for (const vertices of [left, right]) stl({ ...part, triangles: new Float32Array(vertices) })
  const triangles = new Float32Array([...left, ...right])
  assert.throws(() => stl({ ...part, triangles }), /fan/)
})
