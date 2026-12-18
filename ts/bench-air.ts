import assert from "node:assert/strict"
import { performance } from "node:perf_hooks"
import { parseArgs } from "node:util"
import createQev from "./examples/qev.ts"
import { AirChannel, u, type Mechanism, type MechanismState } from "./src/index.ts"

const CPU = "cpu", METAL = "metal", BOTH = "both", AUTO = "auto"
const USAGE = "npm run bench:air -- [--backend auto|cpu|metal|both] [--spacing 3|2] [--repeats 3]"
const MISSING_AIR = "Expected a QEV with the 3D air grid enabled"
const WRONG_BACKEND = "Requested air backend unavailable. Check the native build and device."
const INVALID_RESULT = "Invalid air benchmark state"
const SUPPLY_BAR = 300, WARMUPS = 1, DEFAULT_REPEATS = 3
const GRID_INDEX = new Map([[3,0],[2,1]])
const FILL_MS = 24, PULSE_MS = 2, VENT_MS = 8
const SIM_MS = {fill:FILL_MS, firstPulse:PULSE_MS, vent:VENT_MS, total:FILL_MS+VENT_MS}
const MS_PER_S = 1_000, MM_PER_M = 1_000, MG_PER_KG = 1_000_000, G_PER_KG = 1_000
const BAR = u.bar(1), Z = 2, SIGNIFICANT_DIGITS = 8
type Backend = typeof CPU | typeof METAL | typeof AUTO
type Stage = keyof typeof SIM_MS
const stages = Object.keys(SIM_MS) as Stage[]

const {values} = parseArgs({options:{
  backend:{type:"string", default:process.env.FORGE_AIR_BACKEND ?? AUTO},
  spacing:{type:"string", default:"3"},
  repeats:{type:"string", default:String(DEFAULT_REPEATS)},
  help:{type:"boolean", short:"h"},
}})
if (values.help) {
  console.log(USAGE)
  process.exit(0)
}
const {backend} = values, spacing = Number(values.spacing), repeats = Number(values.repeats)
const airCellSize = GRID_INDEX.get(spacing)
if ((backend!==CPU && backend!==METAL && backend!==BOTH && backend!==AUTO) || airCellSize===undefined ||
    !Number.isSafeInteger(repeats) || repeats<1) throw new RangeError(USAGE)

function measure(live:Mechanism) {
  // Keep model creation and reset out of the measurement. Include the
  // selector change and full synchronous cell snapshots in the timed run.
  live.reset()
  const start = performance.now()
  const fill = live.step(u.ms(FILL_MS))
  const charged = performance.now()
  live.setSupply(false)
  const firstPulse = live.step(u.ms(PULSE_MS))
  const pulseEnd = performance.now()
  const vent = live.step(u.ms(VENT_MS-PULSE_MS))
  const end = performance.now()
  const wallMs = {fill:charged-start, firstPulse:pulseEnd-charged, vent:end-charged, total:end-start}
  return {wallMs, states:{fill,firstPulse,vent}}
}

function metrics({air,quickExhaust:valve,joints,bodies}:MechanismState) {
  assert(air && valve, MISSING_AIR)
  const result = {
    transportSteps:air.transportSteps,submissions:air.submissions,
    cylinderBarAbs:joints.cylinder.pressure/BAR, pilotBarAbs:joints.pilot.pressure/BAR,
    outletBarAbs:air.outletPressure/BAR, peakOutletBarAbs:air.peakPressure/BAR,
    ramMm:joints.cylinder.position*MM_PER_M, sheetZmm:bodies.sheet.translation[Z]*MM_PER_M,
    cylinderMg:valve.cylinderMass*MG_PER_KG, airMg:air.mass*MG_PER_KG,
    portMg:air.portMass*MG_PER_KG, boundaryMg:air.boundaryMass*MG_PER_KG,
    airResidualKg:air.mass-air.initialMass-air.portMass+air.boundaryMass,
    peakExhaustGps:valve.peakExhaustFlow*G_PER_KG, peakSpeedMps:air.peakSpeed,
  }
  assert(Object.values(result).every(Number.isFinite) && air.field.every(Number.isFinite),INVALID_RESULT)
  return result
}

function median(xs:number[]) {
  const sorted = [...xs].sort((a,b)=>a-b)
  const middle = Math.floor(xs.length/2)
  return xs.length%2 ? sorted[middle] : (sorted[middle-1]+sorted[middle])/2
}

