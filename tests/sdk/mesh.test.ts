import assert from "node:assert/strict"
import { test } from "node:test"
import { b, u, Mate, createEngine, type MeshPart } from "../../sdk/index.ts"
import { Aluminium6061, Controls, createEnclosure } from "../../examples/02-enclosure.ts"

const XYZ = 3
const TRIANGLE = 3 * XYZ
const SEGMENT = 2 * XYZ
const FLOAT_TOLERANCE = 1e-8
const MASS_TOLERANCE = 1e-12
const X = 0, Y = 1, Z = 2
const KEY = "rod.1"

function extent(part: MeshPart, axis: number, minMM: number, maxMM: number) {
  for (const vertices of [part.triangles, part.edges]) {
    let lo = Infinity, hi = -Infinity
    for (let i = axis; i < vertices.length; i += XYZ) {
      lo = Math.min(lo, vertices[i])
      hi = Math.max(hi, vertices[i])
    }
    assert.ok(Math.abs(lo - u.mm(minMM)) < FLOAT_TOLERANCE, `low ${lo} m`)
    assert.ok(Math.abs(hi - u.mm(maxMM)) < FLOAT_TOLERANCE, `high ${hi} m`)
  }
}

test("meshes follow resolved assembly poses and preserve child materials, mass and identity", () => {
  const engine = createEnclosure()
  const parts = engine.mesh()
  const solved = engine.resolve()
  assert.equal(engine.controls, Controls)
  assert.equal(engine.hasPhysics, true)
  assert.equal(engine.joints.coverSlide.b, solved.parts.cover)
  assert.equal(engine.joints.leftWeld.b, solved.parts.left)
  assert.deepEqual(parts.map(p => p.path), [
    ["frame"], ["cover", "plate"], ["cover", "handle"], ["left"], ["right"], ["stop"],
  ])
  for (const part of parts) {
    assert.ok(part.triangles instanceof Float32Array && part.triangles.length > 0)
    assert.ok(part.edges instanceof Float32Array && part.edges.length > 0)
    assert.equal(part.triangles.length % TRIANGLE, 0)
    assert.equal(part.edges.length % SEGMENT, 0)
    assert.ok(part.triangles.every(Number.isFinite) && part.edges.every(Number.isFinite))
  }
  const [frame, plate, handle] = parts
  assert.equal(frame.color, Aluminium6061.color)
  assert.equal(handle.color, solved.parts.cover.parts.handle.mat?.color)
  assert.ok(Math.abs(plate.mass + handle.mass - solved.bodies.cover.mass) < MASS_TOLERANCE)
  assert.ok(Math.abs(parts.reduce((sum,p) => sum + p.mass, 0) - solved.mass) < MASS_TOLERANCE)
  extent(frame, X, -40, 40)
  extent(plate, Z, 3, 6)
  extent(handle, Z, 6, 12)

  // Reused native scratch buffers must never leak into a prior snapshot.
  plate.triangles.fill(NaN)
  assert.ok(engine.mesh()[1].triangles.every(Number.isFinite))
  engine.set({ width: 120, thickness: 5 })
  const revised = engine.mesh()
  extent(revised[0], X, -60, 60)
  extent(revised[2], Z, 10, 16)
  extent(frame, X, -40, 40)
  assert.notEqual(engine.joints.coverSlide.b, solved.parts.cover)
})

test("a nested solid rotates into world coordinates and keeps literal path components", () => {
  const plate = b.rect(10, 10).extrude(4).material(Aluminium6061)
  const rod = b.rect(8, 2).extrude(3).material(Aluminium6061)
  const group = b.assembly({ holder: b.assembly({ [KEY]: rod }) })
  const model = () => b.assembly({ plate, group }).resolve(p => {
    const a = p.group.parts.holder.parts[KEY].faces, base = p.plate.faces
    return [Mate.fix(p.plate), Mate.flush(a.left, base.top),
      Mate.flush(a.bottom, base.right), Mate.flush(a.back, base.back)]
  })
  const engine = createEngine({ controls: b.inputs({}), model })
  const [, mesh] = engine.mesh()
  assert.equal(engine.hasPhysics, false)
  assert.deepEqual(mesh.path, ["group", "holder", KEY])
  extent(mesh, X, 5, 8)
  extent(mesh, Y, -5, -3)
  extent(mesh, Z, -4, 4)
})
