import { createRequire } from "node:module"
import type { Kilograms, Newtons, Seconds, Vec3, Acceleration } from "./Units.ts"
import type { Motion, StressResult } from "./Studies.ts"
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
  step(dt: Seconds, substeps: number, ticks: number, force: Newtons, ...gravity: Vec3<Acceleration>): Motion
  stress(body: number, child: number, force: Newtons, resolution: number): Omit<StressResult, "passed" | "force">
}
interface Bindings {
  Mechanism: new (scene: Uint8Array, settings: Float64Array) => {
    grab(body:number, x:number, y:number, z:number): void
    drag(x:number, y:number, z:number): void
    step(seconds: Seconds): NativeState
    state(): NativeState
    release(): void
    reset(): void
  }
  Scene: new (ir: Uint8Array) => Scene
  optimize(lower: Float64Array, upper: Float64Array, initial: Float64Array, budget: number,
           objective: (point: Float64Array) => number): Float64Array
}
export const native: Bindings = createRequire(import.meta.url)(ADDON)
