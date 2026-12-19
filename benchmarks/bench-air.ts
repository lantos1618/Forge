import assert from "node:assert/strict"
import { performance } from "node:perf_hooks"
import { parseArgs } from "node:util"
import createQev from "../examples/07-qev.ts"
import { AirChannel, u, type Mechanism, type MechanismState } from "../sdk/index.ts"

const CPU = "cpu", METAL = "metal", COUPLED = "coupled", AUTO = "auto"
const MODES = {
  cpu:[CPU], metal:[METAL], coupled:[COUPLED], auto:[AUTO],
  both:[CPU,COUPLED], all:[CPU,METAL,COUPLED],
} as const
const USAGE = "npm run bench:air -- [--backend auto|cpu|metal|coupled|both|all] [--spacing 3|2] [--repeats 3]"
const HELP = "cpu = CPU reference, metal = GPU air only, coupled = GPU air, valves and sliders, auto = viewer default\nboth = cpu + coupled, all = cpu + metal + coupled"
const MISSING_AIR = "Expected a QEV with the 3D air grid enabled"
const WRONG_BACKEND = "Requested air backend unavailable. Check the native build and device."
const INVALID_RESULT = "Invalid air benchmark state"
const INVALID_CYCLE = "Expected a charged cylinder, discharge through the exhaust and movement of the sheet"
const SUPPLY_BAR = 300, WARMUPS = 1, DEFAULT_REPEATS = 3
const GRID_INDEX = new Map([[3,0],[2,1]])
const FILL_MS = 24, PULSE_MS = 2, VENT_MS = 8
const SIM_MS = {fill:FILL_MS, firstPulse:PULSE_MS, vent:VENT_MS, total:FILL_MS+VENT_MS}
const MS_PER_S = 1_000, MM_PER_M = 1_000, MG_PER_KG = 1_000_000, G_PER_KG = 1_000
const BAR = u.bar(1), Z = 2, SIGNIFICANT_DIGITS = 8
const LIMITS = {cylinderRelative:0.05, pilotRelative:0.05, portMassRelative:0.02, ramMm:1, sheetMm:2}
const SNAPSHOTS = ["fill","firstPulse","vent"] as const
type Backend = (typeof MODES)[keyof typeof MODES][number]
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
  console.log(HELP)
  process.exit(0)
}
const {backend} = values, spacing = Number(values.spacing), repeats = Number(values.repeats)
const airCellSize = GRID_INDEX.get(spacing)
if (!Object.hasOwn(MODES,backend) || airCellSize===undefined ||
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
    transportSteps:air.transportSteps,rigidSteps:air.rigidSteps,chamberSteps:air.chamberSteps,
    contactSteps:air.contactSteps,submissions:air.submissions,gpuSeconds:air.gpuSeconds,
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
  const gpuTimes:Record<Stage,number>[] = []
  const samples:Record<typeof SNAPSHOTS[number],ReturnType<typeof metrics>>[] = []
  let first:ReturnType<typeof measure>["states"] | undefined
  const run = (warmup:boolean) => {
    // Reset also re-reads the backend, so select it before every trial.
    process.env.FORGE_AIR_BACKEND = requested
    const {wallMs,states} = measure(live)
    for (const sample of Object.values(states)) assert.equal(sample.air?.backend,air.backend,WRONG_BACKEND)
    const fill=metrics(states.fill), firstPulse=metrics(states.firstPulse), vent=metrics(states.vent)
    assert(fill.cylinderBarAbs>firstPulse.cylinderBarAbs && firstPulse.cylinderBarAbs>vent.cylinderBarAbs &&
      vent.cylinderBarAbs>0 && firstPulse.portMg>fill.portMg && vent.portMg>firstPulse.portMg &&
      fill.ramMm>0 && firstPulse.sheetZmm>fill.sheetZmm, INVALID_CYCLE)
    assert(vent.transportSteps>0 && (air.backend===CPU ? vent.submissions===0 : vent.submissions>0),WRONG_BACKEND)
    if (air.backend===COUPLED) assert(vent.rigidSteps>0 && vent.chamberSteps>0,WRONG_BACKEND)
    if (warmup) return
    times.push(wallMs)
    samples.push({fill,firstPulse,vent})
    gpuTimes.push({
      fill:fill.gpuSeconds*MS_PER_S,
      firstPulse:(firstPulse.gpuSeconds-fill.gpuSeconds)*MS_PER_S,
      vent:(vent.gpuSeconds-fill.gpuSeconds)*MS_PER_S,
      total:vent.gpuSeconds*MS_PER_S,
    })
    first ??= states
  }
  const finish = () => {
    assert(first,INVALID_RESULT)
    const medianRates = Object.fromEntries(stages.map(stage=>{
      const wallMs = median(times.map(time=>time[stage]))
      const gpuExecutionMs = median(gpuTimes.map(time=>time[stage]))
      const realTimeFactor = SIM_MS[stage]/wallMs
      return [stage,{wallMs,gpuExecutionMs,simMsPerWallSecond:realTimeFactor*MS_PER_S,
        realTimeFactor,speedupToRealTime:1/realTimeFactor}]
    }))
    const snapshots = samples[0]
    // Use cumulative mass so the vent mean includes the first pulse.
    const meanExhaustGps = {
      firstPulse:(snapshots.firstPulse.portMg-snapshots.fill.portMg)/PULSE_MS,
      vent:(snapshots.vent.portMg-snapshots.fill.portMg)/VENT_MS,
    }
    const {width,depth} = air.grid
    const gpuExecutionMsByRepeat=gpuTimes.map(time=>time.total)
    return {first,samples,report:{requested,backend:air.backend,device:air.device,grid:[width,width,depth],
      wallMsByRepeat:times,gpuExecutionMsByRepeat,medianRates,medianGpuExecutionMs:median(gpuExecutionMsByRepeat),
      firstRun:{snapshots,meanExhaustGps}}}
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
  return {cylinderBarAbs:test.cylinderBarAbs-base.cylinderBarAbs, pilotBarAbs:test.pilotBarAbs-base.pilotBarAbs,
    ramMm:test.ramMm-base.ramMm,
    outletBarAbs:test.outletBarAbs-base.outletBarAbs, sheetZmm:test.sheetZmm-base.sheetZmm,
    portMg:test.portMg-base.portMg, peakExhaustGps:test.peakExhaustGps-base.peakExhaustGps,
    field:{cells,maskDifferences,pressureRmsPa:Math.sqrt(pressure2/cells),
      velocityRmsMps:Math.sqrt(speed2/cells),densityRmsKgM3:Math.sqrt(density2/cells)}}
}

type Run = ReturnType<ReturnType<typeof setup>["finish"]>

function speedup(before:Run, after:Run) {
  return Object.fromEntries(stages.map(stage=>[stage,
    before.report.medianRates[stage].wallMs/after.report.medianRates[stage].wallMs]))
}

// Compare every measured repeat at matching simulated times. Scale any
// leakage during fill by the reference pulse mass to avoid division by zero.
function compare(cpu:Run, candidate:Run) {
  const worst = {cylinderRelative:0,pilotRelative:0,portMassRelative:0,ramMm:0,sheetMm:0}
  for (const [i,run] of candidate.samples.entries()) {
    for (const stage of SNAPSHOTS) {
      const a=cpu.samples[i][stage], b=run[stage]
      worst.cylinderRelative=Math.max(worst.cylinderRelative,Math.abs(b.cylinderBarAbs/a.cylinderBarAbs-1))
      worst.pilotRelative=Math.max(worst.pilotRelative,Math.abs(b.pilotBarAbs/a.pilotBarAbs-1))
      worst.ramMm=Math.max(worst.ramMm,Math.abs(b.ramMm-a.ramMm))
      worst.sheetMm=Math.max(worst.sheetMm,Math.abs(b.sheetZmm-a.sheetZmm))
      const discharged = stage==="fill" ? cpu.samples[i].firstPulse.portMg : a.portMg
      worst.portMassRelative=Math.max(worst.portMassRelative,Math.abs(b.portMg-a.portMg)/discharged)
    }
  }
  const passed=(Object.keys(worst) as (keyof typeof worst)[]).every(key=>worst[key]<=LIMITS[key])
  return {speedupVsCpu:speedup(cpu,candidate),passed,worst,firstRunMinusCpu:{
    fill:difference(cpu.first.fill,candidate.first.fill),
    firstPulse:difference(cpu.first.firstPulse,candidate.first.firstPulse),
    vent:difference(cpu.first.vent,candidate.first.vent),
  }}
}

// Rotate first position across repeats, including the three-backend run.
const trials = MODES[backend as keyof typeof MODES].map(setup)
for (let n=0; n<WARMUPS+repeats; n++) {
  for (let i=0;i<trials.length;i++) trials[(n+i)%trials.length].run(n<WARMUPS)
}
const runs = trials.map(trial=>trial.finish())
const [cpu,...candidates] = runs
const metal = candidates.find(run=>run.report.backend===METAL)
const coupled = candidates.find(run=>run.report.backend===COUPLED)
const comparison = coupled && {limits:LIMITS, coupled:compare(cpu,coupled),
  metal:metal && compare(cpu,metal), coupledSpeedupVsMetal:metal && speedup(metal,coupled)}
if (comparison && (!comparison.coupled.passed || comparison.metal?.passed===false)) process.exitCode=1
const report = {node:process.version,supplyBarAbs:SUPPLY_BAR,spacingMm:spacing,warmups:WARMUPS,repeats,
  simulatedMs:SIM_MS,ventIncludesFirstPulse:true,runs:runs.map(run=>run.report),comparison}
console.log(JSON.stringify(report,(_,v)=>typeof v==="number" ? Number(v.toPrecision(SIGNIFICANT_DIGITS)) : v,2))
