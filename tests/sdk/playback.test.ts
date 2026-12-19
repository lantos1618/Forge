import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {test} from "node:test"
import {fileURLToPath} from "node:url"
import {b, createEngine, definePlayback, PanelPlacement, PlaybackControl, PlaybackWidget, runMode, runModes, StudyKind,
  type PlaybackUIFor, type StudyReadout} from "../../sdk/index.ts"
import createLever from "../../examples/04-lever.ts"
import createQev from "../../examples/07-qev.ts"
import createCart, {model} from "../../examples/templates/playback.ts"
import {session} from "../../sdk/viewer.ts"

const stiffness="stiffnessNPerM", duration="durationMs", unknown="missing"
const step={advanceMs:10}, durationMs=100, samples=3, secondsPerMs=1e-3
const template=fileURLToPath(new URL("../../examples/templates/playback.ts",import.meta.url))
const cli=fileURLToPath(new URL("../../sdk/agent.ts",import.meta.url))
const singleWorker=["--model",template,"--jobs","1"], newline="\n", encoding="utf8"
const velocity={field:"velocity",label:"Velocity",unit:"m/s",digits:3} as const
const travel={field:"mm",label:"Travel",digits:2} as const
const panelTitle="Cart motion", width="width", duplicateTitle="Second panel", emptyTitle=" "
const invalidTool="rewind", modeKey="runMode", widthMM=12
const inputControls=b.inputs({runMode,width:b.mm(widthMM)})
const tools=[PlaybackControl.Peak,PlaybackControl.Spectrum] as const
const cartPanel={title:panelTitle,inputs:[width],readouts:[velocity]} as const
const {Left,Right,Sidebar}=PanelPlacement
const {Gas,Motion,Stress}=PlaybackWidget
const supplyInput="supplyBarAbs"
const motionPanel={title:panelTitle,placement:Left,widget:Motion} as const
type Layout=PlaybackUIFor<typeof inputControls>

test("custom playback is lazy and keeps reactive settings, both providers and their return types",async()=>{
  let mode:number=runModes.live, started=0, baked=0
  const controls=b.inputs({runMode,width:b.mm(12)})
  const design={controls,get settings(){return {runMode:mode}}}
  const frame={ms:0,peakN:0}
  const live=()=>({frames:[frame].values(),started:++started})
  const bake=async (scale=1)=>({samples:[frame],playbackScale:scale,baked:++baked})
  const engine=definePlayback(design,{live,bake,liveGeometryControls:["width"]})
  assert.equal(engine,design)
  assert.equal(started+baked,0)
  assert.equal(engine.studyKind,StudyKind.Dynamic)
  assert.deepEqual(engine.liveControls,engine.liveGeometryControls)
  assert.equal(engine.live()!.started,1)
  mode=runModes.baked
  assert.equal(engine.live(),undefined)
  assert.equal(started,1)
  assert.equal(baked,0)
  assert.equal((await engine.recording(2)).playbackScale,2)
  mode=runModes.live
  assert.equal(engine.live()!.started,2)
  assert.equal((await engine.recording()).baked,2)
  assert.throws(()=>definePlayback(design,{live,bake,bakeControls:["width"],liveGeometryControls:["width"]}),RangeError)
  // The runtime checks also protect plain JavaScript model authors.
  // @ts-expect-error Unknown control names are rejected by the type checker.
  assert.throws(()=>definePlayback(design,{live,bake,pinnedControls:[unknown]}),RangeError)
  if (false) {
    // @ts-expect-error Provider registration requires a runMode input.
    definePlayback({controls:{},settings:{}},{live,bake})
    // @ts-expect-error Changing mode is never a live parameter edit.
    definePlayback(design,{live,bake,liveControls:["runMode"]})
    // @ts-expect-error A live provider returns a frame iterator.
    definePlayback(design,{live:bake,bake})
    // @ts-expect-error A recording must contain timed samples.
    definePlayback(design,{live,bake:()=>({samples:[{peakN:2}]})})
    // @ts-expect-error Vector arrays cannot be formatted as a number.
    definePlayback(design,{live,bake,readouts:[{...velocity,field:"vectors"}]})
    // @ts-expect-error A phase label is text, outside the numeric metric list.
    definePlayback(design,{live,bake,readouts:[{...velocity,field:"phaseLabel"}]})
    // @ts-expect-error Decimal precision is bounded.
    definePlayback(design,{live,bake,readouts:[{...velocity,digits:7}]})
  }
})

