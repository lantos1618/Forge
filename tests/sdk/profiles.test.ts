import assert from "node:assert/strict"
import { test } from "node:test"
import { b, createEngine, type MeshPart } from "../../sdk/index.ts"
import { Aluminium6061, createEnclosure } from "../../examples/02-enclosure.ts"
import { section, svg, dxf } from "../../plugins/Profiles.ts"

const FRAME_WIDTH = 80, FRAME_HEIGHT = 50
const OPENING_WIDTH = 60, OPENING_HEIGHT = 30
const HOLES = 4, HOLE_RADIUS = 2
const CONTOURS = 2 + HOLES
const COORDINATE_TOLERANCE = 0.00001
const CHORD_AREA_TOLERANCE = 0.01
const RECTANGLE_POINTS = 4
const THICKNESS = 4
const FACE = 9
const MM_PER_METRE = 1_000
const CRLF = "\r\n"
type Point = [number, number]
const near = (value: number, expected: number, tolerance = COORDINATE_TOLERANCE) =>
  assert.ok(Math.abs(value-expected) < tolerance, `${value} vs ${expected}`)

function area(points: Point[]) {
  return points.reduce((sum,[x,y],i) => {
    const [u,v] = points[(i+1) % points.length]
    return sum + (x*v-y*u)/2
  },0)
}
function part(shape: ReturnType<typeof b.rect>): MeshPart {
  const body = shape.extrude(THICKNESS).material(Aluminium6061)
  return createEngine({ controls: b.inputs({}), model: () => b.assembly({ body }) }).mesh()[0]
}

test("The world-space section keeps the opening and four holes, with no diagonal lines", () => {
  const engine = createEnclosure()
  const [frame,plate] = engine.mesh()
  const { z, loops } = section(frame)
  near(z,engine.settings.thickness/2)
  assert.equal(loops.length,CONTOURS)
  const areas = loops.map(area).sort((a,b) => a-b)
  near(areas[0],-OPENING_WIDTH*OPENING_HEIGHT)
  near(areas.at(-1)!,FRAME_WIDTH*FRAME_HEIGHT)
  for (const hole of areas.slice(1,-1)) near(hole,-Math.PI*HOLE_RADIUS**2,CHORD_AREA_TOLERANCE)
  const cover = section(plate)
  near(cover.z,engine.settings.thickness*1.5)
  assert.equal(cover.loops.length,2)
  near(Math.min(...cover.loops.map(area)),-(12*4+Math.PI*2**2),CHORD_AREA_TOLERANCE)
  engine.set({ width: 120 })
  assert.match(svg(engine.mesh()[0]),/width="120mm"/)
})

test("SVG and ASCII DXF preserve one closed path per loop at millimetre scale", () => {
  const [frame] = createEnclosure().mesh()
  const { loops } = section(frame)
  const image = svg(frame)
  assert.match(image,/width="80mm" height="50mm" viewBox="-40 -25 80 50"/)
  const paths = [...image.matchAll(/<path d="M ([^"]+) Z"\/>/g)]
  assert.equal(paths.length,CONTOURS)
  for (const [i,path] of paths.entries()) {
    const points = path[1].split(" L ").map(p => p.split(" ").map(Number))
    assert.deepEqual(points,loops[i].map(([x,y]) => [x,-y]))
  }
  const drawing = dxf(frame)
  assert.match(drawing,/^([ -~]+\r\n)+$/)
  assert.ok(drawing.includes(["$INSUNITS","70","4"].join(CRLF)))
  assert.ok(drawing.endsWith(["0","ENDSEC","0","EOF",""].join(CRLF)))
  const entities = drawing.split("0\r\nLWPOLYLINE\r\n").slice(1)
  assert.equal(entities.length,CONTOURS)
  for (const [i,entity] of entities.entries()) {
    const values = entity.split(CRLF)
    const countIndex = values.indexOf("AcDbPolyline")+1
    assert.deepEqual(values.slice(countIndex,countIndex+4),["90",String(loops[i].length),"70","1"])
    for (const [j,[x,y]] of loops[i].entries()) {
      const at = countIndex+4+j*4
      assert.deepEqual(values.slice(at,at+4),["10",String(x),"20",String(y)])
    }
  }
})

test("Disconnected islands remain separate and the section avoids coplanar vertices", () => {
  const islands = part(b.rect(6,4).at(12,0).symX())
  const { loops } = section(islands)
  assert.equal(loops.length,2)
  for (const island of loops) {
    assert.equal(island.length,RECTANGLE_POINTS)
    near(area(island),6*4)
  }
  // Rotate a square by 45° about X so two opposite edges lie at mid-Z.
  const square = part(b.rect(10,THICKNESS))
  const t = square.triangles
  for (let i=0; i<t.length; i+=3) {
    const y = t[i+1], z = t[i+2] - Math.fround(THICKNESS / MM_PER_METRE)/2
    t[i+1] = (y-z)*Math.SQRT1_2
    t[i+2] = (y+z)*Math.SQRT1_2
  }
  const cut = section(square)
  assert.ok(Math.abs(cut.z)>0 && Math.abs(cut.z)<0.001)
  assert.equal(cut.loops.length,1)
  near(area(cut.loops[0]),10*(THICKNESS*Math.SQRT2-2*Math.abs(cut.z)))
})

test("Refuse damaged or intersecting shells instead of connecting nearby edges", () => {
  const box = part(b.rect(10,10))
  const triangles = box.triangles
  for (const invalid of [triangles.slice(FACE), triangles.slice(1), triangles.slice().fill(NaN)]) {
    assert.throws(() => svg({ ...box, triangles:invalid }),/mesh/i)
  }
  const other = part(b.rect(10,10).at(5,5))
  const crossed = new Float32Array([...triangles,...other.triangles])
  assert.throws(() => dxf({ ...box, triangles:crossed }),/cross/)
})
