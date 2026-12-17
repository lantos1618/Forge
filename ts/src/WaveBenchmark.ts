import { native, type WaveHistory } from "./Native.ts"
export type { WaveFrame, WaveHistory } from "./Native.ts"

const DEFAULT_GRID = 400

/** A dimensionless 1D verification problem independent of the assembly.
 * Each array samples cell centres in increasing x. The initial front
 * is already moving. Disable reaction for an inert comparison. */
export function waveBenchmark({cells=DEFAULT_GRID, reactive=true}: {
  cells?: 200 | 400 | 800
  reactive?: boolean
} = {}): WaveHistory {
  return native.waveBenchmark(cells,reactive)
}