test("the playback template seeks, branches and bakes through the native viewer worker protocol",async()=>{
  const engine=createCart(), update=session(engine)
  const scene=await update({autoStudy:true})
  assert.ok("motion" in scene && scene.motion && "live" in scene.motion && scene.motion.live)
  assert.deepEqual(scene.motion.readouts,engine.readouts)
  assert.deepEqual(scene.playbackUI,engine.playbackUI)
  assert.deepEqual(scene.playbackUI.panels?.[0].inputs,[stiffness])
  assert.deepEqual(scene.playbackUI.panels?.[0].readouts?.map(entry=>entry.field),[travel.field,velocity.field])
  assert.equal(scene.motion.samples.length,1)
  assert.equal(scene.controls.find(c=>c.key===stiffness)?.live,true)
  assert.equal(scene.controls.find(c=>c.key===duration)?.bake,true)
  const first=await update(step), next=await update(step)
  assert.ok("sample" in first && first.checkpoint && "sample" in next)
  const resumeFrom=first.checkpoint.id
  await update({resumeFrom})
  const replay=await update(step)
  assert.ok("sample" in replay)
  assert.deepEqual(replay.sample,next.sample)
  await update({resumeFrom,values:{[stiffness]:engine.controls.stiffnessNPerM.max}})
  const branch=await update(step)
  assert.ok("sample" in branch)
  assert.equal(branch.sample.ms,next.sample.ms)
  assert.ok(branch.sample.mm<next.sample.mm)
  const baked=await update({solved:true,values:{runMode:runModes.baked,durationMs}})
  assert.ok("motion" in baked && baked.motion && "live" in baked.motion && !baked.motion.live)
  assert.deepEqual(baked.motion.readouts,scene.motion.readouts)
  assert.deepEqual(baked.playbackUI,scene.playbackUI)
  assert.equal(baked.motion.samples.at(-1)!.ms,durationMs)
  await assert.rejects(update(step),RangeError)
  const reset=await update({solved:true,values:{runMode:runModes.live}})
  assert.ok("motion" in reset && reset.motion && "live" in reset.motion && reset.motion.live)
  const live=await update(step)
  assert.ok("sample" in live)
  assert.deepEqual(live.sample,baked.motion.samples.find(sample=>sample.ms===live.sample.ms))
})

test("panel controls refer to model inputs, protect the transport and snapshot the declaration",()=>{
  const inputNames:typeof width[]=[width]
  const selectors:PlaybackControl[]=[...tools]
  const engine=createEngine({controls:inputControls,model,playbackUI:{
    controls:selectors,panels:[{...cartPanel,inputs:inputNames}],
  }})
  inputNames.pop()
  selectors.pop()
  assert.deepEqual(engine.playbackUI,{controls:tools,panels:[cartPanel]})
  assert.ok(Object.isFrozen(engine.playbackUI?.panels?.[0].readouts))
  const badUI=[
    {controls:[invalidTool]}, {controls:[...tools,...tools]}, {controls:null}, {panels:{}},
    {panels:[{title:emptyTitle,inputs:[width]}]}, {panels:[{title:panelTitle}]},
    {panels:[cartPanel,{title:duplicateTitle,inputs:[width]}]}, {panels:[{...cartPanel,inputs:[width,width]}]},
    {panels:[{...cartPanel,readouts:[{...velocity,scale:NaN}]}]}, {panels:[{...cartPanel,readouts:null}]},
  ]
  for (const playbackUI of badUI)
    assert.throws(()=>createEngine({controls:inputControls,model,playbackUI:playbackUI as Layout}))
  // @ts-expect-error Only declared input keys can be assigned to a panel.
  assert.throws(()=>createEngine({controls:inputControls,model,playbackUI:{panels:[{...cartPanel,inputs:[unknown]}]}}),RangeError)
  const samples=[{ms:0,peakN:0}]
  const providers={live:()=>({frames:samples.values()}),bake:()=>({samples})}
  // @ts-expect-error The host owns run mode even though it is a model input.
  assert.throws(()=>definePlayback(engine,{...providers,playbackUI:{panels:[{...cartPanel,inputs:[modeKey]}]}}),RangeError)
  // @ts-expect-error Core transport buttons are not optional tools.
  assert.throws(()=>definePlayback(engine,{...providers,playbackUI:{controls:[invalidTool]}}),RangeError)
  const originalUI=engine.playbackUI
  assert.equal(definePlayback(engine,providers).playbackUI,originalUI)
})

