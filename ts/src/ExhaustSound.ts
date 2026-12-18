import type { LiveAudio, StudySample } from "./StudyPlayback.ts"

// Monopole pressure scales with d(mass flow)/dt. The optional broadband
// source estimates unresolved mixing noise from the jet power at the port.
const HZ=48000, MS=1000, HEADER=44, BITS=16, BYTES=BITS/8, PCM=1, CHANNELS=1
const RIFF="RIFF", WAVE="WAVEfmt ", DATA="data", ENCODING="base64"
const FMT_BYTES=16, HEADROOM=0.30, PCM_MAX=2**(BITS-1)-1
const RISE_SECONDS=0.00032, TAIL_SECONDS=0.012
const LOW_PASS=-Math.expm1(-1/(HZ*RISE_SECONDS))
const JET_LOW_HZ=550,JET_HIGH_HZ=3400, JET_LEVEL=0.19
const SMOOTH=-Math.expm1(-2*Math.PI*JET_HIGH_HZ/HZ), RUMBLE=-Math.expm1(-2*Math.PI*JET_LOW_HZ/HZ)
// Repeatable excitation for comparisons. The filter band, efficiency
// and listening gain are illustrative, not calibrated pressure levels.
const SEED=0x5d4e5721, LCG_FACTOR=1664525, LCG_OFFSET=1013904223, UINT_RANGE=2**32
const UNIT_RMS=Math.sqrt(12)
const REFERENCE_KG_PER_S2=16, LIVE_GAIN=HEADROOM/REFERENCE_KG_PER_S2
const VENT_REFERENCE_KG_PER_S2=200
const MAX_BLOCK_SAMPLES=HZ, CARRY=2, ROUNDING_SAMPLES=1e-8
const BAD_TIMES="Expected increasing sample times and finite exhaust mass"
const BAD_BLOCK="Expected a positive playback rate and at most one second of audio per request"
const BAD_PROBE="Expected a finite pressure trace spanning the current crank interval"
const DC_CUTOFF_HZ=12, REFERENCE_PA=6000, PROBE_GAIN=HEADROOM/REFERENCE_PA
const MAX_BAKE_SECONDS=60
const pulseMonitor={intervals:false,gain:LIVE_GAIN,limit:MAX_BLOCK_SAMPLES}
const ventMonitor={intervals:true,gain:HEADROOM/VENT_REFERENCE_KG_PER_S2,limit:MAX_BLOCK_SAMPLES}
type Pulse={ms:number,exhaustKg:number,exhaustJetJ?:number}
export interface EngineAudio extends LiveAudio { fork():EngineAudio }
interface OutflowFilter {
  (kg:number,joules:number):number
  fork():OutflowFilter
}

function deposit(signal:Float64Array, t:number, amount:number) {
  const index=Math.floor(t), fraction=t-index
  signal[index]+=amount*(1-fraction)
  signal[index+1]+=amount*fraction
}

function outflowFilter(initial={a:0,b:0,c:0,power:0,rumble:0,tone:0,smooth:0,seed:SEED}):OutflowFilter {
  let {a,b,c,power,rumble,tone,smooth,seed}=initial
  function process(kg:number,joules:number) {
    a+=LOW_PASS*(kg*HZ-a)
    b+=LOW_PASS*(a-b)
    const change=LOW_PASS*(b-c)
    c+=change
    const pressure=change*HZ
    // Band-limit a unit-variance source with amplitude proportional to
    // sqrt(jet power). Zero flow supplies no new excitation.
    if (!joules && !power) return pressure
    power+=LOW_PASS*(joules*HZ-power)
    seed=(Math.imul(seed,LCG_FACTOR)+LCG_OFFSET)>>>0
    const noise=(seed/UINT_RANGE-0.5)*UNIT_RMS*Math.sqrt(power)
    tone+=SMOOTH*(noise-tone)
    smooth+=SMOOTH*(tone-smooth)
    rumble+=RUMBLE*(smooth-rumble)
    return pressure+JET_LEVEL*(smooth-rumble)
  }
  return Object.assign(process,{fork:()=>outflowFilter({a,b,c,power,rumble,tone,smooth,seed})})
}

export function exhaustStream(jetNoise=true) {return outflowMonitor(jetNoise)}

// The vent monitor keeps the listening bandwidth fixed in slow motion.
// It sonifies solved flow and an estimated jet noise level, not a microphone.
export function ventStream() {return outflowMonitor(true,ventMonitor)}

