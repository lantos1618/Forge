import assert from "node:assert/strict"
import { performance } from "node:perf_hooks"
import { parseArgs } from "node:util"
import createQev, { Resolution } from "../examples/07-qev.ts"
import { AirChannel, u, type AirState, type Mechanism, type MechanismState } from "../sdk/index.ts"

const USAGE = "npm run --silent bench:lod -- [--backend coupled] [--spacing both|3|2] [--repeats 3] [--no-profile]"
const HELP = "Compare uniform and adaptive Metal on the same 300 bar QEV. Separate stage profiling requires Metal timestamp support."
const WRONG_SOLVER = "Expected coupled Metal and the requested grid resolution"
const INVALID = "Incomplete or nonfinite simulation result"
const NO_TIMESTAMPS = "No Metal stage timestamps. Rebuild the native addon or use --no-profile."
const COUPLED = "coupled", BOTH = "both", SKIP_PROFILE = "no-profile"
const UNIFORM = "uniform", ADAPTIVE = "adaptive"
const MODES = [UNIFORM,ADAPTIVE] as const
const SPACINGS = [3,2] as const
const SUPPLY_BAR = 300, WARMUPS = 1, DEFAULT_REPEATS = 3
const FILL_MS = 24, PULSE_MS = 2, VENT_MS = 8
const SIM_MS = {fill:FILL_MS, firstPulse:PULSE_MS, vent:VENT_MS, total:FILL_MS+VENT_MS}
const STAGES = Object.keys(SIM_MS) as (keyof typeof SIM_MS)[]
const SAMPLES = ["fill","firstPulse","vent"] as const
const MS_PER_S = 1_000, BAR = u.bar(1), MM = u.mm(1), MG = u.mg(1), G = u.g(1), Z = 2
const SIGNIFICANT_DIGITS = 8
type Mode = typeof MODES[number]
type Times = typeof SIM_MS

const {values} = parseArgs({options:{
  backend:{type:"string",default:COUPLED},
  spacing:{type:"string",default:BOTH},
  repeats:{type:"string",default:String(DEFAULT_REPEATS)},
  [SKIP_PROFILE]:{type:"boolean"},
  help:{type:"boolean",short:"h"},
}})
if (values.help) {
  console.log(USAGE)
  console.log(HELP)
  process.exit(0)
}
const repeats = Number(values.repeats)
const grids = SPACINGS.filter(mm=>values.spacing===BOTH || Number(values.spacing)===mm)
if (values.backend!==COUPLED || !grids.length || !Number.isSafeInteger(repeats) || repeats<1)
  throw new RangeError(USAGE)

function setup(mode:Mode, spacing:number) {
  const engine = createQev()
  const airCellSize = SPACINGS.findIndex(mm=>mm===spacing)
  engine.set({supplyBarAbs:SUPPLY_BAR,airCellSize,resolution:Resolution[mode]})
  const live = engine.mechanism!
  const air = live.state().air!
  assert.equal(air.backend,COUPLED,WRONG_SOLVER)
  assert.equal(air.adaptive,mode===ADAPTIVE,WRONG_SOLVER)
  assert.equal(air.grid.spacing,u.mm(spacing))
  assert.equal(live.description.quickExhaust?.supply,u.bar(SUPPLY_BAR))
  return {live,adaptive:mode===ADAPTIVE}
}

// Inputs are cumulative. The eight-millisecond vent includes the first pulse.
function intervals(fill:number,pulseEnd:number,end:number):Times {
  return {fill,firstPulse:pulseEnd-fill,vent:end-fill,total:end}
}

function measure({live,adaptive}:{live:Mechanism,adaptive:boolean}) {
  // Match bench-air.ts exactly, including snapshots and the selector change.
  live.reset()
  const start = performance.now()
  const fill = live.step(u.ms(FILL_MS))
  const charged = performance.now()
  live.setSupply(false)
  const firstPulse = live.step(u.ms(PULSE_MS))
  const pulseEnd = performance.now()
  const vent = live.step(u.ms(VENT_MS-PULSE_MS))
  const end = performance.now()
  const wallMs = intervals(charged-start,pulseEnd-start,end-start)
  const states = {fill,firstPulse,vent}
  const timer = (key:"gpuSeconds"|"controllerSeconds"|"transportSeconds"|"bodySeconds") =>
    intervals(fill.air![key]*MS_PER_S,firstPulse.air![key]*MS_PER_S,vent.air![key]*MS_PER_S)
  for (const state of Object.values(states)) {
    const air = state.air!
    assert(air.backend===COUPLED && air.adaptive===adaptive,WRONG_SOLVER)
    assert(air.field.every(Number.isFinite) && state.joints.cylinder.pressure>0 && state.joints.pilot.pressure>0,INVALID)
  }
  const air = vent.air!
  assert(air.chamberSteps && air.rigidSteps && air.transportSteps && air.submissions,WRONG_SOLVER)
  assert(fill.joints.cylinder.pressure>firstPulse.joints.cylinder.pressure &&
    firstPulse.joints.cylinder.pressure>vent.joints.cylinder.pressure &&
    firstPulse.air!.portMass>fill.air!.portMass && air.portMass>firstPulse.air!.portMass &&
    firstPulse.bodies.sheet.translation[Z]>fill.bodies.sheet.translation[Z],INVALID)
  return {states,wallMs,gpuExecutionMs:timer("gpuSeconds"),timer}
}
type Run = ReturnType<typeof measure>

