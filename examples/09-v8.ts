import { b, u, runMode, definePlayback, PanelPlacement as Place, PlaybackControl as Tool,
  type LiveCheckpoint, type StudyChamber } from "../sdk/index.ts"
import { CYCLE_DEG } from "../sdk/EngineCycle.ts"
import { manifoldBackends } from "../sdk/Manifold.ts"
import { v8Cycle, v8Steps, v8StepDeg, type V8Checkpoint, type V8Spec } from "../sdk/V8Cycle.ts"
import { createV8Geometry, crankHandle, geometryControls, deckHeightM, delta, motionAt, v8Pipes } from "../sdk/V8Geometry.ts"
import { outletRecording, outletStream, type OutletAudio } from "../sdk/ExhaustSound.ts"
import { v8Sound, v8Stream, type V8Audio } from "../sdk/V8Sound.ts"
export { model } from "../sdk/V8Geometry.ts"

// A 90° cross-plane V8. Each cylinder has its own charge and valves.
// The intake-TDC reference, internal pressure trace and piston readouts
// use cylinder 1. Shaft torque and the exhaust mix include both banks.
const fullThrottle=100, sparkOn=1, sparkOptions=["Off","On"]
const idleRpm=950, idleThrottle=13, brakeAtReferenceRpm=170, heatPerChargeJ=680
const sparkAdvance=16, startingAngle=405, minRpm=700, maxRpm=6000
const maxLoadNm=600, maxHeatJ=950, maxAdvance=35, maxCycles=32
const paPerBar=1e5, pressureScale=6e6, speedScale=24, playbackScale=1
const exhaustModes=[
  {label:"3D coupled",analysis:"8 cylinders · 3D exhaust",audioLabel:"V8 · 3D outlet pressure"},
  {label:"1D preview",analysis:"8 cylinders · 1D preview",audioLabel:"V8 · 1D preview"},
  {label:"3D coarse · CPU",analysis:"8 cylinders · 3D coarse",audioLabel:"V8 · 3D coarse outlet pressure"},
] as const
const coupled=0, preview=1, coarse=2, coarseGroupWidth=4
const backendLabels={auto:"Auto",metal:"Metal",cpu:"CPU",webgpu:"WebGPU"}
const groupOptions=[0,1,8,16,19,32]
const meshOptions=[
  {label:"Uniform",settings:{}},
  {label:"Adaptive",settings:{mesh:"adaptive"}},
  {label:"Adaptive · 2 rates",settings:{mesh:"adaptive",localTimeStepping:true}},
] as const
export const pitchesMM=Object.freeze([14.75,11.8,9.83])
const pitchOptions=pitchesMM.map(p=>`${p} mm`)
const defaultPitch=0, initialAirBatchMs=2, coarseAirBatchMs=1000/60
const previewResolution=`${v8StepDeg}° crank · 48 kHz pipes`
const airResolution=(cells:number,pitch:number,backend:"metal"|"cpu"|"webgpu",grouped:boolean,batched=false)=>grouped ?
  `${cells} volumes · ${pitch} mm base · ${backendLabels[backend]}` :
  backend==="webgpu" ? `${v8StepDeg}° · ${cells} cells · ${pitch} mm · ${batched ? "batched · WebGPU" : "split · CPU"}` :
  backend==="metal" ? `${v8StepDeg}° · ${cells} cells · ${pitch} mm · ${batched ? "batched" : "split"} · Metal` :
  `${v8StepDeg}° crank · ${cells} cells · ${pitch} mm · ${backendLabels[backend]}`
const phasePrefix="C1 · ", sparkSuffix=" · Spark "
const badGrip="Choose a finite target angle or release the shaft"
const badPlan="Check the cycle count, display stride and ordered throttle or load keyframes"
const liveControls=["throttlePct","loadNm","spark","heatJ","advanceDeg"] as const
const bakeControls=["cycles"] as const
const pinnedControls=["exhaust","manifoldBackend","metalGroups","airMesh","airPitch","tailDiameter"] as const
const liveGeometryControls=["bore"] as const
const readouts=[
  {field:"angleDeg",label:"Crank",unit:"°",digits:0},
  {field:"pressureBar",label:"C1",unit:"bar abs",digits:2},
  {field:"temperatureK",label:"C1",unit:"K",digits:0},
  {field:"velocity",label:"Piston 1",unit:"m/s",digits:2},
] as const
const playbackUI={
  controls:[Tool.Details,Tool.Peak,Tool.Spark,Tool.Vectors,Tool.Pressure,Tool.Thermal,Tool.Audio,Tool.Spectrum],
  panels:[
    {title:"V8 · Drive", placement:Place.Right, inputs:["throttlePct","loadNm"],
      readouts:[{field:"rpm",label:"Shaft",unit:"rpm",digits:0},
        {field:"outletPa",label:"C1 exhaust",unit:"bar abs",digits:3,scale:1/paPerBar},
        {field:"torqueNm",label:"Gas torque",unit:"N·m",digits:1}]},
    {title:"Exhaust",inputs:pinnedControls},
    {title:"Ignition",inputs:["spark","heatJ","advanceDeg"]},
    {title:"Cam profile",inputs:["camLift","camDurationDeg"]},
  ],
} as const

