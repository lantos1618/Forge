import assert from "node:assert/strict"
import {cpus} from "node:os"
import {parseArgs} from "node:util"
import create, {controls,pitchesMM} from "../examples/09-v8.ts"
import {engineGas} from "../sdk/EngineCycle.ts"
import {manifoldBackends, type ManifoldBackend} from "../sdk/Manifold.ts"
import {native} from "../sdk/Native.ts"
import {firingOrder} from "../sdk/V8Cycle.ts"
import {session} from "../sdk/viewer.ts"

// Drive the same worker as the viewer, including both monitors, geometry,
// checkpoint and JSON reply. No display pacing, IPC, rendering or audio device.
// FORGE_V8_SPLIT=1 benchmarks the original per-degree Metal exchange.
const {values}=parseArgs({options:{
  repeats:{type:"string",default:"12"},warmup:{type:"string",default:"4"},
  mode:{type:"string",default:"both"},load:{type:"string",default:"both"},
  rpm:{type:"string"},throttle:{type:"string"},brake:{type:"string"},
  backend:{type:"string",default:"auto"},groups:{type:"string"},
  "webgpu-first":{type:"boolean"},
  mesh:{type:"string",default:"uniform"},
  first:{type:"string"},
  pitch:{type:"string",default:String(pitchesMM[0])},
  batch:{type:"string",default:String(1000/60)},
}})
const repeats=Number(values.repeats), warmup=Number(values.warmup), batch=Number(values.batch)
const modes=["3d","1d","coarse"], loads=["idle","loaded"]
const compareCoarse=values.mode==="compare",cpuOnly=compareCoarse || values.mode==="coarse"
const compareGpu=values.backend==="gpu", webgpuFirst=values["webgpu-first"]
const backends=compareGpu ? ["metal","webgpu"] as const :
  values.backend==="both" ? ["cpu","metal"] as const : manifoldBackends.filter(b=>b===values.backend)
// Order follows the V8 example's Air Mesh selector. "compare" keeps its
// original two spatial meshes. "rates" adds local stepping on the same grid.
const meshOptions=["uniform","adaptive","local"] as const
type Mesh=typeof meshOptions[number]
const compareMesh=values.mesh==="compare" || values.mesh==="rates"
const meshes=meshOptions.filter(mesh=>values.mesh==="rates" ||
  (values.mesh==="compare" ? mesh!=="local" : values.mesh===mesh))
// Rotate run order to distribute warm GPU and background load effects.
const first=values.first===undefined ? 0 : meshes.findIndex(m=>m===values.first)
if (first<0) throw new RangeError("--first must name a mesh included in this comparison")
const runOrder=[...meshes.slice(first),...meshes.slice(0,first)]
// A standalone WebGPU trial on Windows or Linux must collect the same
// per-crank pressure and two physical PCM streams as the paired Mac run.
const gpuTrace=compareGpu || values.backend==="webgpu"
const collectTrace=compareCoarse || compareMesh || backends.length===2 || gpuTrace
const pitches=pitchesMM.filter(p=>values.pitch==="all" || p===Number(values.pitch))
if (cpuOnly && !["cpu","auto"].includes(values.backend))
  throw new RangeError("Coarse and compare modes require the CPU backend")
if (webgpuFirst && !compareGpu) throw new RangeError("--webgpu-first requires --backend gpu")
if (gpuTrace) {
  if (values.mode==="1d" || values.mesh!=="uniform")
    throw new RangeError("WebGPU requires the uniform 3D exhaust mesh")
  if (process.env.FORGE_V8_SPLIT==="1")
    throw new RangeError("WebGPU requires batched V8 stepping. Unset FORGE_V8_SPLIT.")
}
if ((cpuOnly || values.mode==="1d") && values.mesh!=="uniform")
  throw new RangeError("Adaptive meshes require --mode 3d or both")
if (![...modes,"both","compare"].includes(values.mode) || ![...loads,"both"].includes(values.load) ||
    !backends.length || !pitches.length || !meshes.length ||
    !Number.isSafeInteger(repeats) || repeats<1 || !Number.isSafeInteger(warmup) || warmup<0 ||
    !(batch>0 && batch<=1000/30))
  throw new RangeError(`npm run bench:v8 -- [--mode 3d|1d|both|coarse|compare] [--mesh uniform|adaptive|local|compare|rates] [--first uniform|adaptive|local] [--backend auto|cpu|metal|webgpu|both|gpu] [--webgpu-first] [--groups auto|1..32] [--pitch ${pitchesMM.join("|")}|all] [--load idle|loaded|both] [--rpm n] [--throttle percent] [--brake Nm] [--batch ms] [--repeats n] [--warmup n]`)

