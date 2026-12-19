import { wave, type EngineAudio } from "./ExhaustSound.ts"
import type { StudySample } from "./StudyPlayback.ts"
import type { V8Cylinder } from "./V8Cycle.ts"

// One linear transmission line per primary, four into one per bank.
// These illustrative pipe dimensions are acoustic parameters in SI,
// independent of the sectioned heads in the CAD example.
const HZ=48000, MS_PER_SECOND=1000, BANKS=2, CYLINDERS=8
const MAX_LIVE_SAMPLES=HZ, MAX_BAKE_SAMPLES=60*HZ, SAMPLE_EPS=1e-8
const PRIMARY_M=[0.72,0.66,0.61,0.58,0.48,0.51,0.37,0.39]
const TAIL_M=[1.79,1.96]
const PRIMARY_R=0.021,TAIL_R=0.032, SOUND_SPEED=485
const PRIMARY_AREA=Math.PI*PRIMARY_R**2, TAIL_AREA=Math.PI*TAIL_R**2
const LOSS_PER_METRE=0.105, MIC_DISTANCE=[0.38,1.23], HEADROOM=0.6
const SPLIT=2/(TAIL_AREA+CYLINDERS/BANKS*PRIMARY_AREA)
const PORT_BANDWIDTH_HZ=1400
const PORT_SMOOTH=-Math.expm1(-2*Math.PI*PORT_BANDWIDTH_HZ/HZ)
const OPEN_END_SMOOTH=-Math.expm1(-SOUND_SPEED/(HZ*TAIL_R))
const MONITOR_KNEE_PA=6, MONITOR_FULL_PA=80
const MONITOR_GAIN=HEADROOM/Math.asinh(MONITOR_FULL_PA/MONITOR_KNEE_PA)
const STORAGE_OVERHEAD=4096
const AIR_SPEED=343, PIPE_GAMMA=1.36, ATMOSPHERE=1e5, COURANT=0.67
const SLOPE=(PIPE_GAMMA+1)/(2*PIPE_GAMMA*ATMOSPHERE)
// Bound the characteristic speed so COURANT * (1 + MAX_CHANGE) < 1.
const MAX_CHANGE=0.45, PRESSURE_LIMIT=MAX_CHANGE/SLOPE
const BAD_BLOCK="Expected a positive playback rate and bounded audio duration"
const BAD_TRACE="Expected eight finite exhaust contributions per crank interval"

export interface V8Audio extends EngineAudio {
  readonly bytes:number
  fork():V8Audio
}

// The two ends of the tube exchange counter-propagating pressure waves.
// Each path arrives after L/c with a fixed loss per metre. Preallocating
// the history also makes it straightforward to branch a live recording.
function returnPath(length:number) {
  const n=Math.round(length*HZ/SOUND_SPEED)
  return {back:new Float64Array(n),at:0,gain:Math.exp(-length*LOSS_PER_METRE)}
}
function updateReturn(p:ReturnType<typeof returnPath>,back:number) {
  p.back[p.at]=p.gain*back
  p.at=(p.at+1)%p.back.length
}
function primary(length:number) {
  const path=returnPath(length)
  return {...path,out:new Float64Array(path.back.length)}
}
function tailpipe(length:number) {
  const n=Math.floor(length*HZ*COURANT/SOUND_SPEED)
  return {...returnPath(length),cells:new Float64Array(n),step:n*SOUND_SPEED/(HZ*length)}
}
type Channel=ReturnType<typeof tailpipe>

// In the larger pipes only, model outward pulse steepening with a weakly
// nonlinear simple wave. In gauge pressure, speed/c = 1 + SLOPE * p.
// Integrate this flux derivative and continue linearly outside its range.
// The return path stays linear. Neither path feeds back into the engine.
function flux(p:number) {
  const bounded=Math.max(-PRESSURE_LIMIT,Math.min(PRESSURE_LIMIT,p))
  return p+SLOPE*bounded*(p-bounded/2)
}
// Explicit finite volumes, minmod-limited face slopes and a half-step
// predictor. Positive characteristic speeds let us sweep in place.
function travel(pipe:Channel,input:number) {
  const {cells,step}=pipe
  let left=flux(input), previous=input
  const output=cells[cells.length-1]
  for (let i=0;i<cells.length;i++) {
    const p=cells[i], backward=p-previous, forward=i+1<cells.length ? cells[i+1]-p : 0
    const slope=backward*forward>0 ? (backward>0 ? Math.min(backward,forward) : Math.max(backward,forward)) : 0
    const courant=step*(1+Math.max(-MAX_CHANGE,Math.min(MAX_CHANGE,p*SLOPE)))
    const right=flux(p+(1-courant)*slope/2)
    cells[i]+=step*(left-right)
    left=right
    previous=p
  }
  return output
}
function emptyState() {
  return {
    fraction:0,primaries:PRIMARY_M.map(primary),tails:TAIL_M.map(tailpipe),
    flow:new Float64Array(CYLINDERS),area:new Float64Array(CYLINDERS),
    inlet:new Float64Array(CYLINDERS),filtered:new Float64Array(CYLINDERS),
    reflected:new Float64Array(BANKS),exitFlow:new Float64Array(BANKS),
    air:MIC_DISTANCE.map(d=>new Float64Array(Math.round(d*HZ/AIR_SPEED))), index:0,
  }
}
type State=ReturnType<typeof emptyState>