interface Drive {throttlePct:number;loadNm:number}
export interface V8Bake {
  readonly cycles:number
  readonly displayStride:number
  readonly keyframes:readonly (Partial<Drive> & {readonly atMs:number})[]
}
// A schedule applies only to an explicit bake. All crank steps still
// contribute to the exhaust and pressure traces between displayed poses.
export const bakePlan:V8Bake={
  cycles:12,displayStride:12,
  keyframes:[
    // {atMs:400,throttlePct:80},
    // {atMs:900,throttlePct:idleThrottle},
  ],
}
export const controls=b.inputs({
  runMode,
  exhaust:b.choice(exhaustModes.map(mode=>mode.label),coupled),
  manifoldBackend:b.choice(manifoldBackends.map(key=>backendLabels[key])),
  metalGroups:b.choice(groupOptions.map(count=>count ? String(count) : "Auto")),
  airMesh:b.choice(meshOptions.map(option=>option.label)),
  airPitch:b.choice(pitchOptions,defaultPitch),
  throttlePct:b.count(idleThrottle,0,fullThrottle),
  loadNm:b.count(brakeAtReferenceRpm,0,maxLoadNm),
  initialRpm:b.count(idleRpm,minRpm,maxRpm),
  crankAngleDeg:b.count(startingAngle,0,CYCLE_DEG),
  spark:b.choice(sparkOptions,sparkOn),
  heatJ:b.count(heatPerChargeJ,0,maxHeatJ),
  advanceDeg:b.count(sparkAdvance,0,maxAdvance),
  ...geometryControls,
  cycles:b.count(bakePlan.cycles,1,maxCycles),
})

interface SavedV8 {readonly solver:V8Checkpoint;readonly audio:V8Audio|OutletAudio}
function validate(plan:V8Bake) {
  if (!Number.isSafeInteger(plan.cycles) || plan.cycles<1 || plan.cycles>maxCycles ||
      !Number.isSafeInteger(plan.displayStride) || plan.displayStride<1) throw new RangeError(badPlan)
  let previous=-Infinity
  for (const {atMs,throttlePct,loadNm} of plan.keyframes) {
    if (!Number.isFinite(atMs) || atMs<0 || atMs<=previous ||
        (throttlePct===undefined && loadNm===undefined) ||
        (throttlePct!==undefined && !(throttlePct>=0 && throttlePct<=fullThrottle)) ||
        (loadNm!==undefined && !(loadNm>=0 && loadNm<=maxLoadNm))) throw new RangeError(badPlan)
    previous=atMs
  }
}

