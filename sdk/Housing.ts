import type { Material } from "./ModelBuilders.ts"
import type { Density, Millimeters, Pascals } from "./Units.ts"

// Illustrative modal damping for an assembled housing. Contact damping
// on a rigid material is a different quantity.
const DEFAULT_DAMPING_RATIO = 0.02
const INVALID_HOUSING = "Expected positive housing dimensions, density and modulus, Poisson ratio in (-1, 0.5) and damping ratio in (0, 1)"

interface ElasticProperties {
  readonly densityKgM3: Density
  readonly youngPa: Pascals
  readonly poisson: number
}
interface Shell {
  /** Inside radius and full unsupported barrel dimensions, before any display cut. */
  readonly radiusMM: Millimeters
  readonly thicknessMM: Millimeters
  readonly lengthMM: Millimeters
  /** Thickness of the stationary end plate. */
  readonly capMM: Millimeters
}
export interface Housing extends Shell, ElasticProperties {
  readonly dampingRatio: number
  readonly capMaterial?: ElasticProperties
}

function elastic({densityKgM3, youngPa, poisson}: ElasticProperties): ElasticProperties {
  if (!(Number.isFinite(densityKgM3) && densityKgM3>0 && Number.isFinite(youngPa) && youngPa>0 &&
        Number.isFinite(poisson) && poisson>-1 && poisson<0.5)) throw new RangeError(INVALID_HOUSING)
  return Object.freeze({densityKgM3,youngPa,poisson})
}

// Validate plain custom study data at the serialization boundary as well
// as builder-created chamber descriptions.
export function validatedHousing(value: Housing): Housing {
  const {radiusMM,thicknessMM,lengthMM,capMM,dampingRatio,capMaterial}=value
  if (![radiusMM,thicknessMM,lengthMM,capMM,dampingRatio].every(v=>Number.isFinite(v) && v>0) ||
      dampingRatio>=1) throw new RangeError(INVALID_HOUSING)
  return Object.freeze({...elastic(value),radiusMM,thicknessMM,lengthMM,capMM,dampingRatio,
    ...(capMaterial!==undefined && {capMaterial:elastic(capMaterial)})})
}

function properties(material: Material) {
  return {densityKgM3:material.density, youngPa:material.youngsModulus, poisson:material.poissonsRatio}
}

export function housing(material: Material, options: Shell & {capMaterial?:Material, dampingRatio?:number}) {
  const {capMaterial,dampingRatio=DEFAULT_DAMPING_RATIO,...shell}=options
  return validatedHousing({...shell,...properties(material),dampingRatio,
    ...(capMaterial!==undefined && {capMaterial:properties(capMaterial)})})
}
