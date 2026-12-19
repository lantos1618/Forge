import {withWebGPU,type GridData} from "./WebGPUManifold.ts"
import type {WebGPUAdapter} from "./WebGPUAdapter.ts"
import { createRequire } from "node:module"
import type { Kilograms, Newtons, Seconds, Vec3, Acceleration, Pascals } from "./Units.ts"
import type { BarLoadCase, Motion, StressResult } from "./Studies.ts"
import type { NativeState } from "./Mechanism.ts"
import type { ManifoldBackend } from "./Manifold.ts"

const ADDON = "../build/cad.node"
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
  readonly builtWithMetal:boolean
  Manifold: new (pitchM:number,tubes:Float64Array,inlets:Float64Array,outlets:Float64Array,
                 backend?:ManifoldBackend|"v8-auto",groupWidth?:number,v8Groups?:number,adaptive?:boolean,
                 localTimeStepping?:boolean) => {
    adaptiveField():Float64Array
    checkpoint():Float64Array
    restore(state:Float64Array):void
    cells():number
    backend():"cpu"|"metal"|"webgpu"
    webgpuGrid():GridData
    loadWebgpu(cells:Float32Array,mass:number,energy:number):void
    /** Cell counts describe the current mesh. Work counters accumulate over the grid's lifetime. */
    profile():{submissions:number;substeps:number;gpuMs:number;waitMs:number;wallMs:number;
      /** Supplied by the WebGPU worker after its first completed batch. */
      adapter?:WebGPUAdapter;
      baseCells:number;fineCells:number;maxVolumeCells:number;meshChanges:number;
      minCells:number;maxCells:number;activeCellSteps:number;
      /** activeCellSteps and coarseCellSteps include the updates saved by paired fine steps. */
      coarseCellSteps:number;skippedCoarseSteps:number;pairedSteps:number;
      v8Groups:number;v8Dispatches:number;v8ParallelSubmissions:number}
    stepPacked(dt:number,charges:Float64Array):Float64Array
    /** Coupled GPU solve through the first step reaching the duration or step limit. */
    stepV8(params:Float64Array,state:Float64Array,durationMs:number,maxSteps:number):Float64Array
  }
  Exhaust: new (radiusM:number,stemM:number,headM:number) => {
    checkpoint(): Float64Array
    restore(state:Float64Array): void
    step(dt:number,mass:number,energy:number,volume:number,area:number):{
      mass:number; energy:number; jetJ:number; outletPa:number; probePa?:Float64Array
    }
  }
  waveBenchmark(cells:200|400|800, reactive:boolean): WaveHistory
  WaveVolume: new (nx:number, reactive:boolean, corrugated:boolean, backend?:"auto"|"cpu"|"metal",beam?:Float64Array) => {
    backend():"cpu"|"metal"
    /** Dimensionless tip, tip velocity, total X load and damping loss. */
    beamState():Float64Array
    /** GPU execution time for the last output interval. CPU runs report zero. */
    lastGpuMs():number
    /** Interleaved dimensionless pressure and reacted fraction, x fastest. */
    fields():Float32Array
    step():void
    checkpoint():Float64Array
    /** A same-backend checkpoint in native precision, for live replay. */
    snapshot():Float64Array|Float32Array
    restore(saved:Float64Array|Float32Array):void
  }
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
const binding: Bindings = createRequire(import.meta.url)(ADDON)
export const native: Bindings = {...binding,Manifold:withWebGPU(binding.Manifold)}