const groups=values.groups ?? process.env.FORGE_V8_GROUPS ?? "auto"
const requestedGroups=groups==="auto" ? groups : Number(groups)
if (requestedGroups==="auto") delete process.env.FORGE_V8_GROUPS
else {
  if (!/^\d+$/.test(groups) || requestedGroups<1 || requestedGroups>32)
    throw new RangeError("--groups or FORGE_V8_GROUPS requires auto or an integer from 1 to 32")
  process.env.FORGE_V8_GROUPS=String(requestedGroups)
}

function override(name:"rpm"|"throttle"|"brake",{min,max}:typeof controls.initialRpm) {
  const raw=values[name]
  if (raw===undefined) return
  const n=Number(raw)
  if (!raw.trim() || !Number.isSafeInteger(n) || n<min || n>max)
    throw new RangeError(`--${name} requires an integer between ${min} and ${max}`)
  return n
}
const rpm=override("rpm",controls.initialRpm),throttle=override("throttle",controls.throttlePct)
const brake=override("brake",controls.loadNm)

// Count time inside the existing binding, including marshalling. Scope the
// timer to this benchmark process so ordinary playback pays no timer cost.
const Manifold=native.Manifold
type PressureTrace={endMs:number,gaugePa:number}[]
// Match readGPUFrame in V8Cycle. Each crank record ends with eight valve
// pressures, a sample count, an optional active volume count, then pressure
// and volume flow for each bank.
const c1Offset=8+16*firingOrder.length, countOffset=c1Offset+firingOrder.length
class TimedManifold extends Manifold {
  static current?:TimedManifold
  airMs=0
  airCalls=0
  v8Ms=0
  v8Calls=0
  readonly groupWidth:number
  readonly adaptive:boolean
  readonly localTimeStepping:boolean
  readonly trace:PressureTrace=[]
  elapsedMs=0
  constructor(...args:ConstructorParameters<typeof Manifold>) {
    super(...args)
    this.groupWidth=args[5] ?? 1
    this.adaptive=args[7] ?? false
    this.localTimeStepping=args[8] ?? false
    TimedManifold.current=this
  }
  pressure(dt:number,outletPa:number) {
    this.elapsedMs+=dt*engineGas.MS_PER_S
    this.trace.push({endMs:this.elapsedMs,gaugePa:outletPa-engineGas.AMBIENT})
  }
  override stepPacked(dt:number,charges:Float64Array) {
    const start=performance.now()
    const result=super.stepPacked(dt,charges)
    this.airMs+=performance.now()-start
    ++this.airCalls
    if (collectTrace) this.pressure(dt,result[3*(charges.length/4)])
    return result
  }
  override stepV8(params:Float64Array,state:Float64Array,durationMs:number,maxSteps:number) {
    const start=performance.now()
    const result=super.stepV8(params,state,durationMs,maxSteps)
    this.v8Ms+=performance.now()-start
    ++this.v8Calls
    if (collectTrace) {
      for (let at=0;at<result.length && result[at]!==0;) {
        const n=result[at+countOffset]
        if (!(n>=2)) throw new Error("Invalid V8 pressure trace")
        this.pressure(result[at],result[at+c1Offset])
        at+=countOffset+1+Number(this.adaptive)+4*n
      }
    }
    return result
  }
}
type SourceBlock={first:number,banks:readonly string[]}
const round=(n:number)=>Number(n.toFixed(4))
async function profile(exhaust:number,load:string,requested:ManifoldBackend="auto",pitchMm=pitchesMM[0],mesh:Mesh="uniform") {
  const update=session(create())
  const settings={initialRpm:rpm ?? (load==="idle" ? 950 : 3416),
    throttlePct:throttle ?? (load==="idle" ? 13 : 99),loadNm:brake ?? 170}
  const manifoldBackend=manifoldBackends.indexOf(requested),airPitch=pitchesMM.indexOf(pitchMm)
  const airMesh=meshOptions.indexOf(mesh)
  const scene=await update({autoStudy:true,values:{...settings,exhaust,manifoldBackend,airPitch,airMesh}})
  assert.ok("motion" in scene && scene.motion && "live" in scene.motion && scene.motion.live)
  const grid=TimedManifold.current
  TimedManifold.current=undefined
  assert.equal(!!grid,modes[exhaust]!=="1d")
  if (grid) {
    assert.equal(grid.adaptive,mesh!=="uniform","Requested mesh did not reach the native solver")
    assert.equal(grid.localTimeStepping,mesh==="local","Requested time stepping did not reach the native solver")
  }
  const backend=grid?.backend()
  if (requested!=="auto") assert.equal(backend,requested,"Requested manifold backend did not run")
  const request={advanceMs:batch,audioRate:1}
  let solve=0, pack=0, json=0, steps=0, previous=0, simulated=0, pressureStart=0
  let before:ReturnType<TimedManifold["profile"]>|undefined,lastOutletPa=0
  const timings:number[]=[], rpms:number[]=[]
  const sources:SourceBlock[]=[]
  const hz=scene.motion.audioPhysicalHz
  for (let i=-warmup;i<repeats;i++) {
    if (i===0 && grid) {
      grid.airMs=grid.airCalls=grid.v8Ms=grid.v8Calls=0
      pressureStart=grid.trace.length
      before=grid.profile()
    }
    const start=performance.now()
    const result=await update(request)
    const packed=performance.now()
    JSON.stringify(result)
    const end=performance.now()
    assert.ok("sample" in result && !result.done && result.sample.audioPCM!==undefined && result.sample.audioPhysicalPCM!==undefined)
    const {ms,rpm,outletPa,audioSourcesPCM,audioPhysicalStartMs}=result.sample
    assert.ok(ms>=previous && rpm!==undefined && Number.isFinite(rpm))
    if (i>=0) {
      simulated+=ms-previous
      timings.push(end-start)
      rpms.push(rpm)
      steps+=result.steps
      solve+=result.solveMs
      pack+=packed-start-result.solveMs
      json+=end-packed
      if (grid) {
        assert.ok(outletPa!==undefined && Number.isFinite(outletPa) && audioSourcesPCM?.length===2)
        lastOutletPa=outletPa
        if (collectTrace) {
          assert.ok(hz && audioPhysicalStartMs!==undefined)
          sources.push({first:Math.round(audioPhysicalStartMs*hz/engineGas.MS_PER_S),banks:audioSourcesPCM})
        }
      }
    }
    previous=ms
  }
  timings.sort((a,b)=>a-b)
  const total=timings.reduce((a,b)=>a+b,0), mean=(n:number)=>round(n/repeats)
  const percentile=(p:number)=>round(timings[Math.ceil(p*repeats)-1])
  const after=grid?.profile()
  const {airMs=0,airCalls=0,v8Ms=0,v8Calls=0}=grid ?? {}
  const submissions=before && after ? after.submissions-before.submissions : 0
  const v8Dispatches=before && after ? after.v8Dispatches-before.v8Dispatches : 0
  const substeps=before && after ? after.substeps-before.substeps : 0
  const activeCellSteps=before && after ? after.activeCellSteps-before.activeCellSteps : 0
  const coarseCellSteps=before && after ? after.coarseCellSteps-before.coarseCellSteps : 0
  const skippedCoarseSteps=before && after ? after.skippedCoarseSteps-before.skippedCoarseSteps : 0
  const pairedSteps=before && after ? after.pairedSteps-before.pairedSteps : 0
  // Count state updates separately from the active mesh. The coarse cells
  // still exist on the intervening fine step and still exchange face flux.
  const actualCellSteps=activeCellSteps-skippedCoarseSteps
  // Each substep counts exactly once, even if it falls between UI updates.
  // The range spans the grid lifetime, including warm-up. Counts exclude warm-up.
  const meshStats=before && after && modes[exhaust]==="3d" && {
    mesh,baseCells:after.baseCells,fineCells:after.fineCells,maxVolumeCells:after.maxVolumeCells,
    minCells:after.minCells,maxCells:after.maxCells,meshChanges:after.meshChanges-before.meshChanges,
    activeCellSteps,meanActiveCells:substeps ? round(activeCellSteps/substeps) : null,
    coarseCellSteps,skippedCoarseSteps,pairedSteps,actualCellSteps,
    meanUpdatedCells:substeps ? round(actualCellSteps/substeps) : null,
    coarseUpdatesSavedPct:coarseCellSteps ? round(100*skippedCoarseSteps/coarseCellSteps) : null,
    totalUpdatesSavedPct:activeCellSteps ? round(100*skippedCoarseSteps/activeCellSteps) : null,
  }
  if (meshStats) {
    assert.ok(meshStats.baseCells>0 && (!substeps || activeCellSteps>0) &&
      0<=skippedCoarseSteps && skippedCoarseSteps<=coarseCellSteps && coarseCellSteps<=activeCellSteps &&
      pairedSteps>=0 && pairedSteps<=substeps,"Invalid mesh work counters. Rebuild the native addon.")
    if (mesh!=="local") assert.ok(!pairedSteps && !skippedCoarseSteps,"Unexpected local stepping")
  }
  // GPU and wait times overlap. WebGPU devices may lack timestamp queries.
  const gpuMs=before && after ? after.gpuMs-before.gpuMs : 0
  const nativeStep=before && after && {
    submissions,substeps,
    ...(v8Calls && {v8Groups:after.v8Groups,v8Dispatches,dispatchesPerSubmission:round(v8Dispatches/submissions),
      v8ParallelSubmissions:after.v8ParallelSubmissions-before.v8ParallelSubmissions}),
    ...(submissions && {stepsPerSubmission:round(steps/submissions)}),
    meanMs:{wall:mean(after.wallMs-before.wallMs),gpu:backend==="webgpu" && !gpuMs ? null : mean(gpuMs),
      wait:mean(after.waitMs-before.waitMs)},
  }
  if (nativeStep) assert.ok(Object.values(nativeStep.meanMs).every(time=>time===null || (Number.isFinite(time) && time>=0)))
  const adapter=after?.adapter
  if (backend==="webgpu") assert.ok(adapter && !adapter.isFallbackAdapter &&
    (adapter.vendor || adapter.device || adapter.architecture || adapter.description),
    "Missing hardware WebGPU adapter identity")
  if (backend==="webgpu" || (compareGpu && backend==="metal")) {
    assert.ok(steps>0 && substeps>0 && v8Calls>0 && !airCalls,`Expected only coupled ${backend} steps`)
    assert.ok(grid && after && grid.groupWidth===1 && grid.cells()===after.baseCells,
      `Expected the full uniform ${backend} raster`)
  }
  if ((backend==="metal" || backend==="webgpu") && steps) {
    assert.ok(submissions>0,`No ${backend} work submitted`)
    if (process.env.FORGE_V8_SPLIT==="1") assert.equal(v8Calls,0,"Expected the split Metal solver")
    else {
      assert.ok(v8Calls>0,`Expected the batched ${backend} solver`)
      assert.ok(after && after.v8Groups>=1 && v8Dispatches>=v8Calls,`Missing coupled ${backend} dispatch counters`)
      if (requestedGroups!=="auto") assert.equal(after.v8Groups,requestedGroups,`Requested ${backend} group count did not run`)
    }
  }
  const rate=simulated/total
  const trace=gpuTrace && grid && {pressureSamples:grid.trace.length-pressureStart,sourcePcmHz:hz,
    sourcePcmSamples:[0,1].map(bank=>{
      const {first,end}=bankSamples(sources,bank)
      return end-first
    })}
  const result={mode:modes[exhaust],load,settings,...meshStats,...(grid && {backend,pitchMm,cells:grid.cells(),lastOutletPa,
      ...(grid.groupWidth>1 && {groupWidth:grid.groupWidth})}),nativeStep,
    rpm:[Math.round(Math.min(...rpms)),Math.round(Math.max(...rpms))],lastRpm:rpms.at(-1)!,
    ...(backend==="metal" && {metalPath:v8Calls ? (airCalls ? "mixed" : "batched") : airCalls ? "split" : "idle"}),
    ...(backend==="webgpu" && {webgpuPath:"batched",adapter}),
    ...(trace && {trace}),
    steps,airCalls,v8Calls,simulatedMs:round(simulated),wallMs:round(total),workerRate:round(rate),
    speedupNeededFor1x:rate>0 ? round(Math.max(1,1/rate)) : null,
    meanMs:{manifold:mean(airMs),coupledV8:mean(v8Ms),otherIntegrationAndAudio:mean(solve-airMs-v8Ms),
      workerAndCheckpoint:mean(pack),json:mean(json),total:mean(total)},
    p50Ms:percentile(0.5),p95Ms:percentile(0.95),manifoldPercent:round(100*airMs/total),
    nativePercent:round(100*(airMs+v8Ms)/total)}
  return {result,rate,sources,hz,trace:grid?.trace ?? [],rpms}
}