function median(xs:number[]) {
  const sorted = xs.sort((a,b)=>a-b), mid = Math.floor(xs.length/2)
  return xs.length%2 ? sorted[mid] : (sorted[mid-1]+sorted[mid])/2
}

function metrics({air,quickExhaust:valve,joints,bodies}:MechanismState) {
  assert(air && valve,INVALID)
  const result = {
    cylinderBarAbs:joints.cylinder.pressure/BAR,pilotBarAbs:joints.pilot.pressure/BAR,
    outletBarAbs:air.outletPressure/BAR,peakOutletBarAbs:air.peakPressure/BAR,
    ramMm:joints.cylinder.position/MM,sheetZmm:bodies.sheet.translation[Z]/MM,
    cylinderMg:valve.cylinderMass/MG,portMg:air.portMass/MG,boundaryMg:air.boundaryMass/MG,
    airResidualKg:air.mass-air.initialMass-air.portMass+air.boundaryMass,
    peakExhaustGps:valve.peakExhaustFlow/G,peakSpeedMps:air.peakSpeed,
  }
  assert(Object.values(result).every(Number.isFinite),INVALID)
  return result
}

function counters(air:AirState) {
  const {leafCells,coarseCells,cellUpdates,uniformUpdates,remeshes,transportSteps,
    submissions,chamberSteps,rigidSteps,contactSteps} = air
  return {leafCells,coarseCells,cellUpdates,uniformUpdates,remeshes,transportSteps,
    submissions,chamberSteps,rigidSteps,contactSteps,
    updateFraction:uniformUpdates ? cellUpdates/uniformUpdates : undefined}
}

// Compare the two snapshots on their common output grid. Count mask changes
// separately so a moving solid is never compared with zero-pressure gas.
function fieldErrors(a:AirState,b:AirState) {
  assert.deepEqual(a.grid,b.grid)
  assert.equal(a.field.length,b.field.length)
  const {stride,pressure,density,velocityX,velocityY,velocityZ} = AirChannel
  let cells=0, maskDifferences=0, p2=0, v2=0, rho2=0
  for (let i=0;i<a.field.length;i+=stride) {
    if (!a.field[i+density] || !b.field[i+density]) {
      if (a.field[i+density]!==b.field[i+density]) maskDifferences++
      continue
    }
    cells++
    const squared = (k:number)=>(b.field[i+k]-a.field[i+k])**2
    p2+=squared(pressure)
    v2+=squared(velocityX)+squared(velocityY)+squared(velocityZ)
    rho2+=squared(density)
  }
  assert(cells,INVALID)
  return {cells,maskDifferences,pressureRmsPa:Math.sqrt(p2/cells),
    velocityRmsMps:Math.sqrt(v2/cells),densityRmsKgM3:Math.sqrt(rho2/cells)}
}

function summary(runs:Run[]) {
  const medianRates = Object.fromEntries(STAGES.map(stage=>{
    const wallMs = median(runs.map(run=>run.wallMs[stage]))
    const gpuExecutionMs = median(runs.map(run=>run.gpuExecutionMs[stage]))
    const realTimeFactor = SIM_MS[stage]/wallMs
    return [stage,{wallMs,gpuExecutionMs,realTimeFactor,simMsPerWallSecond:realTimeFactor*MS_PER_S}]
  }))
  const {fill,firstPulse,vent} = runs[0].states
  const snapshots = Object.fromEntries(SAMPLES.map(stage=>[stage,metrics(runs[0].states[stage])]))
  // A milligram per millisecond is a gram per second.
  const meanExhaustGps = {
    firstPulse:(firstPulse.air!.portMass-fill.air!.portMass)/MG/PULSE_MS,
    vent:(vent.air!.portMass-fill.air!.portMass)/MG/VENT_MS,
  }
  return {wallMsByRepeat:runs.map(r=>r.wallMs),gpuExecutionMsByRepeat:runs.map(r=>r.gpuExecutionMs),
    medianRates,firstRun:{snapshots,meanExhaustGps,counters:counters(vent.air!)}}
}

