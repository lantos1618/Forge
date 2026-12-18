import { exhaustSound, exhaustStream } from "../src/ExhaustSound.ts"
import { b, u, runMode, runModes, maximumSpeed, Mate, createEngine, type Infer, type RigidPose, type Vec3 } from "../src/index.ts"
import { direction } from "../src/CoilMesh.ts"
import { CYCLE_DEG, RAD_PER_RPM, loadReferenceRpm, engineCycle, engineSteps, linkage, valveAt, standardValve, exhaustStartDeg, type EngineSpec } from "../src/EngineCycle.ts"

// Crank centre at the origin, cylinder along +Z, shaft along Y.
// All CAD dimensions are in mm. The front of the cylinder is sectioned.
const defaultCycles=8, maxCycles=32, milli=1e-3, defaultLoad=800, maximumLoad=1500, pascalPerBar=1e5, speedScale=8, pressureScale=4e6
const sparkOptions=["Off","On"], sparkOn=1
const noiseOptions=["Off","Estimated"], estimated=1
export const controls = b.inputs({
  runMode, cycles:b.count(defaultCycles,1,maxCycles),
  crankAngleDeg:b.count(405,0,CYCLE_DEG),
  initialRpm:b.count(loadReferenceRpm,2400,5000),
  loadMilliNm:b.count(defaultLoad,0,maximumLoad),
  spark:b.choice(sparkOptions,sparkOn),
  jetNoise:b.choice(noiseOptions,estimated),
  heatJ:b.count(24,0,36),
  advanceDeg:b.count(16,0,30),
  bore:b.mm(30).range(28,32),
  stroke:b.mm(28).range(24,32),
  clearance:b.mm(4).range(3.5,5),
})
type Settings = Infer<typeof controls>
const rodLength=58, crownHeight=9, skirtDepth=5, bossHeight=5.5
const liner=3, skirtWall=2, pistonClearance=0.18, ringDepth=0.8, fins=5, finThickness=1.4
const plateWidth=104, plateLength=70, plateY=11, footZ=-46, plateDepth=6
const hole=2.5, inset=6, corner=5, supportWidth=32, supportDepth=7, supportBack=17
const shaftRadius=5, shaftLength=38, shaftEnd=41, rimRadius=40, rimThickness=16
const webRadius=34, webThickness=8, wheelY=31
const webHalfWidth=5, cheekRadius=7, cheekDepth=5, balanceRadius=11, balanceDrop=7
const crankPin=3.6, wristPin=2.4, pinEnd=3, retainerDepth=1, flange=0.6
const rodWidth=5.4, bigEnd=6.2, smallEnd=4.5, rodThickness=5.4, bearingWall=1
const runningFit=0.06, cheekGap=0.3, side=rodThickness/2+cheekGap
const portRadius=standardValve.portRadiusM/milli, stemRadius=standardValve.stemRadiusM/milli
const headDepth=5, portX=8, stemLength=14
const headRadius=4.4, seatDepth=0.8, capRadius=2.8, capDepth=1.6
const plugRadius=2.8, plugHeight=10, electrodeProjection=1.1, electrodeRadius=0.75
const terminalHeight=2
const origin:Vec3=[0,0,0], identity:RigidPose={translation:origin,rotation:[1,0,0,0]}
const quarterTurn=Math.PI/2, xyz=3, liveScale=1, recordedScale=0.05
const aluminium=b.material({
  density:u.kgPerM3(2700),youngsModulus:u.GPa(69),poissonsRatio:0.33,
  yieldStrength:u.MPa(276),friction:0.12,restitution:0.1,color:"#9CB3C6",
})
const steel=b.material({
  density:u.kgPerM3(7850),youngsModulus:u.GPa(200),poissonsRatio:0.3,
  yieldStrength:u.MPa(250),friction:0.12,restitution:0.1,color:"#40566F",
})
const blue=b.material({...steel,color:"#2078CA"})
const bright=b.material({...steel,color:"#D7E3EB"})
const gold=b.material({...steel,color:"#EDAD49"})
const inlet=b.material({...steel,color:"#159C95"})
const outlet=b.material({...steel,color:"#D45D45"})
const pistonMetal=b.material({...aluminium,color:"#E88A3A"})
const ceramic=b.material({
  density:u.kgPerM3(3800),youngsModulus:u.GPa(340),poissonsRatio:0.23,
  yieldStrength:u.MPa(300),friction:0.2,restitution:0.1,color:"#F3EFE7",
})