function sample(s:State) {
  let pa=0
  for (let bank=0;bank<BANKS;bank++) {
    const tail=s.tails[bank]
    const inward=tail.back[tail.at]
    // Pressure continuity and mass conservation at the four-into-one
    // collector. Scattered pressure = junction pressure − incident wave.
    let sum=TAIL_AREA*inward
    for (let i=bank;i<CYLINDERS;i+=BANKS) {
      const p=s.primaries[i]
      sum+=PRIMARY_AREA*p.out[p.at]
    }
    const junction=sum*SPLIT
    for (let i=bank;i<CYLINDERS;i+=BANKS) {
      const p=s.primaries[i],area=s.area[i]
      // Integrate signed flow across the 1° step before resampling.
      // Smooth the staircase at the port. A closed valve reflects the
      // return wave, an open curtain reduces the reflected fraction.
      s.inlet[i]+=PORT_SMOOTH*(s.flow[i]-s.inlet[i])
      s.filtered[i]+=PORT_SMOOTH*(s.inlet[i]-s.filtered[i])
      const reflection=(PRIMARY_AREA-area)/(PRIMARY_AREA+area)
      const incident=p.out[p.at]
      p.out[p.at]=p.gain*(SOUND_SPEED/PRIMARY_AREA*s.filtered[i]+reflection*p.back[p.at])
      updateReturn(p,junction-incident)
      s.flow[i]=s.area[i]=0
    }
    // Approximate open termination. Low frequencies reflect inverted,
    // while the shorter waves radiate more readily through the exit.
    const outward=travel(tail,(junction-inward)*tail.gain)
    s.reflected[bank]+=OPEN_END_SMOOTH*(-outward-s.reflected[bank])
    updateReturn(tail,s.reflected[bank])
    const massRate=(outward-s.reflected[bank])*TAIL_AREA/SOUND_SPEED
    // Two compact free-field radiators at different listening distances.
    // Delay before summing so one bank cannot cancel the other instantly.
    const air=s.air[bank], at=s.index%air.length
    pa+=air[at]
    air[at]=(massRate-s.exitFlow[bank])*HZ/(4*Math.PI*MIC_DISTANCE[bank])
    s.exitFlow[bank]=massRate
  }
  ++s.index
  const value=MONITOR_GAIN*Math.asinh(pa/MONITOR_KNEE_PA)
  return HEADROOM*Math.tanh(value/HEADROOM)
}

function monitor(limit:number,state=emptyState()):V8Audio {
  const bytes=STORAGE_OVERHEAD
    +state.primaries.reduce((n,p)=>n+p.out.byteLength+p.back.byteLength,0)
    +state.tails.reduce((n,p)=>n+p.cells.byteLength+p.back.byteLength,0)
    +[...state.air,state.flow,state.area,state.inlet,state.filtered,state.reflected,state.exitFlow]
      .reduce((n,b)=>n+b.byteLength,0)
  return {
    hz:HZ,bytes,
    reset() {state=emptyState()},
    fork:()=>monitor(limit,structuredClone(state)),
    begin(startMs,durationMs,rate) {
      const samplesPerMs=HZ/(MS_PER_SECOND*rate), span=durationMs*samplesPerMs
      if (!(Number.isFinite(startMs) && rate>0 && span>0 && span<=limit)) throw new RangeError(BAD_BLOCK)
      const end=state.fraction+span, count=Math.floor(end+SAMPLE_EPS)
      const pcm=new Float32Array(count)
      let cursor=0
      function renderTo(index:number) {
        while (cursor<index) pcm[cursor++]=sample(state)
      }
      function spread(frame:StudySample & {cylinders?:readonly V8Cylinder[]}) {
        const {ms,intervalMs,cylinders}=frame
        if (!ms && !intervalMs) return
        if (!(intervalMs && intervalMs>0 && Number.isFinite(ms+intervalMs)) || cylinders?.length!==CYLINDERS)
          throw new RangeError(BAD_TRACE)
        const first=Math.max(state.fraction,state.fraction+(ms-intervalMs-startMs)*samplesPerMs)
        const stop=Math.min(end,state.fraction+(ms-startMs)*samplesPerMs)
        // An integration interval can cross several display blocks.
        // Retain both its overlap and all pipe waves at the split.
        for (let x=first;x<stop;) {
          const bin=Math.floor(x), next=Math.min(stop,bin+1)
          renderTo(bin)
          const width=next-x, scale=width*MS_PER_SECOND/intervalMs
          for (let i=0;i<CYLINDERS;i++) {
            const {exhaustKg,exhaustAreaM2}=cylinders[i]
            if (!Number.isFinite(exhaustKg+exhaustAreaM2) || exhaustAreaM2<0) throw new RangeError(BAD_TRACE)
            state.flow[i]+=exhaustKg*scale
            state.area[i]+=exhaustAreaM2*width
          }
          x=next
        }
      }
      return {
        push:spread,cover:spread,
        finish() {
          renderTo(count)
          state.fraction=Math.max(0,end-count)
          return pcm
        },
      }
    },
  }
}

export function v8Stream() {return monitor(MAX_LIVE_SAMPLES)}

export function v8Sound(samples:readonly StudySample[]) {
  const end=samples.at(-1)?.ms ?? 0
  if (!end) return wave(new Float32Array())
  const block=monitor(MAX_BAKE_SAMPLES).begin(0,end,1)
  for (const s of samples) block.push(s)
  return wave(block.finish())
}
