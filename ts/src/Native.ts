import { createRequire } from "node:module"
import type { Kilograms, Newtons, Seconds, Vec3, Acceleration, Pascals } from "./Units.ts"
import type { BarLoadCase, Motion, StressResult } from "./Studies.ts"
import type { NativeState } from "./Mechanism.ts"

const ADDON = "../../cpp/build/cad.node"
export interface Body {
  readonly mass: Kilograms
  readonly translation: Float64Array
  readonly rotation: Float64Array
}
export interface SolidMesh {
  readonly mass: Kilograms
  readonly triangles: Float32Array
  readonly edges: Float32Array
}
export interface Resolution {
  readonly degreesOfFreedom: number
  readonly residual: number
}
export interface Scene {
  resolve(): Resolution
  body(index: number): Body
  mesh(body: number, child: number): SolidMesh
  begin(joint: number): Motion
  checkpoint(): { readonly bytes: number; readonly state: object }
  restore(state: object): Motion
  step(dt: Seconds, substeps: number, ticks: number, force: Newtons, ...gravity: Vec3<Acceleration>): Motion
  stress(body: number, child: number, force: Newtons, resolution: number,
         loadCase?: BarLoadCase): Omit<StressResult, "passed" | "force">
}
export interface WaveFrame {
  readonly time:number
  readonly front:number
  readonly pressure:Float64Array
  readonly reacted:Float64Array
}
interface Budget {
  readonly initial:number
  readonly final:number
  readonly netInflow:number
}
export interface WaveHistory {
  readonly mass:Budget
  readonly energy:Budget
  readonly xMin:number
  readonly xMax:number
  readonly frames:readonly WaveFrame[]
}
interface Bindings {
  Exhaust: new (radiusM:number,stemM:number,headM:number) => {
    checkpoint(): Float64Array
    restore(state:Float64Array): void
    step(dt:number,mass:number,energy:number,volume:number,area:number):{
      mass:number; energy:number; jetJ:number; outletPa:number; probePa?:Float64Array
    }
  }
  waveBenchmark(cells:200|400|800, reactive:boolean): WaveHistory
  Mechanism: new (scene: Uint8Array, settings: Float64Array) => {
    coilProperties(index:number): {
      rate:number; mass:Kilograms; solidHeight:number; peakStressPerMetre:number
      inner:Float64Array; outer:Float64Array
    }
    grab(body:number, x:number, y:number, z:number): void
    drag(x:number, y:number, z:number): void
    setSupply(supplying:boolean): void
    setSupplyPressure(pressure:Pascals): void
    step<Field extends boolean = true>(seconds: Seconds, airField?: Field): NativeState<Field>
    state<Field extends boolean = true>(airField?: Field): NativeState<Field>
    release(): void
    reset(): void
  }
  Scene: new (ir: Uint8Array) => Scene
  optimize(lower: Float64Array, upper: Float64Array, initial: Float64Array, budget: number,
           objective: (point: Float64Array) => number): Float64Array
}
export const native: Bindings = createRequire(import.meta.url)(ADDON)