// The crank speeds can diverge. Integrate differences over overlapping
// physical intervals, holding each C1 end pressure for its one crank step.
function pressureError(reference:PressureTrace,candidate:PressureTrace,mesh?:Mesh) {
  const start=warmup*batch,end=(warmup+repeats)*batch
  let i=0,j=0,t=start,aSum=0,bSum=0,absolute=0,squared=0,energy=0
  while (t<end-1e-9) {
    const a=reference[i],b=candidate[j]
    assert.ok(a && b,"Pressure trace ends before the requested comparison interval")
    if (a.endMs<=t) {++i;continue}
    if (b.endMs<=t) {++j;continue}
    const next=Math.min(a.endMs,b.endMs,end),dt=next-t
    const delta=b.gaugePa-a.gaugePa
    aSum+=a.gaugePa*dt
    bSum+=b.gaugePa*dt
    absolute+=Math.abs(delta)*dt
    squared+=delta*delta*dt
    energy+=a.gaugePa**2*dt
    t=next
  }
  assert.ok(Number.isFinite(aSum+bSum+absolute+squared+energy))
  const duration=t-start
  return {ambientPa:engineGas.AMBIENT,windowMs:round(duration),
    referenceMeanGaugePa:aSum/duration,...(compareMesh && mesh==="local" ? {localMeanGaugePa:bSum/duration} :
      compareMesh ? {adaptiveMeanGaugePa:bSum/duration} :
      compareCoarse ? {coarseMeanGaugePa:bSum/duration} :
      compareGpu ? {webgpuMeanGaugePa:bSum/duration} : {metalMeanGaugePa:bSum/duration}),
    meanSignedErrorPa:(bSum-aSum)/duration,meanAbsoluteErrorPa:absolute/duration,
    rmsErrorPa:Math.sqrt(squared/duration),relativeRmsError:energy>0 ? Math.sqrt(squared/energy) : null}
}

