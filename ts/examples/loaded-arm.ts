import { Analysis, BarLoad, Mate, aluminiumLabel, b, barSections, cantileverSample, cantileverSweep,
  createEngine, runMode, runModes, sheetAluminium, u, type Infer } from "../src/index.ts"

const ARM="arm", MISSING_ARM="Missing arm mesh"
const mountLength=26, mountMargin=9, mountCorner=3, mountRise=5
const holeRadius=2.4, washerRadius=5, washerHeight=1, capRadius=3.8, capHeight=3
const socketRadius=2, hexSides=6, circle=2*Math.PI

export const controls=b.inputs({
  runMode,
  loadN:b.count(380,0,600),
  section:b.choice(barSections),
  displacementScale:b.count(8,1,16),
  length:b.mm(96).range(80,112),
  width:b.mm(16).range(14,22),
  thickness:b.mm(12).range(9,14),
  resolution:b.count(48,28,56),
})
type Settings=Infer<typeof controls>

export const aluminium=b.material({
  density:u.kgPerM3(sheetAluminium.density), youngsModulus:u.Pa(sheetAluminium.youngsModulus),
  poissonsRatio:sheetAluminium.poissonsRatio, yieldStrength:u.Pa(sheetAluminium.yieldStress),
  friction:0.2, restitution:0.1, color:"#A7BDD0",
})
const mount=b.material({...aluminium,color:"#435B76"})
const steel=b.material({density:u.kgPerM3(7850),youngsModulus:u.GPa(200),poissonsRatio:0.3,
  yieldStrength:u.MPa(250),friction:0.2,restitution:0.1,color:"#BCCCDC"})

function fixture(width:number,thickness:number) {
  const x=-mountLength/2, pitch=width+mountMargin/2
  const height=thickness+2*mountRise
  const holes=b.circle(holeRadius).grid(1,2,0,pitch)
  const block=b.rect(mountLength,width+2*mountMargin).round(mountCorner).cut(holes)
    .extrude(height).material(mount).at(x,0,-height/2)
  function fastener(y:number) {
    const socket=b.poly(Array.from({length:hexSides},(_,i)=>{
      const theta=circle*i/hexSides
      return [socketRadius*Math.cos(theta),socketRadius*Math.sin(theta)] as const
    }))
    const shank=b.circle(holeRadius).extrude(height+washerHeight).material(steel).at(x,y,block.bottom)
    const washer=b.circle(washerRadius).cut(b.circle(holeRadius)).extrude(washerHeight)
      .material(aluminium).at(x,y,block.top)
    const cap=b.circle(capRadius).cut(socket).extrude(capHeight).material(steel).at(x,y,washer.top)
    return b.assembly({shank,washer,cap})
  }
  return b.assembly({block,front:fastener(-pitch/2),rear:fastener(pitch/2)})
}

export function model({length,width,thickness}:Settings) {
  const arm=b.rect(length,width).extrude(thickness).material(aluminium).at(length/2,0,-thickness/2)
  return b.assembly({fixture:fixture(width,thickness),arm})
    .resolve(p=>[Mate.fix(p.fixture),Mate.fix(p.arm)])
}

// The fixture locates the clamp in CAD. The loaded solid is the arm alone.
export const tip=b.stress(model,{
  analysis:Analysis.LinearStatic, loadCase:BarLoad.Cantilever, bar:p=>p.arm,
  force:s=>u.N(s.loadN), resolution:s=>s.resolution,
})

export default function createLoadedArm() {
  const design=createEngine({controls,model,stress:{tip}})
  async function equilibrium() {
    const {section,displacementScale}=design.settings
    const part=design.mesh().find(p=>p.path[0]===ARM)
    if (!part) throw new Error(MISSING_ARM)
    const {rotation}=design.resolve().bodies.arm
    const display={part,rotation,yieldStress:aluminium.yieldStrength,section,displacementScale}
    return {result:await design.stress.tip.solve(),display}
  }
  async function live() {
    if (design.settings.runMode!==runModes.live) return
    const {result,display}=await equilibrium()
    return {frames:[cantileverSample(result,display)].values()}
  }
  async function recording() {
    const {result,display}=await equilibrium()
    return cantileverSweep(result,display)
  }
  return Object.assign(design,{live,recording,materialLabel:aluminiumLabel})
}