function valve(material:typeof steel) {
  const head=b.circle(headRadius).extrude(seatDepth).material(material).on(-seatDepth)
  const stem=b.circle(stemRadius).extrude(stemLength).material(bright)
  const cap=b.circle(capRadius).extrude(capDepth).material(material).on(stemLength)
  return b.assembly({head,stem,cap})
}

// Manufacture each group on its own XY sketch plane. The rigid mounts
// in motionAt() orient the transverse extrusions and place every component.
export function model({bore,stroke,clearance:gap}:Settings) {
  const radius=bore/2, throwRadius=stroke/2
  const bottom=rodLength-throwRadius-skirtDepth
  const deck=rodLength+throwRadius+crownHeight+gap
  const holes=b.circle(hole).grid(2,2,plateWidth-2*inset,plateLength-2*inset)
  const base=b.rect(plateWidth,plateLength).round(corner).cut(holes).extrude(plateDepth)
    .material(steel).at(0,plateY,footZ-plateDepth)
  const outer=radius+liner
  const jacket=(r:number)=>b.circle(r).cut(b.circle(radius))
    .intersect(b.rect(2*r+liner,r+liner).at(0,(r+liner)/2))
  const barrel=jacket(outer).extrude(deck-bottom).material(aluminium).on(bottom)
  const cooling=Array.from({length:fins},(_,i)=>{
    const ring=jacket(outer+liner).cut(b.circle(outer))
    return ring.extrude(finThickness).material(blue).on(deck-(i+1)*liner)
  })
  const ports=b.circle(portRadius).grid(2,1,2*portX,0)
  const head=b.circle(outer+liner).cut(ports).cut(b.circle(plugRadius))
    .extrude(headDepth).material(steel).on(deck)
  const insulator=b.circle(plugRadius).cut(b.circle(electrodeRadius))
    .extrude(plugHeight).material(ceramic).on(deck)
  const terminal=b.circle(stemRadius).extrude(terminalHeight).material(gold).on(insulator.top)
  const electrode=b.circle(electrodeRadius).extrude(plugHeight+electrodeProjection)
    .material(bright).on(deck-electrodeProjection)
  const plug=b.assembly({insulator,terminal,electrode})
  const frame=b.assembly({base,barrel,cooling:b.assembly(Object.fromEntries(cooling.map((fin,i)=>[`fin ${i+1}`,fin]))),head,plug})
  const support=b.rect(supportWidth,bottom-footZ).at(0,(bottom+footZ)/2)
    .cut(b.circle(shaftRadius+runningFit)).extrude(supportDepth).material(aluminium).on(-supportBack)

  const axle=b.circle(shaftRadius).extrude(shaftLength).material(bright).on(-shaftEnd)
  const rim=b.circle(rimRadius).cut(b.circle(webRadius)).extrude(rimThickness)
    .material(steel).on(-wheelY-rimThickness/2)
  const disc=b.circle(webRadius).cut(b.circle(shaftRadius)).extrude(webThickness)
    .material(blue).on(-wheelY-webThickness/2)
  const cheek=b.rect(2*webHalfWidth,throwRadius).at(0,throwRadius/2)
    .add(b.circle(cheekRadius)).add(b.circle(webHalfWidth).at(0,throwRadius))
    .add(b.circle(balanceRadius).at(0,-balanceDrop)).cut(b.circle(shaftRadius))
    .extrude(cheekDepth).material(blue).on(-side-cheekDepth)
  const pin=b.circle(crankPin).extrude(2*side).material(bright).at(0,throwRadius,-side)
  const retainer=b.circle(crankPin+flange).extrude(retainerDepth).material(gold).at(0,throwRadius,side)
  const crank=b.assembly({axle,disc,rim,cheek,pin,retainer})

  const lower=crankPin+bearingWall, upper=wristPin+bearingWall
  const beam=b.rect(rodWidth,rodLength).at(0,rodLength/2)
    .add(b.circle(bigEnd)).add(b.circle(smallEnd).at(0,rodLength))
    .cut(b.circle(lower)).cut(b.circle(upper).at(0,rodLength))
    .extrude(rodThickness).material(bright).on(-rodThickness/2)
  const largeBearing=b.circle(lower).cut(b.circle(crankPin+runningFit))
    .extrude(rodThickness).material(gold).on(-rodThickness/2)
  const smallBearing=b.circle(upper).cut(b.circle(wristPin+runningFit))
    .extrude(rodThickness).material(gold).at(0,rodLength,-rodThickness/2)
  const rod=b.assembly({beam,largeBearing,smallBearing})

  const pistonRadius=radius-pistonClearance
  const skirt=b.circle(pistonRadius).cut(b.circle(pistonRadius-skirtWall))
    .cut(b.rect(pistonRadius,2*bore)).extrude(bossHeight+skirtDepth)
    .material(pistonMetal).on(-skirtDepth)
  const land=b.circle(pistonRadius).extrude(crownHeight-bossHeight-2*ringDepth)
    .material(pistonMetal).on(bossHeight)
  const ring=b.circle(radius-runningFit).cut(b.circle(pistonRadius-skirtWall)).extrude(ringDepth).material(steel).on(land.top)
  const core=b.circle(pistonRadius-skirtWall).extrude(ringDepth).material(pistonMetal).on(land.top)
  const crown=b.circle(pistonRadius).extrude(ringDepth).material(aluminium).on(ring.top)
  const piston=b.assembly({skirt,land,ring,core,crown})
  const reach=pistonRadius-pinEnd
  const lug=b.circle(smallEnd).add(b.rect(2*smallEnd,bossHeight).at(0,bossHeight/2))
    .cut(b.circle(wristPin)).extrude(reach-side).material(pistonMetal)
  const gudgeon=b.circle(wristPin).extrude(2*reach).material(steel).on(-reach)
  const wrist=b.assembly({gudgeon,front:lug.on(side),rear:lug.on(-reach)})
  return b.assembly({frame,support,crank,rod,piston,wrist,intake:valve(inlet),exhaust:valve(outlet)})
    .resolve(parts=>Object.values(parts).map(body=>Mate.fix(body)))
}

