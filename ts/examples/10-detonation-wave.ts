import { b, u, Mate, createEngine, definePlayback, runMode, PanelPlacement, PlaybackWidget,
  PlaybackControl as Tool, composeStudy, createWaveBeam, waveSystem, waveClock, waveGrids, waveBackends,
  type BakeOptions, type Infer, type MeshPart } from "../src/index.ts"

const on=1, corrugated=1, flexible=1, rigid=2
export const controls=b.inputs({
  runMode,
  backend:b.choice(["Auto","CPU","Metal"]),
  axialCells:b.choice(waveGrids.map(String)),
  reaction:b.choice(["Off","On"],on),
  front:b.choice(["Planar","Corrugated"],corrugated),
  beam:b.choice(["Off","Flexible","Rigid"],flexible),
  beamX:b.mm(0).range(-48,52),
  beamY:b.mm(0).range(-20,20),
  beamWidth:b.mm(32).range(16,36),
  beamHeight:b.mm(56).range(40,64),
  thickness:b.mm(8).range(7,12),
  displayStride:b.count(1,1,25),
})
type Settings=Infer<typeof controls>

const beamReadouts=[
  {field:"loadN",label:"Net load",unit:"N",digits:2},
  {field:"mm",label:"Tip X shift",unit:"mm",digits:2},
  {field:"peakStress",label:"Peak stress",unit:"MPa",digits:2,scale:1e-6},
] as const
const playbackUI={
  controls:[Tool.Details],
  panels:[
    {title:"Wave setup",inputs:["backend","axialCells","front","reaction"]},
    {title:"Beam geometry",inputs:["beamX","beamY","beamWidth","beamHeight","thickness"]},
    {title:"Wave section",placement:PanelPlacement.Right,widget:PlaybackWidget.Slice},
    {title:"Immersed beam",placement:PanelPlacement.Right,inputs:["beam"],readouts:beamReadouts},
  ],
} as const
const readouts=[
  {field:"peakPressure",label:"Peak pressure",digits:3},
  {field:"meanReacted",label:"Mean reacted",unit:"%",scale:100,digits:1},
] as const

// The rails only mark the domain. The arm geometry supplies the moving gas boundary.
const span=80, length=4*span, edge=1.6
const box={lowerMM:[-length/2,-span/2,0],upperMM:[length/2,span/2,span]} as const
const rail=b.material({density:u.kgPerM3(2700),youngsModulus:u.GPa(69),poissonsRatio:0.33,
  yieldStrength:u.MPa(250),friction:0.2,restitution:0.1,color:"#435B76"})
const upright=b.material({...rail,color:"#5186AA"})
const polymer=b.material({...rail,density:u.kgPerM3(1100),youngsModulus:u.MPa(100),
  yieldStrength:u.MPa(6),color:"#E98D46"})
export function model({beam,beamX,beamY,beamWidth,beamHeight,thickness}:Settings) {
  const ring=b.rect(length+2*edge,span+2*edge).round(edge).cut(b.rect(length,span))
  const bottom=ring.extrude(edge).material(rail).on(-edge)
  const top=ring.extrude(edge).material(rail).on(span)
  const posts=b.rect(edge,edge).grid(2,2,length+edge,span+edge).extrude(span).material(upright).on(0)
  if (!beam) return b.assembly({bottom,top,posts}).resolve(p=>Object.values(p).map(Mate.fix))
  const clamp=b.rect(thickness+6,beamWidth+4).extrude(4).material(rail).at(beamX,beamY,-4)
  const arm=b.rect(thickness,beamWidth).extrude(beamHeight).material(polymer).at(beamX,beamY,0)
  return b.assembly({bottom,top,posts,clamp,arm}).resolve(p=>Object.values(p).map(Mate.fix))
}

export function immersedArm(parts:readonly MeshPart[], fixed=false) {
  const part=parts.find(p=>p.path[0]==="arm")
  if (!part) throw new Error("Enable the arm before coupling it to the wave")
  return createWaveBeam(part,polymer,box,{rigid:fixed})
}

export default function createDetonationWave() {
  const design=createEngine({controls,model})
  function study() {
    const {axialCells,front,reaction,backend,beam}=design.settings
    const wave=waveSystem({...box,nx:waveGrids[axialCells],corrugated:front===corrugated,
      reactive:reaction===on,backend:waveBackends[backend]})
    if (!beam) return composeStudy(waveClock,wave)
    return composeStudy(waveClock,wave,immersedArm(design.mesh(),beam===rigid))
  }
  const live=async()=>study().live()
  const bake=async(options?:BakeOptions)=>study().bake({displayStride:design.settings.displayStride,...options})
  return definePlayback(design,{live,bake,bakeControls:["displayStride"],readouts,playbackUI})
}
