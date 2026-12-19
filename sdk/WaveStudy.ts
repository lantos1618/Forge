import { native } from "./Native.ts"
import type { Vec3 } from "./Units.ts"
import type { StudyVolume } from "./StudyPlayback.ts"
import type { PressureField, StudySystem, SystemCheckpoint, SystemState } from "./Systems.ts"

// The native benchmark advances adaptive substeps between 101 output times.
const endTime=2.2, intervals=100, msPerUnit=1000
const aspect=4, channels=2, pressureMax=3
const BAD_FIELD="Wave field size does not match the volume"
const BAD_CLOCK="Use waveClock for the dimensionless wave solver"
const waveLabel="Wave", backendLabels={cpu:"CPU",metal:"Metal"}
const frontLabels=["Planar","Corrugated"], reactionLabels=["off","on"]
const units="dimensionless", defaultBox={lowerMM:[-160,-40,0],upperMM:[160,40,80]} as const
export const waveClock=Object.freeze({intervals,intervalMs:endTime*msPerUnit/intervals,dimensionless:true,playbackScale:1})
export const waveGrids=Object.freeze([64,80,96,128,144,160,176,192,208,224,240,256,288,320])
export const waveBackends=Object.freeze(["auto","cpu","metal"] as const)
export type WaveBackend=typeof waveBackends[number]

export interface WaveOptions {
  readonly nx?:number
  readonly reactive?:boolean
  readonly corrugated?:boolean
  readonly backend?:WaveBackend
  /** CAD coordinates map the field and its embedded solids to 4 × 1 × 1. */
  readonly lowerMM?:Vec3
  readonly upperMM?:Vec3
}

/** The two channels are pressure and reacted fraction, X fastest. */
export function wavePressure({shape}:StudyVolume,data:Float32Array):PressureField {
  const [nx,ny,nz]=shape
  if (data.length!==channels*nx*ny*nz) throw new RangeError(BAD_FIELD)
  return {units,shape,pressure:(i,j,k)=>data[channels*(i+nx*(j+ny*k))] || NaN}
}

export function waveSystem({nx=waveGrids[0],reactive=true,corrugated=true,backend="auto",
  lowerMM=defaultBox.lowerMM,upperMM=defaultBox.upperMM}:WaveOptions={}) {
  const side=nx/aspect
  const volume:StudyVolume={shape:[nx,side,side],lowerMM,upperMM,pressureMax}
  const resolution=`${nx} × ${side} × ${side} cells`
  const phaseLabel=`${frontLabels[Number(corrugated)]} · reaction ${reactionLabels[Number(reactive)]}`
  function snapshot(selected:WaveBackend,saved:Float32Array|Float64Array,beam?:Float64Array):SystemCheckpoint {
    return {bytes:saved.byteLength,restore:()=>start(selected,beam,saved)}
  }
  function start(requested:WaveBackend,beam?:Float64Array,saved?:Float32Array|Float64Array):SystemState {
    const solver=new native.WaveVolume(nx,reactive,corrugated,requested,beam)
    const selected=solver.backend()
    if (saved) solver.restore(saved)
    return {
      analysis:`3D wave · ${backendLabels[selected]} · ${units}`,resolution,
      advance:()=>solver.step(),
      checkpoint:()=>snapshot(selected,solver.snapshot(),beam),
      sample() {
        const volumeData=solver.fields()
        let peakPressure=0, totalReacted=0, gasCells=0
        for (let i=0;i<volumeData.length;i+=channels) {
          if (!volumeData[i]) continue
          ++gasCells
          peakPressure=Math.max(peakPressure,volumeData[i])
          totalReacted+=volumeData[i+1]
        }
        return {phaseLabel,peakPressure,meanReacted:totalReacted/gasCells,volumeData,
          ...(beam && {beamMotion:solver.beamState()}),
          pressureField:wavePressure(volume,volumeData)}
      },
    }
  }
  return {
    name:waveLabel,volume,
    start(clock,systems:readonly StudySystem[]=[]) {
      if (!clock.dimensionless || clock.intervalMs!==waveClock.intervalMs || clock.intervals>waveClock.intervals)
        throw new RangeError(BAD_CLOCK)
      const walls=systems.flatMap(s=>s.immersedBeam ? [s.immersedBeam] : [])
      if (walls.length>1) throw new RangeError("Only one immersed beam is supported per grid")
      const wall=walls[0]
      if (wall && lowerMM.some((v,i)=>v!==wall.lowerMM[i] || upperMM[i]!==wall.upperMM[i]))
        throw new RangeError("The wave and its beam must share the same CAD bounds")
      return start(backend,wall?.parameters.slice())
    },
  } satisfies StudySystem
}
