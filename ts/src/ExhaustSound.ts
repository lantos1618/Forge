import type { LiveAudio } from "./Recording.ts"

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
const MAX_BLOCK_SAMPLES=HZ, CARRY=2, ROUNDING_SAMPLES=1e-8
const BAD_TIMES="Expected increasing sample times and finite exhaust mass"
const BAD_BLOCK="Expected a positive playback rate and at most one second of audio per request"
type Pulse={ms:number,exhaustKg:number,exhaustJetJ?:number}

function deposit(signal:Float64Array, t:number, amount:number) {
  const index=Math.floor(t), fraction=t-index
  signal[index]+=amount*(1-fraction)
  signal[index+1]+=amount*fraction
}

function outflowFilter() {
  let a=0,b=0,c=0, power=0, rumble=0, tone=0, smooth=0, seed=SEED
  return (kg:number,joules:number)=>{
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
}

export function exhaustStream(jetNoise=true):LiveAudio {
  let fraction=0
  const massTail=new Float64Array(CARRY), jetTail=new Float64Array(CARRY)
  let filter:ReturnType<typeof outflowFilter>|undefined
  return {
    hz:HZ,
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
      if (!(Number.isFinite(startMs) && rate>0 && span>0 && span<=MAX_BLOCK_SAMPLES))
        throw new RangeError(BAD_BLOCK)
      const end=fraction+span, count=Math.floor(end+ROUNDING_SAMPLES)
      // A pulse at the right edge deposits into the first two samples
      // of the next block. Carry those as well as the filter history.
      const signal=new Float64Array(count+CARRY), jet=new Float64Array(count+CARRY)
      signal.set(massTail)
      jet.set(jetTail)
      return {
        push({ms,exhaustKg,exhaustJetJ=0}) {
          if (exhaustKg===undefined || exhaustKg===0) return
          if (!Number.isFinite(ms+exhaustKg+exhaustJetJ) || exhaustJetJ<0 || ms<startMs || ms>startMs+durationMs)
            throw new RangeError(BAD_TIMES)
          const t=fraction+(ms-startMs)*HZ/(MS*rate)
          deposit(signal,t,exhaustKg)
          if (jetNoise) deposit(jet,t,exhaustJetJ)
        },
        finish() {
          const process=filter ??= outflowFilter()
          const pcm=new Float32Array(count)
          for (let i=0;i<count;i++) {
            const value=process(signal[i],jet[i])*LIVE_GAIN
            if (!Number.isFinite(value)) throw new RangeError(BAD_TIMES)
            pcm[i]=Math.max(-HEADROOM,Math.min(HEADROOM,value))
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
