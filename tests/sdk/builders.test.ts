import { test } from "node:test"
import assert from "node:assert/strict"
import { b, u, Mate, Axis, type Infer, type Vec3, type Acceleration } from "../../sdk/ModelBuilders.ts"
import { encode } from "../../sdk/IrEncoder.ts"

const controls = b.inputs({ width: b.mm(80).range(40, 200), travel: b.mm(20).range(0, 40) })
const slotLength = 16, slotWidth = 4, slotRadius = slotWidth / 2
const invalidRadii = [0, -slotRadius, slotRadius + 0.01, Number.NaN, Number.POSITIVE_INFINITY]
const alloy = b.material({
  density: u.kgPerM3(2700), youngsModulus: u.GPa(68.9), poissonsRatio: 0.33,
  yieldStrength: u.MPa(276), friction: 0.42, restitution: 0.2, color: "#a8b5c2",
})

function enclosure({ width, travel }: Infer<typeof controls>) {
  const mounts = b.circle(2).grid(2, 2, width - 10, 40)
  const frame = b.rect(width, 50).cut(b.rect(width - 20, 30)).cut(mounts)
    .extrude(3).material(alloy).expose({ mounts })
  const plate = b.rect(width - 20, 30).extrude(3).material(alloy)
  const handle = b.rect(24, 8).add(b.circle(4).at(12, 0).symX()).extrude(6)
    .material(alloy).at(0, 4).on(plate.top)
  const cover = b.assembly({ plate, handle })
  return b.assembly({ frame, cover }).resolve(p => [
    Mate.fix(p.frame), Mate.coplanar(p.cover.parts.plate.faces.back, p.frame.faces.back),
  ]).joints(p => ({
    coverSlide: b.joint.slide(p.frame, p.cover, {
      axis: Axis.X, limits: [0, travel], damping: u.NsPerM(0.35),
      spring: { rate: u.NPerM(80), freeLength: u.mm(30) },
    }),
  }))
}

test("graph keeps SI units separate from sketch and control millimetres", () => {
  const gravity: Vec3<Acceleration> = Axis.NegZ.scale(u.mPerS2(9.81))
  assert.deepEqual(gravity, [0, 0, -9.81])
  assert.equal(alloy.youngsModulus, 68.9e9)
  const model = enclosure({ width: controls.width.value, travel: controls.travel.value })
  const slide = model.jointsMap.coverSlide
  assert.equal(slide.spring?.freeLength, 0.03)
  assert.deepEqual(slide.limits, [0, 20])
  assert.equal(model.parts.cover.parts.handle.bottom, 3)
  assert.equal(model.parts.cover.parts.handle.top, 9)
  assert.equal(model.parts.frame.refs.mounts.tagId, model.parts.frame.shape.children[1].tagId)
  assert.ok(Object.isFrozen(slide.limits) && Object.isFrozen(model.parts.frame.shape.children))
  if (false) {
    // @ts-expect-error unknown control
    enclosure({ width: 20, height: 5 })
    // @ts-expect-error SI lengths cannot be used as raw sketch millimetres
    b.rect(u.mm(10), 8)
    // @ts-expect-error an SI force is not a pressure
    b.material({ ...alloy, youngsModulus: u.N(50) })
    // @ts-expect-error feature names are inferred from expose()
    model.parts.frame.refs.missing
    // @ts-expect-error joint names are inferred from joints()
    model.jointsMap.bad
    // @ts-expect-error nested assembly keys are type checked
    model.parts.cover.parts.bad
  }
})

test("two mounts of one assembly preserve local references and stable feature IDs", () => {
  const module = enclosure({ width: 80, travel: 10 })
  const twin = b.assembly({ left: module, right: module })
  const { left, right } = twin.parts
  assert.notEqual(left.parts.frame.refs.mounts.tagId, right.parts.frame.refs.mounts.tagId)
  assert.equal(right.jointsMap.coverSlide.a, right.parts.frame)
  assert.equal(right.jointsMap.coverSlide.b, right.parts.cover)
  const mate = right.constraints[1]
  assert.ok(mate.kind === "coplanar")
  assert.equal(mate.a, right.parts.cover.parts.plate.faces.back)
  assert.equal(mate.b, right.parts.frame.faces.back)
  const resized = b.assembly({ right: enclosure({ width: 100, travel: 30 }), left: module })
  assert.deepEqual(resized.parts.right.parts.frame.refs.mounts, right.parts.frame.refs.mounts)
  assert.throws(() => twin.resolve(() => [Mate.fix(module.parts.frame)]))
})

test("invalid geometry, material properties, control ranges and cross-part refs fail early", () => {
  assert.throws(() => b.mm(3).range(5, 8))
  assert.throws(() => b.circle(-1))
  assert.throws(() => b.poly([[0, 1], [1, 1], [0, 1]]))
  assert.throws(() => b.material({ ...alloy, poissonsRatio: 0.5 }))
  assert.throws(() => b.rect(10, 10).extrude(2).expose({ hole: b.circle(1) }))
  const source = b.rect(10, 10)
  const pattern = source.intersect(b.circle(4).symXY()).flipY().grid(2, 1, 8, 0)
  assert.equal(source.op, "rect")
  assert.deepEqual(pattern.args, [2, 1, 8, 0])
})