export function ventSound(samples:readonly StudySample[],scale:number) {
  const end=samples.at(-1)?.ms ?? 0
  if (!end) return wave(new Float32Array(),PCM_MAX)
  const monitor=outflowMonitor(true,{...ventMonitor,limit:HZ*MAX_BAKE_SECONDS})
  const block=monitor.begin(0,end,scale)
  for (const sample of samples) block.push(sample)
  return wave(block.finish(),PCM_MAX)
}

function outflowMonitor(jetNoise:boolean,mode=pulseMonitor,filter?:OutflowFilter,fraction=0,
                        massTail=new Float64Array(CARRY),jetTail=new Float64Array(CARRY)):EngineAudio {
  return {
    hz:HZ,
    fork:()=>outflowMonitor(jetNoise,mode,filter?.fork(),fraction,massTail.slice(),jetTail.slice()),
    reset() {
      fraction=0
      massTail.fill(0)
      jetTail.fill(0)
      filter=undefined
    },
    begin(startMs,durationMs,rate) {
      // Spread the arrivals over wall time, keeping the same physical
      // filter response to each pulse even when visual motion slows down.
      const span=durationMs*HZ/(MS*rate)
      if (!(Number.isFinite(startMs) && rate>0 && span>0 && span<=mode.limit))
        throw new RangeError(BAD_BLOCK)
      const end=fraction+span, count=Math.floor(end+ROUNDING_SAMPLES)
      // A pulse at the right edge deposits into the first two samples
      // of the next block. Carry those as well as the filter history.
      const signal=new Float64Array(count+CARRY), jet=new Float64Array(count+CARRY)
      signal.set(massTail)
      jet.set(jetTail)
      function pulse({ms,exhaustKg,exhaustJetJ=0}:StudySample) {
        if (exhaustKg===undefined || exhaustKg===0) return
        if (!Number.isFinite(ms+exhaustKg+exhaustJetJ) || exhaustJetJ<0 || ms<startMs || ms>startMs+durationMs)
          throw new RangeError(BAD_TIMES)
        const t=fraction+(ms-startMs)*HZ/(MS*rate)
        deposit(signal,t,exhaustKg)
        if (jetNoise) deposit(jet,t,exhaustJetJ)
      }
      // A single slow-motion solver interval can span many audio blocks.
      // Distribute its mean signed flow and jet power across overlapping
      // samples, keeping their physical magnitudes independent of speed.
      function spread({ms,intervalMs=0,exhaustKg=0,exhaustJetJ=0}:StudySample) {
        if (exhaustKg===0 && exhaustJetJ===0) return
        if (!(intervalMs>0 && exhaustJetJ>=0 && Number.isFinite(ms+intervalMs+exhaustKg+exhaustJetJ)))
          throw new RangeError(BAD_TIMES)
        const scale=MS/(intervalMs*HZ)
        const stop=Math.min(end,fraction+(ms-startMs)*HZ/(MS*rate))
        for (let x=Math.max(fraction,fraction+(ms-intervalMs-startMs)*HZ/(MS*rate));x<stop;) {
          const index=Math.floor(x), y=Math.min(stop,index+1), weight=(y-x)*scale
          signal[index]+=weight*exhaustKg
          jet[index]+=weight*exhaustJetJ
          x=y
        }
      }
      return {
        push:mode.intervals ? spread : pulse,
        cover:mode.intervals ? spread : undefined,
        finish() {
          const process=filter ??= outflowFilter()
          const pcm=new Float32Array(count)
          for (let i=0;i<count;i++) {
            const value=process(signal[i],jet[i])*mode.gain
            if (!Number.isFinite(value)) throw new RangeError(BAD_TIMES)
            // The same release is a short transient at 1× and a sustained
            // jet in slow motion. Limit high flow slopes without hard clipping.
            pcm[i]=mode.intervals ? HEADROOM*Math.tanh(value/HEADROOM)
                                  : Math.max(-HEADROOM,Math.min(HEADROOM,value))
          }
          fraction=Math.max(0,end-count)
          massTail.set(signal.subarray(count))
          jetTail.set(jet.subarray(count))
          return pcm
        }
      }
    }
  }
}