// A GPU batch boundary need not be a CPU packet boundary. Use the physical
// sample clock of each bank before camera propagation or playback smoothing.
function bankSamples(blocks:SourceBlock[],bank:number) {
  const first=blocks[0].first
  let end=first
  const data=Buffer.concat(blocks.map(block=>{
    assert.equal(block.first,end,"Gap or overlap on the physical audio clock")
    const samples=Buffer.from(block.banks[bank],"base64")
    end+=samples.length/Float32Array.BYTES_PER_ELEMENT
    return samples
  }))
  return {first,end,data}
}
type Run=Awaited<ReturnType<typeof profile>>
function compare(reference:Run,candidate:Run,adaptive?:Run) {
  const ref=reference.result,other=candidate.result
  assert.equal(ref.mode,"3d")
  assert.equal(ref.pitchMm,other.pitchMm)
  if (compareMesh) {
    assert.equal(ref.backend,other.backend,"Mesh comparisons must use the same backend")
    assert.equal(ref.mesh,"uniform")
    assert.ok(other.mesh==="adaptive" || other.mesh==="local")
    assert.equal(ref.cells,other.baseCells,"The adaptive mesh must start from the same raster")
  } else if (compareGpu) {
    assert.equal(ref.backend,"metal")
    assert.equal(other.backend,"webgpu")
    assert.equal(other.mode,"3d")
    assert.equal(ref.mesh,"uniform")
    assert.equal(other.mesh,"uniform")
    assert.equal(ref.cells,other.cells,"GPU backends used different exhaust grids")
  } else {
    assert.equal(ref.backend,"cpu")
    assert.equal(other.backend,compareCoarse ? "cpu" : "metal")
    if (compareCoarse) {
      assert.equal(other.mode,"coarse")
      assert.ok(other.cells!<ref.cells!,"Coarse volume count did not decrease. Check the native addon.")
    } else if (ref.mesh!=="uniform") assert.equal(ref.baseCells,other.baseCells)
    else assert.equal(ref.cells,other.cells)
  }
  const {speedup,...metrics}=difference(reference,candidate)
  return {load:ref.load,settings:ref.settings,pitchMm:ref.pitchMm,
    ...(compareMesh ? {backend:ref.backend,mesh:other.mesh,uniformCells:ref.cells,
      meanActiveCells:other.meanActiveCells,meanUpdatedCells:other.meanUpdatedCells,
      uniformWorkerRate:ref.workerRate,...(other.mesh==="local"
        ? {localWorkerRate:other.workerRate,localSpeedup:speedup}
        : {adaptiveWorkerRate:other.workerRate,adaptiveSpeedup:speedup})}
      : compareCoarse ? {coarseSpeedup:speedup}
      : compareGpu ? {mesh:ref.mesh,cells:ref.cells,metalWorkerRate:ref.workerRate,webgpuWorkerRate:other.workerRate,
        webgpuSpeedup:speedup,webgpuRateChangePct:round(100*(candidate.rate/reference.rate-1))}
      : {mesh:ref.mesh,metalSpeedup:speedup}),
    ...metrics,
    // Compare against single-rate Adaptive too, to isolate time stepping.
    ...(adaptive && {vsAdaptive:difference(adaptive,candidate)})}
}