test("panel-only metrics and UI edits can change or clear without replacing the stream",async()=>{
  function cart(playbackUI?:Layout) {
    const samples=[0,1,2].map(ms=>({ms,velocity:ms,peakN:ms}))
    const design=createEngine({controls:inputControls,model})
    return definePlayback(design,{live:()=>({frames:samples.values()}),bake:()=>({samples}),playbackUI})
  }
  const update=session(cart({panels:[cartPanel]}))
  const scene=await update({autoStudy:true})
  assert.ok("motion" in scene && scene.motion && "live" in scene.motion)
  assert.deepEqual(scene.playbackUI,{panels:[cartPanel]})
  const first=await update({advanceMs:0})
  assert.ok("sample" in first && first.sample.ms===1 && !("playbackUI" in first))
  const malformed={...cart(),playbackUI:{controls:[invalidTool]} as unknown as Layout}
  await assert.rejects(update.preview(malformed),RangeError)
  const moved=[{...cartPanel,placement:Right},{title:duplicateTitle,placement:Left,readouts:[travel]}]
  const preview=await update.preview(cart({panels:moved}))
  assert.deepEqual(preview.playbackUI.panels,moved)
  assert.equal(preview.motion,undefined)
  const transportOnly=await update.preview(cart({controls:[]}))
  assert.deepEqual(transportOnly.playbackUI,{controls:[]})
  assert.equal(transportOnly.motion,undefined)
  const cleared=await update.preview(cart())
  assert.deepEqual(cleared.playbackUI,{})
  assert.equal(cleared.motion,undefined)
  const second=await update({advanceMs:0})
  assert.ok("sample" in second && second.sample.ms===2)
  const onlyPanel=cart({panels:[cartPanel]})
  const sample={ms:0,velocity:widthMM}
  const standalone=session({...onlyPanel,live:()=>({frames:[sample].values()})})
  await standalone({autoStudy:true})
  sample.velocity=Infinity
  await assert.rejects(standalone({autoStudy:true}))
})

test("each mechanism widget needs a unique, explicit side assignment and can also bind inputs and readouts",()=>{
  const panels=[{...cartPanel,...motionPanel},{title:duplicateTitle,placement:Sidebar,readouts:[travel]}]
  const saved=createEngine({controls:inputControls,model,playbackUI:{panels}}).playbackUI?.panels
  assert.deepEqual(saved,panels)
  assert.ok(Object.isFrozen(saved) && Object.isFrozen(saved?.[0]))
  const invalid=[
    [{...motionPanel,title:emptyTitle}], [{...motionPanel,placement:undefined}],
    [{...motionPanel,placement:Sidebar}], [motionPanel,{...motionPanel,title:duplicateTitle,placement:Right}],
    [{...cartPanel,placement:Left},{...cartPanel,title:duplicateTitle,placement:Right}],
  ]
  for (const panels of invalid)
    assert.throws(()=>createEngine({controls:inputControls,model,playbackUI:{panels}}),RangeError)
  // @ts-expect-error Placement keys are limited to the supported locations.
  assert.throws(()=>createEngine({controls:inputControls,model,playbackUI:{panels:[{...cartPanel,placement:unknown}]}}),RangeError)
  // @ts-expect-error Built-in widgets are distinct from transport controls.
  assert.throws(()=>createEngine({controls:inputControls,model,playbackUI:{panels:[{...motionPanel,widget:invalidTool}]}}),RangeError)
})