type BodyName = keyof ReturnType<typeof model>["parts"]
type Placements = Record<BodyName,RigidPose>
type Rotation = RigidPose["rotation"]
function product([w,x,y,z]:Rotation,[a,b,c,d]:Rotation):Rotation {
  return [w*a-x*b-y*c-z*d,w*b+x*a+y*d-z*c,w*c-x*d+y*a+z*b,w*d+x*c-y*b+z*a]
}
function delta(to:RigidPose,from:RigidPose):RigidPose {
  const [w,x,y,z]=from.rotation
  const rotation=product(to.rotation,[w,-x,-y,-z])
  const [a,b,c]=direction(rotation,from.translation)
  return {rotation,translation:[to.translation[0]-a,to.translation[1]-b,to.translation[2]-c]}
}
function transverse(angle:number,translation:Vec3=origin):RigidPose {
  const tilt:Rotation=[Math.cos(quarterTurn/2),Math.sin(quarterTurn/2),0,0]
  return {rotation:product([Math.cos(angle/2),0,Math.sin(angle/2),0],tilt),translation}
}
function motionAt(spec:EngineSpec,deg:number,rpm=0) {
  const {theta,crankX,crankZ,rodAngle,wristZ,slope}=linkage(spec,deg)
  const omega=rpm*RAD_PER_RPM
  const deck=spec.rodM+spec.strokeM/2+u.mm(crownHeight)+spec.clearanceM
  const phase=deg%CYCLE_DEG
  function poppet(x:number,angle:number) {
    const cam=valveAt(spec,angle)
    const z=deck-cam.lift
    const vz=-cam.slope*omega
    const pose:RigidPose={translation:[u.mm(x),0,z],rotation:identity.rotation}
    return {pose,vector:[u.mm(x),-u.mm(capRadius+runningFit),z+u.mm(stemLength+capDepth/2),0,0,vz]}
  }
  const intake=poppet(-portX,phase), exhaust=poppet(portX,phase-exhaustStartDeg)
  const poses:Placements={
    frame:identity, support:transverse(0), crank:transverse(theta),
    rod:transverse(rodAngle,[crankX,0,crankZ]), wrist:transverse(0,[0,0,wristZ]),
    piston:{translation:[0,0,wristZ],rotation:identity.rotation},
    intake:intake.pose, exhaust:exhaust.pose,
  }
  // Sample on the open (-Y) face. Scalar piston speed is positive down,
  // while world +Z points towards the head.
  const wristVz=-slope*omega, pinVx=crankZ*omega, pinVz=-crankX*omega
  const front=spec.boreM/2-u.mm(pistonClearance)+u.mm(runningFit)
  const vectors=[
    0,-front,wristZ+u.mm(crownHeight-ringDepth/2), 0,0,wristVz,
    0,-front+u.mm(pinEnd),wristZ, 0,0,wristVz,
    crankX,-u.mm(side+retainerDepth+runningFit),crankZ, pinVx,0,pinVz,
    crankX/2,-u.mm(rodThickness/2+runningFit),(crankZ+wristZ)/2, pinVx/2,0,(pinVz+wristVz)/2,
    ...intake.vector,...exhaust.vector,
  ]
  return {poses,vectors}
}

