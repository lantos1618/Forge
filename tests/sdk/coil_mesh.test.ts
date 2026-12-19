import assert from "node:assert/strict"
import { test } from "node:test"
import { strFromU8, unzipSync } from "fflate"
import createLever from "../../examples/04-lever.ts"
import { indexedMesh } from "../../plugins/Mesh.ts"
import { stl } from "../../plugins/Stl.ts"
import { coilMesh } from "../../sdk/CoilMesh.ts"
import type { MeshPart } from "../../sdk/Engine.ts"
import type { CoilDescription, RigidPose } from "../../sdk/Mechanism.ts"
import { u } from "../../sdk/Units.ts"
import { session } from "../../sdk/viewer.ts"

const RETURN = "returnSpring", STL = "stl", ASSEMBLY = "3mf"
const FILE = "3D/3dmodel.model", BASE64 = "base64"
const XYZ = 3, EPSILON = 2e-8, MASS_EPSILON = 1e-12
const IDENTITY: RigidPose = { rotation:[1,0,0,0], translation:[0,0,0] }
const QUARTER: RigidPose = { rotation:[Math.SQRT1_2,0,-Math.SQRT1_2,0], translation:[0,0,0] }
const COMPRESSION = u.mm(12)
const SAMPLE: CoilDescription = {
  name:RETURN, a:0, b:1, start:[0,0,0], end:[24,0,0], wireDiameter:1, meanDiameter:8,
  turns:4, freeLength:24, solidHeight:5, method:"beam", color:"#887766", mass:u.mg(636),
  rate:4500, yieldStrength:1e9, inner:[], outer:[], peakStressPerMetre:0,
}

function near(value: number, expected: number) {
  assert.ok(Math.abs(value-expected)<EPSILON, value+" vs "+expected)
}

// The two circular cut faces stay perpendicular to the wire, so the mean
// rim positions give the centreline endpoints even as pitch changes.
function checkRims(mesh: MeshPart, first: number, last: number) {
  const half = mesh.edges.length/2
  for (const [index,x] of [first,last].entries()) {
    const rim = mesh.edges.subarray(index*half, (index+1)*half)
    const centre = [0,0,0]
    for (let i=0; i<half; ++i) centre[i%XYZ] += rim[i]*XYZ/half
    near(centre[0], x)
    near(centre[1], -u.mm(SAMPLE.meanDiameter)/2)
    near(centre[2], 0)
    for (let i=0; i<half; i+=XYZ) {
      near(Math.hypot(...centre.map((c,j) => rim[i+j]-c)), u.mm(SAMPLE.wireDiameter)/2)
    }
  }
}

test("spring wire stays closed at free length, under compression and at coil bind", () => {
  const relaxed = coilMesh(SAMPLE)
  const gauge = u.mm(SAMPLE.wireDiameter)/2
  const end = u.mm(SAMPLE.freeLength)
  const move = (x:number) => coilMesh(SAMPLE, [{ ...IDENTITY, translation:[x,0,0] }, IDENTITY])
  const loaded = move(COMPRESSION), bound = move(end)
  checkRims(relaxed, gauge, end-gauge)
  checkRims(loaded, COMPRESSION+gauge, end-gauge)
  checkRims(bound, end-u.mm(SAMPLE.solidHeight)+gauge, end-gauge)
  assert.deepEqual(move(-COMPRESSION), relaxed)
  for (const part of [relaxed,loaded,bound]) {
    assert.deepEqual(part.path,[RETURN])
    assert.equal(part.mass,SAMPLE.mass)
    const { vertices, faces } = indexedMesh(part)
    assert.equal(vertices.length-faces.length/2, 2)
  }
})

test("a 3D change of frame rotates the entire helix including the winding phase", () => {
  const rest = coilMesh(SAMPLE)
  const rotated = coilMesh(SAMPLE, [QUARTER,QUARTER])
  const a = rest.triangles, b = rotated.triangles
  for (let i=0; i<a.length; i+=XYZ) {
    near(b[i],-a[i+2])
    near(b[i+1],a[i+1])
    near(b[i+2],a[i])
  }
})

test("the spring contributes mass and exports as a separate part in the current pose", async () => {
  const engine = createLever()
  const { bodies, coils } = engine.mechanism!.description
  const wire = coils.find(c => c.name===RETURN)!
  const parts = engine.mesh()
  const part = parts.findIndex(p => p.path[0]===RETURN)
  assert.ok(part>=0 && wire.mass>0)
  assert.equal(parts[part].mass,wire.mass)
  assert.ok(Math.abs(parts.reduce((sum,p)=>sum+p.mass,0)-engine.resolve().mass)<MASS_EPSILON)
  const pose = bodies.map((_,i): RigidPose => i===wire.a
    ? { ...IDENTITY, translation:[COMPRESSION,0,0] } : IDENTITY)
  const update = session(engine)
  const selected = await update({tool:STL,part,pose})
  assert.ok("data" in selected && selected.data)
  const posed = coilMesh(wire,pose)
  assert.notDeepEqual(posed.triangles,parts[part].triangles)
  assert.deepEqual(Buffer.from(selected.data,BASE64),Buffer.from(stl(posed)))
  const assembly = await update({tool:ASSEMBLY,pose})
  assert.ok("data" in assembly && assembly.data)
  const xml = strFromU8(unzipSync(Buffer.from(assembly.data,BASE64))[FILE])
  assert.ok(xml.includes('name="'+RETURN+'"'))
  assert.equal(xml.match(/<object /g)?.length,parts.length)
  assert.deepEqual(engine.mesh()[part],parts[part])
})