export function exhaustSound(samples:readonly Pulse[],jetNoise=true) {
  const end=samples.at(-1)?.ms ?? 0
  const count=Math.ceil(HZ*(end/MS+TAIL_SECONDS))
  const signal=new Float64Array(count), jet=new Float64Array(count)
  // Deposit each interval's mass between adjacent audio samples. Smoothing
  // regularises instantaneous blowdown and avoids a one-sample click.
  let previous=-Infinity
  for (const {ms,exhaustKg,exhaustJetJ=0} of samples) {
    if (!(ms>=0 && ms>previous && exhaustJetJ>=0 && Number.isFinite(ms+exhaustKg+exhaustJetJ))) throw new RangeError(BAD_TIMES)
    deposit(signal,ms*HZ/MS,exhaustKg)
    if (jetNoise && exhaustKg>0) deposit(jet,ms*HZ/MS,exhaustJetJ)
    previous=ms
  }
  const process=outflowFilter()
  let peak=0
  for (let i=0;i<count;i++) {
    signal[i]=process(signal[i],jet[i])
    peak=Math.max(peak,Math.abs(signal[i]))
  }
  // One constant gain preserves differences between pulses within a run.
  const scale=peak ? HEADROOM*PCM_MAX/peak : 0
  return wave(signal,scale)
}

// Sample the solved off-axis pressure. Integrate each linear segment over
// its overlap with an audio sample. Carry partial integrals across display
// blocks so the monitor is independent of the frame rate.
function pressureMonitor(limit:number,fraction=0,partial=0,dc=0):EngineAudio {
  return {
    hz:HZ,
    fork:()=>pressureMonitor(limit,fraction,partial,dc),
    reset() {fraction=partial=dc=0},
    begin(startMs,durationMs,rate) {
      const samplesPerMs=HZ/(MS*rate)
      const span=durationMs*samplesPerMs
      if (!(Number.isFinite(startMs) && rate>0 && span>0 && span<=limit)) throw new RangeError(BAD_BLOCK)
      const end=fraction+span, count=Math.floor(end+ROUNDING_SAMPLES)
      const sums=new Float64Array(count+1)
      sums[0]=partial
      const filter=-Math.expm1(-2*Math.PI*DC_CUTOFF_HZ*rate/HZ)
      function trace({ms,intervalMs,probePa}:StudySample) {
        if (!probePa) return
        if (!intervalMs || intervalMs<=0 || !Number.isFinite(ms+intervalMs) || probePa.length<2)
          throw new RangeError(BAD_PROBE)
        const step=intervalMs*samplesPerMs/(probePa.length-1)
        const origin=fraction+(ms-intervalMs-startMs)*samplesPerMs
        for (let i=1;i<probePa.length;i++) {
          const a=origin+(i-1)*step, b=origin+i*step
          const stop=Math.min(b,end)
          const p=probePa[i-1], slope=(probePa[i]-p)/step
          if (!Number.isFinite(p+slope)) throw new RangeError(BAD_PROBE)
          for (let x=Math.max(fraction,a);x<stop;) {
            const bin=Math.floor(x), y=Math.min(stop,bin+1)
            sums[bin]+=(y-x)*(p+slope*((x+y)/2-a))
            x=y
          }
        }
      }
      return {
        push:trace,cover:trace,
        finish() {
          const pcm=new Float32Array(count)
          for (let i=0;i<count;i++) {
            dc+=filter*(sums[i]-dc)
            const value=(sums[i]-dc)*PROBE_GAIN
            pcm[i]=Math.max(-HEADROOM,Math.min(HEADROOM,value))
          }
          fraction=Math.max(0,end-count)
          partial=sums[count]
          return pcm
        }
      }
    }
  }
}

export function probeStream() {return pressureMonitor(MAX_BLOCK_SAMPLES)}

export function probeSound(samples:readonly StudySample[]) {
  const end=samples.at(-1)?.ms ?? 0
  if (!end) return wave(new Float32Array(),PCM_MAX)
  const block=pressureMonitor(HZ*MAX_BAKE_SECONDS).begin(0,end,1)
  for (const sample of samples) block.push(sample)
  return wave(block.finish(),PCM_MAX)
}

function wave(signal:Float64Array|Float32Array,scale:number) {
  const count=signal.length
  const bytes=count*BYTES
  const wav=Buffer.alloc(HEADER+bytes)
  let cursor=0
  function text(value:string) {cursor+=wav.write(value,cursor)}
  function word(value:number) {cursor=wav.writeUInt16LE(value,cursor)}
  function dword(value:number) {cursor=wav.writeUInt32LE(value,cursor)}
  text(RIFF); dword(wav.length-8); text(WAVE); dword(FMT_BYTES)
  word(PCM); word(CHANNELS); dword(HZ); dword(HZ*BYTES); word(BYTES); word(BITS)
  text(DATA); dword(bytes)
  for (const p of signal) cursor=wav.writeInt16LE(Math.round(p*scale),cursor)
  return wav.toString(ENCODING)
}
