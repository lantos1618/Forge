import type { MeshPart } from "./Engine.ts"
import type { RigidPose } from "./Mechanism.ts"
import { b } from "./ModelBuilders.ts"

const BAKED=1
// Preserve the existing serialized index and public recorded spelling.
export const runModes=Object.freeze({live:0,baked:BAKED,recorded:BAKED})
export const runMode=b.choice(["Live","Baked"],runModes.live)
const XYZ=3, VECTOR=2*XYZ
const BAD_VECTORS="Expected finite XYZ positions and velocities in SI"

export interface FieldMesh extends MeshPart {
  readonly stressRatios?: Float32Array
}
export interface StudySample {
  readonly ms:number
  readonly pressureBar?:number
  readonly velocity?:number
  readonly stopN?:number
  readonly springN?:number
  readonly peakN?:number
  readonly loadN?:number
  readonly mm?:number
  readonly centerZ?:number
  readonly maxZ?:number
  readonly peakStress?:number
  readonly yieldStress?:number
  readonly spark?:number
  readonly exhaustKg?:number
  readonly exhaustJetJ?:number
  readonly vectors?:readonly number[]
  readonly gas?:readonly number[]
  readonly poses?:readonly RigidPose[]
  readonly replacement?:FieldMesh
  // Keep visual section cuts and amplified displacement out of CAD exports.
  readonly physical?:()=>MeshPart
}
export interface Study {
  readonly slide?:{readonly names:readonly string[], readonly axis:readonly number[]}
  readonly bodies?:readonly string[]
  readonly samples:readonly StudySample[]
  readonly playbackScale?:number
  readonly audioWav?:string
  readonly audioHz?:number
  readonly stalled?:boolean
  readonly live?:boolean
  readonly pressureScale?:number
  readonly speedScale?:number
}
// A live audio source consumes every integration step in a display interval.
// It returns mono PCM at its own sample rate, independently of the display.
export interface LiveAudio {
  readonly hz:number
  reset():void
  begin(startMs:number, durationMs:number, rate:number):{
    push(sample:StudySample):void
    finish():Float32Array
  }
}
export interface LiveStudy extends Omit<Study,"samples"|"audioHz"|"audioWav"> {
  readonly maxAdvanceMs?:number
  readonly frames:Iterator<StudySample>
  readonly audio?:LiveAudio
}

export function maximumSpeed(vectors:readonly number[]) {
  if (vectors.length%VECTOR || !vectors.every(Number.isFinite)) throw new RangeError(BAD_VECTORS)
  let speed=0
  for(let i=XYZ;i<vectors.length;i+=VECTOR)
    speed=Math.max(speed,Math.hypot(vectors[i],vectors[i+1],vectors[i+2]))
  return speed
}