function difference(reference:Run,candidate:Run) {
  const ref=reference.result,other=candidate.result
  assert.equal(reference.hz,candidate.hz)
  let energy=0,error=0,samples=0,unmatched=0
  for (let bank=0;bank<reference.sources[0].banks.length;++bank) {
    const a=bankSamples(reference.sources,bank),b=bankSamples(candidate.sources,bank)
    const first=Math.max(a.first,b.first),end=Math.min(a.end,b.end)
    unmatched+=a.end-a.first+b.end-b.first-2*Math.max(0,end-first)
    for (let j=first;j<end;++j) {
      const x=a.data.readFloatLE((j-a.first)*Float32Array.BYTES_PER_ELEMENT)
      const y=b.data.readFloatLE((j-b.first)*Float32Array.BYTES_PER_ELEMENT)
      energy+=x*x
      error+=(x-y)**2
      ++samples
    }
  }
  assert.ok(Number.isFinite(energy+error))
  if (compareGpu) assert.ok(samples>0,"No overlapping exhaust audio to compare")
  const speedup=reference.rate>0 ? round(candidate.rate/reference.rate) : null
  return {speedup,
    c1Backpressure:pressureError(reference.trace,candidate.trace,other.mesh),
    replyRmsRpmError:Math.sqrt(reference.rpms.reduce((sum,x,i)=>sum+(x-candidate.rpms[i])**2,0)/reference.rpms.length),
    absLastRpmDiff:Math.abs(other.lastRpm-ref.lastRpm),
    absLastOutletPaDiff:Math.abs(other.lastOutletPa!-ref.lastOutletPa!),
    sourcePcmSamples:samples,sourcePcmUnmatchedSamples:unmatched,
    sourcePcmRelativeRmsError:energy>0 ? Math.sqrt(error/energy) : null}
}