test("round lowers a rectangle, capsule and circle into existing wire operations", () => {
  const raw = b.rect(slotLength, slotWidth)
  const slot = raw.round(slotRadius)
  const upright = b.rect(slotWidth, slotLength).round(slotRadius)
  const disk = b.rect(slotWidth, slotWidth).round(slotRadius)
  const rounded = raw.round(1)
  assert.equal(raw.op, "rect")
  assert.deepEqual(slot.children[0].args, [2, 1, slotLength - slotWidth, 0])
  assert.deepEqual(slot.children[1].args, [slotLength - slotWidth, slotWidth])
  assert.deepEqual(upright.children[0].args, [1, 2, 0, slotLength - slotWidth])
  assert.deepEqual(upright.children[1].args, [slotWidth, slotLength - slotWidth])
  assert.equal(disk.op, "circle")
  assert.deepEqual(disk.args, [slotRadius])
  assert.deepEqual(rounded.children[0].children[0].args, [2, 2, slotLength - 2, slotWidth - 2])
  const plate = b.rect(60, 30).cut(slot.at(0, -8)).extrude(3).material(alloy).expose({ slot })
  const model = b.assembly({ plate })
  assert.equal(model.parts.plate.refs.slot.tagId, model.parts.plate.shape.children[1].children[0].tagId)
  assert.doesNotThrow(() => encode(model))
  for (const radius of invalidRadii) assert.throws(() => raw.round(radius), RangeError)
  assert.throws(() => raw.at(1, 0).round(slotRadius), TypeError)
  assert.throws(() => raw.cut(slot).round(slotRadius), TypeError)
  assert.throws(() => b.circle(slotRadius).round(slotRadius), TypeError)
  if (false) {
    // @ts-expect-error corner radius uses sketch millimetres
    raw.round(u.mm(slotRadius))
  }
})

test("combining sketches at the same path in separate builds preserves both geometries", () => {
  const sketch = (width: number) => b.assembly({ leg: b.rect(width, 10).extrude(2) }).parts.leg.shape
  const narrow = sketch(12), wide = sketch(22)
  assert.equal(narrow.tagId, wide.tagId)
  const pair = narrow.add(wide.at(17, 0)).extrude(2).material(alloy).expose({ narrow, wide })
  const assembly = b.assembly({ pair: pair.expose({ second: pair.refs.wide }) })
  const { shape, refs } = b.assembly({ assembly }).parts.assembly.parts.pair
  const [left, translated] = shape.children
  const right = translated.children[0]
  assert.deepEqual(left.args, [12, 10])
  assert.deepEqual(right.args, [22, 10])
  assert.notEqual(refs.narrow.tagId, refs.wide.tagId)
  assert.equal(refs.narrow.tagId, left.tagId)
  assert.equal(refs.wide.tagId, right.tagId)
  assert.equal(refs.second.tagId, refs.wide.tagId)
})

test("binary scene uses SI lengths and preserves the profile tag without a number conversion", () => {
  const scene = b.assembly({ bar: b.rect(24, 8).extrude(4).on(2).material(alloy) })
  const wire = encode(scene)
  const data = Buffer.from(wire.bytes)
  let cursor = 0
  function next(size: number) {
    const offset = cursor
    cursor += size
    return offset
  }
  const word = () => data.readUInt32LE(next(Uint32Array.BYTES_PER_ELEMENT))
  const scalar = () => data.readDoubleLE(next(Float64Array.BYTES_PER_ELEMENT))
  const signature = 0x01444143, rectangle = 0
  assert.equal(word(), signature)
  assert.equal(word(), 1) // bodies
  assert.equal(word(), 1) // solids in the first body
  assert.equal(data[cursor++], rectangle)
  assert.equal(data.readBigUInt64LE(next(BigUint64Array.BYTES_PER_ELEMENT)), scene.parts.bar.shape.tagId)
  assert.deepEqual([scalar(), scalar(), scalar(), scalar()], [0.024, 0.008, 0.004, 0.002])
  assert.deepEqual(Array.from({ length: 7 }, scalar), [
    alloy.density, alloy.youngsModulus, alloy.poissonsRatio, alloy.yieldStrength,
    alloy.friction, alloy.restitution, alloy.damping,
  ])
  assert.equal(word(), 0xa8b5c2)
  assert.equal(word(), 0) // mates
  assert.equal(word(), 0) // joints
  assert.equal(cursor, data.length)
})

test("rigid groups retain child indices and reject stale references, nested joints and oversized grids", () => {
  const build = () => enclosure({ width: 80, travel: 20 })
  const assembly = build()
  const wire = encode(assembly)
  const { frame, cover } = assembly.parts
  assert.deepEqual(wire.location(frame), { body: 0, child: 0 })
  assert.deepEqual(wire.location(cover.parts.plate), { body: 1, child: 0 })
  assert.deepEqual(wire.location(cover.parts.handle), { body: 1, child: 1 })
  assert.equal(wire.jointIds.get(assembly.jointsMap.coverSlide), 0)
  assert.deepEqual(encode(build()).bytes, wire.bytes)
  assert.throws(() => wire.location(build().parts.frame), /instance/)
  assert.throws(() => encode(b.assembly({ assembly })), /rigid groups/)
  const large = b.circle(1).grid(100, 100, 300, 300).extrude(2).material(alloy)
  assert.throws(() => encode(b.assembly({ large })), /capacity/)
})