export default function createV8Study() {
  const design=createV8Geometry(controls)
  const grip:{targetDeg:number|null;driveRpm?:number}={targetDeg:null}
  function grabCrank(targetDeg:number|null,driveRpm?:number) {
    if ((targetDeg!==null && !Number.isFinite(targetDeg)) ||
        (driveRpm!==undefined && (targetDeg===null || !Number.isFinite(driveRpm)))) throw new RangeError(badGrip)
    grip.targetDeg=targetDeg
    grip.driveRpm=driveRpm
  }
  const baseSpec=design.specification
  function specificationFor(settings:typeof design.settings):V8Spec {
    const engine=baseSpec()
    const {exhaust,manifoldBackend,metalGroups,airMesh,airPitch,tailDiameter}=settings
    if (exhaust===preview) return engine
    // Coarsen the same pipe geometry. Keep the full grid's backend choice
    // intact when switching to the grouped CPU solver and back.
    const pipes={...v8Pipes(engine,tailDiameter),pitchM:u.mm(pitchesMM[airPitch])}
    const backend=manifoldBackends[manifoldBackend], v8Groups=groupOptions[metalGroups]
    return {...engine,manifold:exhaust===coarse ?
      {...pipes,backend:"cpu",groupWidth:coarseGroupWidth} :
      {...pipes,backend,...meshOptions[airMesh].settings,
        ...(backend!=="cpu" && v8Groups && {v8Groups})}}
  }
  function specification() {return specificationFor(design.settings)}
  function cycle() {return v8Cycle(specification(),design.settings.crankAngleDeg)}
  function stream(plan?:V8Bake,saved?:V8Checkpoint,initial=design.settings) {
    const start=initial.crankAngleDeg
    const drive=plan && {throttlePct:initial.throttlePct,loadNm:initial.loadNm}
    const snapshot=specificationFor(initial)
    const spec={
      ...snapshot,boreM:saved?.state.bore ?? snapshot.boreM,
      get throttle(){return (drive ?? design.settings).throttlePct/fullThrottle},
      get loadNm(){return (drive ?? design.settings).loadNm},
      get heatJ(){return (plan ? initial : design.settings).heatJ},
      get advanceDeg(){return (plan ? initial : design.settings).advanceDeg},
      get sparkEnabled(){return (plan ? initial : design.settings).spark===sparkOn},
    } satisfies V8Spec
    const reference=motionAt(spec,start).poses, bodies=Object.keys(reference)
    const solver=v8Steps(spec,start,plan?.cycles,plan ? undefined : grip,saved)
    const audioSourcesM=spec.manifold?.outlets.map(p=>p.center)
    const {analysis,audioLabel}=exhaustModes[initial.exhaust]
    const pitch=pitchesMM[initial.airPitch]
    const volumeLabel=spec.manifold?.localTimeStepping ? "volumes · 2 rates" : "adaptive volumes"
    const regular=solver.cells && solver.backend ?
      airResolution(solver.cells,pitch,solver.backend,initial.exhaust===coarse) : previewResolution
    const batched=solver.cells && (solver.backend==="metal" || solver.backend==="webgpu") ?
      airResolution(solver.cells,pitch,solver.backend,false,true) : regular
    const deck=deckHeightM(spec)
    function* frames() {
      let cursor=0, activeVolumes=0, adaptiveResolution=""
      for (const state of solver) {
        if (spec.manifold?.mesh==="adaptive" && solver.backend && solver.cells && solver.cells!==activeVolumes) {
          activeVolumes=solver.cells
          adaptiveResolution=`${activeVolumes} ${volumeLabel} · ${pitch} mm base · ${backendLabels[solver.backend]}`
        }
        const resolution=adaptiveResolution || (solver.batched() ? batched : regular)
        if (plan && drive) {
          while (cursor<plan.keyframes.length && plan.keyframes[cursor].atMs<=state.ms) {
            const change=plan.keyframes[cursor++]
            drive.throttlePct=change.throttlePct ?? drive.throttlePct
            drive.loadNm=change.loadNm ?? drive.loadNm
          }
          // Each drive edit takes effect immediately after its first crossing.
          // A bake may batch only as far as the next unprocessed keyframe.
          solver.setTargetMs(plan.keyframes[cursor]?.atMs ?? Infinity)
        }
        // Only materialize CAD transforms when the viewer or an export
        // asks for them. Audio and physics consume every crank degree.
        const radiusM=spec.boreM/2, lengthM=spec.clearanceM+u.mm(state.mm)
        let pose:ReturnType<typeof motionAt>|undefined
        const motion=()=>pose ??= motionAt(spec,state.angleDeg,state.rpm)
        const phaseLabel=phasePrefix+state.stroke+(state.spark ? sparkSuffix+state.firingCylinder : "")
        yield {...state,analysis,resolution,phaseLabel,
          gas:[deck-lengthM,lengthM,radiusM,state.pressureBar*paPerBar],
          ...(drive && {inputs:{...drive}}),
          get chambers():StudyChamber[] {
            const {gasBases,gasAxes}=motion()
            return state.cylinders.map((c,i)=>({baseM:gasBases[i],axis:gasAxes[i],
              lengthM:spec.clearanceM+u.mm(c.mm),radiusM,pressurePa:c.pressureBar*paPerBar,temperatureK:c.temperatureK}))
          },
          get vectors(){return motion().vectors},
          get poses(){return bodies.map(key=>delta(motion().poses[key],reference[key]))},
        }
        if (!plan && spec.boreM!==u.mm(design.settings.bore)) {
          const {boreM,pistonKg}=design.specification()
          spec.boreM=boreM
          spec.pistonKg=pistonKg
        }
      }
    }
    return {bodies,frames:frames(),checkpoint:solver.checkpoint,setTargetMs:solver.setTargetMs,
      pressureScale,speedScale,playbackScale,audioLabel,audioSourcesM}
  }
  function live(saved?:SavedV8,initial=design.settings) {
    const source=stream(undefined,saved?.solver,initial)
    const audio=saved?.audio.fork() ?? (source.audioSourcesM ? outletStream(source.audioSourcesM.length) : v8Stream())
    const initialBatchMs=initial.exhaust===coarse ? coarseAirBatchMs :
      source.audioSourcesM ? initialAirBatchMs : undefined
    return {...source,audio,initialBatchMs,checkpoint():LiveCheckpoint {
      const copy={solver:source.checkpoint(),audio:audio.fork()}
      return {bytes:copy.solver.bytes+copy.audio.bytes,restore:()=>live(copy,initial)}
    }}
  }
  function bake(overrides:Partial<V8Bake>={}) {
    const plan={...bakePlan,cycles:design.settings.cycles,...overrides}
    validate(plan)
    const {frames,checkpoint,setTargetMs,...metadata}=stream(plan)
    const samples=Array.from(frames)
    const audio=metadata.audioSourcesM ? outletRecording(samples,metadata.audioSourcesM.length) : {audioWav:v8Sound(samples)}
    return {...metadata,samples,displayStride:plan.displayStride,...audio,
      stalled:samples.length<plan.cycles*CYCLE_DEG/v8StepDeg+1}
  }
  return definePlayback(Object.assign(design,{grabCrank,crankHandle,cycle,specification}),
    {live,bake,liveControls,liveGeometryControls,bakeControls,pinnedControls,playbackUI,readouts})
}