const results=[],comparisons=[]
try {
  native.Manifold=TimedManifold
  const selectedLoads=loads.filter(load=>values.load==="both" || values.load===load)
  if (values.mode!=="1d") {
    const variants=cpuOnly ? (compareCoarse ? ["3d","coarse"] : ["coarse"]).map(mode=>({mode,backend:"cpu" as const}))
      : backends.map(backend=>({mode:"3d",backend}))
    if (webgpuFirst) variants.reverse()
    for (const load of selectedLoads) for (const pitch of pitches) {
      const runs:Run[]=[]
      for (const {mode,backend} of variants) {
        for (const mesh of runOrder) {
          const run=await profile(modes.indexOf(mode),load,backend,pitch,mesh)
          results.push(run.result)
          runs.push(run)
        }
        // Use a common uniform reference for this backend, pitch and load.
        // Other modes compare backends or the CPU coarse solver.
        if (compareMesh) {
          const [uniform,adaptive,local]=meshes.map(mesh=>runs.find(run=>run.result.mesh===mesh)!)
          comparisons.push(compare(uniform,adaptive))
          if (local) comparisons.push(compare(uniform,local,adaptive))
          runs.length=0
        }
      }
      // Trial order changes, but Metal stays the reference for --backend gpu.
      if (runs.length===2) comparisons.push(webgpuFirst ? compare(runs[1],runs[0]) : compare(runs[0],runs[1]))
    }
  }
  if (values.mode==="both" || values.mode==="1d")
    for (const load of selectedLoads) results.push((await profile(modes.indexOf("1d"),load)).result)
} finally {
  native.Manifold=Manifold
}
const report={cpu:cpus()[0]?.model,node:process.version,batchMs:batch,repeats,warmup,requestedGroups,results,comparisons}
export type V8Trial=typeof report
console.log(JSON.stringify(report,null,2))