function compare(uniform:Run[],adaptive:Run[]) {
  const pairedSpeedup = Object.fromEntries(STAGES.map(stage=>{
    const byRepeat = uniform.map((run,i)=>run.wallMs[stage]/adaptive[i].wallMs[stage])
    const ratioOfMedians = median(uniform.map(run=>run.wallMs[stage])) /
      median(adaptive.map(run=>run.wallMs[stage]))
    return [stage,{byRepeat,median:median([...byRepeat]),ratioOfMedians}]
  }))
  const firstRunAdaptiveMinusUniform = Object.fromEntries(SAMPLES.map(stage=>{
    const a = uniform[0].states[stage], b = adaptive[0].states[stage]
    const base = metrics(a), candidate = metrics(b)
    const keys = Object.keys(base) as (keyof typeof base)[]
    const delta = Object.fromEntries(keys.map(key=>[key,candidate[key]-base[key]]))
    return [stage,{...delta,field:fieldErrors(a.air!,b.air!)}]
  }))
  const worst = {cylinderRelative:0,pilotRelative:0,portMassRelative:0,ramMm:0,sheetMm:0,absResidualKg:0}
  for (const [i,reference] of uniform.entries()) for (const stage of SAMPLES) {
    const a = metrics(reference.states[stage]), b = metrics(adaptive[i].states[stage])
    const discharged = stage===SAMPLES[0] ? reference.states.firstPulse.air!.portMass/MG : a.portMg
    worst.cylinderRelative = Math.max(worst.cylinderRelative,Math.abs(b.cylinderBarAbs/a.cylinderBarAbs-1))
    worst.pilotRelative = Math.max(worst.pilotRelative,Math.abs(b.pilotBarAbs/a.pilotBarAbs-1))
    worst.portMassRelative = Math.max(worst.portMassRelative,Math.abs((b.portMg-a.portMg)/discharged))
    worst.ramMm = Math.max(worst.ramMm,Math.abs(b.ramMm-a.ramMm))
    worst.sheetMm = Math.max(worst.sheetMm,Math.abs(b.sheetZmm-a.sheetZmm))
    worst.absResidualKg = Math.max(worst.absResidualKg,Math.abs(a.airResidualKg),Math.abs(b.airResidualKg))
  }
  return {pairedSpeedup,worst,firstRunAdaptiveMinusUniform}
}

function profile(mode:Mode,spacing:number) {
  // A fresh world enables stage boundaries, which change GPU command latency.
  const run = measure(setup(mode,spacing))
  const controllerMs = run.timer("controllerSeconds"), transportMs = run.timer("transportSeconds")
  const bodyMs = run.timer("bodySeconds")
  assert(controllerMs.total>0 && transportMs.total>0 && bodyMs.total>0,NO_TIMESTAMPS)
  return {controllerMs,transportMs,bodyMs,gpuExecutionMs:run.gpuExecutionMs,
    counters:counters(run.states.vent.air!)}
}

function benchmark(spacingMm:number) {
  delete process.env.FORGE_AIR_PROFILE
  const live = {uniform:setup(UNIFORM,spacingMm),adaptive:setup(ADAPTIVE,spacingMm)}
  const runs:Record<Mode,Run[]> = {uniform:[],adaptive:[]}
  for (let i=0;i<WARMUPS;i++) for (const mode of MODES) measure(live[mode])
  for (let i=0;i<repeats;i++) {
    const order = i%2 ? [...MODES].reverse() : MODES
    for (const mode of order) runs[mode].push(measure(live[mode]))
  }
  const {device,grid:{width,depth}} = runs.uniform[0].states.vent.air!
  assert.equal(device,runs.adaptive[0].states.vent.air!.device)
  const timing = {uniform:summary(runs.uniform),adaptive:summary(runs.adaptive)}
  const comparison = compare(runs.uniform,runs.adaptive)
  if (!values[SKIP_PROFILE]) process.env.FORGE_AIR_PROFILE="1"
  const stageProfile = values[SKIP_PROFILE] ? undefined :
    Object.fromEntries(MODES.map(mode=>[mode,profile(mode,spacingMm)]))
  return {spacingMm,device,grid:[width,width,depth],timing,comparison,stageProfile}
}

process.env.FORGE_AIR_BACKEND = COUPLED
const report = {node:process.version,backend:COUPLED,supplyBarAbs:SUPPLY_BAR,warmups:WARMUPS,repeats,
  simulatedMs:SIM_MS,ventIncludesFirstPulse:true,results:grids.map(benchmark)}
console.log(JSON.stringify(report,(_,v)=>typeof v==="number" ? Number(v.toPrecision(SIGNIFICANT_DIGITS)) : v,2))