// A steel flywheel built from concentric annuli. The small crank web and
// rotating journal inertia are omitted. Reciprocating mass comes from CAD.
function flywheelInertia() {
  const annulus=(a:number,b:number,depth:number)=>
    steel.density*Math.PI*u.mm(depth)*(u.mm(b)**4-u.mm(a)**4)/2
  return annulus(shaftRadius,webRadius,webThickness)+annulus(webRadius,rimRadius,rimThickness)
}

export default function createEngineStudy() {
  const design=createEngine({controls,model})
  function specification():EngineSpec {
    const {bore,stroke,clearance,initialRpm,spark,heatJ,advanceDeg}=design.settings
    const {piston,wrist,rod}=design.resolve().bodies
    return {boreM:u.mm(bore), strokeM:u.mm(stroke), clearanceM:u.mm(clearance), rodM:u.mm(rodLength),
      valve:standardValve,
      pistonKg:piston.mass+wrist.mass, rodKg:rod.mass, inertiaKgM2:flywheelInertia(),
      initialRpm,loadNm:design.settings.loadMilliNm*milli,sparkEnabled:spark===sparkOn,heatJ,advanceDeg}
  }
  function cycle() {return engineCycle(specification(),design.settings.crankAngleDeg)}
  function stream(cycles=Infinity) {
    const spec=specification(), startDeg=design.settings.crankAngleDeg
    const start=motionAt(spec,startDeg).poses
    const bodies=Object.keys(start) as BodyName[]
    const deck=spec.rodM+spec.strokeM/2+u.mm(crownHeight)+spec.clearanceM
    function* frames() {
      for (const state of engineSteps(spec,startDeg,cycles)) {
        const {angleDeg,pressureBar,mm,rpm}=state
        const {poses:current,vectors}=motionAt(spec,angleDeg,rpm)
        const height=spec.clearanceM+u.mm(mm)
        const gas=[deck-height,height,spec.boreM/2,pressureBar*pascalPerBar]
        yield {...state,gas,vectors,maxSpeed:maximumSpeed(vectors),
          poses:bodies.map(name=>delta(current[name],start[name]))}
      }
    }
    return {bodies,frames:frames()}
  }
  function live() {
    if (design.settings.runMode===runModes.live)
      return {...stream(),playbackScale:liveScale,speedScale,pressureScale,audio:exhaustStream(design.settings.jetNoise===estimated)}
  }
  function recording() {
    const {frames,...options}=stream(design.settings.cycles)
    const samples=Array.from(frames)
    const stalled=samples.length<design.settings.cycles*CYCLE_DEG+1
    return {...options,samples,playbackScale:recordedScale,stalled,audioWav:exhaustSound(samples,design.settings.jetNoise===estimated)}
  }
  function resolve() {
    const result=design.resolve()
    const transforms=motionAt(specification(),design.settings.crankAngleDeg).poses
    const bodies={...result.bodies}
    for (const name of Object.keys(transforms) as BodyName[]) {
      const {rotation,translation}=transforms[name]
      bodies[name]={mass:bodies[name].mass,rotation:Float64Array.from(rotation),translation:Float64Array.from(translation)}
    }
    return {...result,bodies}
  }
  function mesh() {
    const transforms=motionAt(specification(),design.settings.crankAngleDeg).poses
    const solids=design.mesh()
    for (const part of solids) {
      const {rotation,translation}=transforms[part.path[0] as BodyName]
      for (const buffer of [part.edges,part.triangles]) {
        for (let i=0;i<buffer.length;i+=xyz) {
          const [x,y,z]=direction(rotation,[buffer[i],buffer[i+1],buffer[i+2]])
          buffer[i]=x+translation[0]; buffer[i+1]=y+translation[1]; buffer[i+2]=z+translation[2]
        }
      }
    }
    return solids
  }
  return {
    controls, set:design.set, get settings(){return design.settings},
    get joints(){return design.joints}, get mechanism(){return design.mechanism},
    hasPhysics:design.hasPhysics,physics:design.physics,stress:design.stress,optimize:design.optimize,
    mesh,resolve,specification,cycle,recording,live,
  }
}
