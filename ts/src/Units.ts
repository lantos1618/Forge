// Quantities passed to physics and materials store SI values. Controls use
// plain numbers in their declared units and reject already-converted SI.
declare const UnitBrand: unique symbol
export type Unit<Tag extends string> = number & { readonly [UnitBrand]: Tag }
export type Scalar = number & { readonly [UnitBrand]?: never }
export type Millimeters = Scalar
export type Meters = Unit<"m">
export type Length = Meters
export type Pascals = Unit<"Pa">
export type Newtons = Unit<"N">
export type Kilograms = Unit<"kg">
export type Seconds = Unit<"s">
export type Density = Unit<"kg/m³">
export type Stiffness = Unit<"N/m">
export type Damping = Unit<"Ns/m">
export type Acceleration = Unit<"m/s²">
export type Velocity = Unit<"m/s">
export type Radians = Unit<"rad">
export type RotaryDamping = Unit<"N·m·s/rad">
export type Vec3<T extends number = number> = readonly [T, T, T]

const MILLI = 1e-3
const MICRO = 1e-6
const MEGA = 1e6
const GIGA = 1e9
const PA_PER_BAR = 1e5
const RAD_PER_DEGREE = Math.PI / 180

function quantity<Q extends number>(scale = 1) {
  return (value: Scalar): Q => {
    const si = value * scale
    if (!Number.isFinite(value) || !Number.isFinite(si)) throw new RangeError("Expected a finite quantity")
    return si as Q
  }
}

export const u = Object.freeze({
  mm: quantity<Length>(MILLI), m: quantity<Length>(),
  mg: quantity<Kilograms>(MICRO), g: quantity<Kilograms>(MILLI), kg: quantity<Kilograms>(),
  ms: quantity<Seconds>(MILLI), s: quantity<Seconds>(),
  Pa: quantity<Pascals>(), bar: quantity<Pascals>(PA_PER_BAR),
  MPa: quantity<Pascals>(MEGA), GPa: quantity<Pascals>(GIGA),
  N: quantity<Newtons>(), NPerM: quantity<Stiffness>(), NsPerM: quantity<Damping>(),
  deg: quantity<Radians>(RAD_PER_DEGREE), rad: quantity<Radians>(), NmsPerRad: quantity<RotaryDamping>(),
  kgPerM3: quantity<Density>(), mPerS: quantity<Velocity>(), mPerS2: quantity<Acceleration>(),
})

export type AxisVector = Vec3 & { scale<T extends number>(magnitude: T): Vec3<T> }

function axis(x: number, y: number, z: number): AxisVector {
  const vector = [x, y, z] as const
  // Keep the unit direction serializable as a plain triplet.
  Object.defineProperty(vector, "scale", {
    value<T extends number>(magnitude: T): Vec3<T> {
      if (!Number.isFinite(magnitude)) throw new RangeError("Expected a finite magnitude")
      return Object.freeze([x * magnitude, y * magnitude, z * magnitude]) as Vec3<T>
    },
  })
  return Object.freeze(vector) as AxisVector
}

export const Axis = Object.freeze({
  X: axis(1, 0, 0), Y: axis(0, 1, 0), Z: axis(0, 0, 1),
  NegX: axis(-1, 0, 0), NegY: axis(0, -1, 0), NegZ: axis(0, 0, -1),
})