test("the QEV scene puts its gas widget on the left, motion, stress and the regulator on the right",async()=>{
  const valve=createQev()
  const update=session(valve)
  const scene=await update({autoStudy:true})
  assert.ok("mechanism" in scene && scene.mechanism)
  const panels=scene.playbackUI.panels
  assert.ok(panels)
  assert.deepEqual(panels.map(p=>[p.placement,p.widget ?? p.inputs]),[
    [Left,Gas],[Right,Motion],[Right,Stress],[Right,[supplyInput]],
  ])
  assert.deepEqual(panels,valve.playbackUI?.panels)
  const moved=panels.map(p=>({...p,placement:p.placement===Left ? Right : Left}))
  const next=await update.preview({...createQev(),playbackUI:{...scene.playbackUI,panels:moved}})
  assert.deepEqual(next.playbackUI.panels,moved)
  assert.equal(next.motion,undefined)
})

test("native mechanisms publish the same tool list and accept UI-only hot previews",async()=>{
  const update=session(createLever())
  const scene=await update({autoStudy:true})
  assert.ok("mechanism" in scene && scene.mechanism)
  assert.ok(scene.playbackUI.controls?.includes(PlaybackControl.Capture))
  const next=await update.preview({...createLever(),playbackUI:{controls:[]}})
  assert.deepEqual(next.playbackUI,{controls:[]})
  assert.equal(next.motion,undefined)
})

test("custom numeric readouts work without a pressure or force and can change without rewinding",async()=>{
  function cart(readouts:readonly StudyReadout[],speed=1) {
    const samples=[0,1,2].map(ms=>({ms,velocity:speed,mm:speed*ms}))
    const design=createEngine({controls:b.inputs({runMode}),model})
    return definePlayback(design,{live:()=>({frames:samples.values()}),bake:()=>({samples}),readouts})
  }
  const update=session(cart([velocity]))
  const scene=await update({autoStudy:true})
  assert.ok("motion" in scene && scene.motion && "live" in scene.motion)
  assert.deepEqual(scene.motion.readouts,[velocity])
  const first=await update({advanceMs:0})
  assert.ok("sample" in first && first.sample.ms===1)
  const preview=await update.preview(cart([travel]))
  assert.deepEqual(preview.readouts,[travel])
  assert.equal(preview.motion,undefined)
  const second=await update({advanceMs:0})
  assert.ok("sample" in second && second.sample.ms===2)
  const baked=await update({solved:true,values:{runMode:runModes.baked}})
  assert.ok("motion" in baked && baked.motion && "live" in baked.motion && !baked.motion.live)
  assert.deepEqual(baked.motion.readouts,[travel])
  for (const patch of [{scale:Infinity},{field:"vectors"},{label:" "},{unit:0},{digits:0.5}]) {
    assert.throws(()=>cart([{...velocity,...patch} as StudyReadout]),RangeError)
  }
  await assert.rejects(session(cart([velocity],NaN))({autoStudy:true}))
  await assert.rejects(session(cart([]))({autoStudy:true}))
})

test("the same template exposes a bounded trace to the agent worker",()=>{
  const request={id:1,op:"trace",maxSamples:samples,values:{durationMs}}
  const output=execFileSync(process.execPath,[cli,...singleWorker],{input:JSON.stringify(request)+newline,encoding})
  const result=JSON.parse(output)
  assert.ok(result.ok,result.error)
  assert.equal(result.result.samples.length,samples)
  assert.equal(result.result.duration,durationMs*secondsPerMs)
  assert.equal(result.result.samples.at(-1).time,result.result.duration)
})