function setup(requested:Backend) {
  process.env.FORGE_AIR_BACKEND = requested
  const engine = createQev()
  engine.set({supplyBarAbs:SUPPLY_BAR,airCellSize})
  const live = engine.mechanism
  assert(live, MISSING_AIR)
  const air = live.state().air
  assert(air, MISSING_AIR)
  if (requested!==AUTO) assert.equal(air.backend,requested,WRONG_BACKEND)
  assert(air.device, WRONG_BACKEND)
  assert.equal(air.grid.spacing,u.mm(spacing))
  assert.equal(live.description.quickExhaust?.supply,u.bar(SUPPLY_BAR))

  const times:Record<Stage,number>[] = []
  const gpuTimes:number[] = []
  let first:ReturnType<typeof measure>["states"] | undefined
  const run = (warmup:boolean) => {
    // Reset also re-reads the backend, so select it before every trial.
    process.env.FORGE_AIR_BACKEND = requested
    const {wallMs,states} = measure(live)
    for (const sample of Object.values(states)) {
      assert.equal(sample.air?.backend,air.backend,WRONG_BACKEND)
      metrics(sample)
    }
    if (warmup) return
    times.push(wallMs)
    const finalAir=states.vent.air!
    assert(finalAir.transportSteps>0 && (air.backend===METAL ? finalAir.submissions>0 : finalAir.submissions===0),
      WRONG_BACKEND)
    gpuTimes.push(finalAir.gpuSeconds*MS_PER_S)
    first ??= states
  }
  const finish = () => {
    assert(first,INVALID_RESULT)
    const {fill,firstPulse,vent} = first
    const medianRates = Object.fromEntries(stages.map(stage=>{
      const wallMs = median(times.map(time=>time[stage]))
      const realTimeFactor = SIM_MS[stage]/wallMs
      return [stage,{wallMs,simMsPerWallSecond:realTimeFactor*MS_PER_S,
        realTimeFactor,speedupToRealTime:1/realTimeFactor}]
    }))
    const snapshots = {fill:metrics(fill),firstPulse:metrics(firstPulse),vent:metrics(vent)}
    // Use cumulative mass so the vent mean includes the first pulse.
    const meanExhaustGps = {
      firstPulse:(snapshots.firstPulse.portMg-snapshots.fill.portMg)/PULSE_MS,
      vent:(snapshots.vent.portMg-snapshots.fill.portMg)/VENT_MS,
    }
    const {width,depth} = air.grid
    return {first,report:{backend:air.backend,device:air.device,grid:[width,width,depth],
      wallMsByRepeat:times,gpuExecutionMsByRepeat:gpuTimes,medianRates,medianGpuExecutionMs:median(gpuTimes),firstRun:{snapshots,meanExhaustGps}}}
  }
  return {run,finish}
}

// Compare matched fluid cells in world coordinates. A moved solid may
// change which cells contain air, so count mask differences separately.
function difference(reference:MechanismState, candidate:MechanismState) {
  const a=reference.air!.field, b=candidate.air!.field
  assert.equal(a.length,b.length)
  const {stride,pressure,velocityX,velocityY,velocityZ,density} = AirChannel
  let cells=0, maskDifferences=0, pressure2=0, speed2=0, density2=0
  for (let i=0;i<a.length;i+=stride) {
    if (!a[i+density] || !b[i+density]) {
      if (a[i+density]!==b[i+density]) maskDifferences++
      continue
    }
    cells++
    const square = (channel:number) => (b[i+channel]-a[i+channel])**2
    pressure2+=square(pressure)
    speed2+=square(velocityX)+square(velocityY)+square(velocityZ)
    density2+=square(density)
  }
  assert(cells>0,INVALID_RESULT)
  const base=metrics(reference), test=metrics(candidate)
  return {cylinderBarAbs:test.cylinderBarAbs-base.cylinderBarAbs, ramMm:test.ramMm-base.ramMm,
    outletBarAbs:test.outletBarAbs-base.outletBarAbs, sheetZmm:test.sheetZmm-base.sheetZmm,
    portMg:test.portMg-base.portMg, peakExhaustGps:test.peakExhaustGps-base.peakExhaustGps,
    field:{cells,maskDifferences,pressureRmsPa:Math.sqrt(pressure2/cells),
      velocityRmsMps:Math.sqrt(speed2/cells),densityRmsKgM3:Math.sqrt(density2/cells)}}
}

// Alternate order to limit bias from changes in GPU clock and other workloads.
const trials = backend===BOTH ? [setup(CPU),setup(METAL)] : [setup(backend)]
for (let n=-WARMUPS; n<repeats; n++) {
  const order = n%2 ? [...trials].reverse() : trials
  for (const trial of order) trial.run(n<0)
}
const runs = trials.map(trial=>trial.finish())
const [cpu,metal] = runs
const comparison = metal && {
  metalSpeedup:Object.fromEntries(stages.map(stage=>[stage,
    cpu.report.medianRates[stage].wallMs/metal.report.medianRates[stage].wallMs])),
  metalMinusCpu:{
    fill:difference(cpu.first.fill,metal.first.fill),
    firstPulse:difference(cpu.first.firstPulse,metal.first.firstPulse),
    vent:difference(cpu.first.vent,metal.first.vent),
  },
}
const report = {node:process.version,supplyBarAbs:SUPPLY_BAR,spacingMm:spacing,warmups:WARMUPS,repeats,
  simulatedMs:SIM_MS,ventIncludesFirstPulse:true,runs:runs.map(run=>run.report),comparison}
console.log(JSON.stringify(report,(_,v)=>typeof v==="number" ? Number(v.toPrecision(SIGNIFICANT_DIGITS)) : v,2))
