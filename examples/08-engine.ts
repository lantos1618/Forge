import { exhaustSound, exhaustStream, probeSound, probeStream, type EngineAudio } from "../sdk/ExhaustSound.ts"
import { b, u, runMode, definePlayback, maximumSpeed, Mate, createEngine, PlaybackControl as Tool, type Infer, type LiveCheckpoint, type RigidPose, type Vec3 } from "../sdk/index.ts"
import { direction } from "../sdk/CoilMesh.ts"
import { CYCLE_DEG, RAD_PER_RPM, loadReferenceRpm, engineCycle, engineSteps, linkage, camAt, valveAt,
  standardValve, standardCamDeg, longestCamDeg, type EngineSpec, type EngineCheckpoint } from "../sdk/EngineCycle.ts"

const playbackUI={controls:[Tool.Details,Tool.Peak,Tool.Spark,Tool.Vectors,Tool.Pressure,Tool.Thermal,Tool.Audio,Tool.Spectrum]} as const

export interface EngineKeyframe {
  readonly atMs:number
  readonly throttlePct?:number
  readonly loadMilliNm?:number
}
export interface EngineBake {
  readonly cycles:number
  readonly playbackScale:number
  readonly displayStride:number
  readonly initialRpm:number
  readonly crankAngleDeg:number
  readonly throttlePct:number
  readonly loadMilliNm:number
  readonly keyframes:readonly EngineKeyframe[]
}

// Sidebar settings override these starting values. Bake-only steps take
// effect on the next crank interval and hold until the next change.
const fullThrottle=100
export const bakePlan:EngineBake={
  cycles:27, playbackScale:1, displayStride:1,
  initialRpm:loadReferenceRpm, crankAngleDeg:405,
  throttlePct:fullThrottle, loadMilliNm:800,
  keyframes:[
    // {atMs:250, throttlePct:45},
    // {atMs:650, throttlePct:100, loadMilliNm:1000},
  ],
}

// Crank centre at the origin, cylinder along +Z, shaft along Y.
// All CAD dimensions are in mm. The front of the cylinder is sectioned.
const maxCycles=108, milli=1e-3, maximumLoad=1500, pascalPerBar=1e5, speedScale=8, pressureScale=4e6
const sparkOptions=["Off","On"], sparkOn=1
const sparkLabel=" · Spark"
const readouts=[
  {field:"angleDeg",label:"Crank",unit:"°",digits:0},
  {field:"pressureBar",label:"Gas",unit:"bar abs",digits:2},
  {field:"temperatureK",label:"Temp",unit:"K",digits:0},
  {field:"rpm",label:"Shaft",unit:"rpm",digits:0},
  {field:"torqueNm",label:"Torque",unit:"N·m",digits:2},
  {field:"mm",label:"Piston",unit:"mm",digits:2},
  {field:"velocity",label:"Velocity",unit:"m/s",digits:2},
] as const
const maxLift=standardValve.liftM/milli, minLift=0.75
const driveControls=["throttlePct","loadMilliNm"] as const
const liveGeometryControls=["bore"] as const
const liveControls=[...driveControls,"heatJ","spark","advanceDeg"] as const
const badGrab="Expected a finite crank target in degrees or null to release"
const monitorOverhead=1024
interface SavedEngine {
  readonly solver:EngineCheckpoint
  readonly audio:EngineAudio
}
const bakeControls=["cycles"] as const
const initialControls=[...bakeControls,...driveControls,"initialRpm","crankAngleDeg"] as const
const badInput="Invalid engine bake setting · "
const badPlayback="Expected positive playbackScale and a positive integer displayStride"
const badKeyframe="Expected increasing nonnegative atMs values with a throttle or load change"
const pinnedControls=["camLift","camDurationDeg","exhaust"] as const
const exhaustOptions=["Pulse","Estimated","3D air"], estimated=1, resolved=2
// Match STEP_DEG in EngineCycle.ts and the symmetry-reduced port domain
// in cad/exhaust.hpp. The cylinder itself always has one thermodynamic state.
const airStudy={analysis:"0D cylinder · 3D exhaust",resolution:"1° steps · 9 × 9 × 8 exhaust"}
const exhaustGrid={headLayers:2,probeX:2,probeZ:4,cellCentre:0.5} as const
const orificeStudy={analysis:"0D cylinder · orifice exhaust",resolution:"1° steps · 1 bar outlet"}
export const controls = b.inputs({
  runMode,
  throttlePct:b.count(bakePlan.throttlePct,0,fullThrottle),
  loadMilliNm:b.count(bakePlan.loadMilliNm,0,maximumLoad),
  camLift:b.mm(maxLift).range(minLift,maxLift),
  camDurationDeg:b.count(standardCamDeg,standardCamDeg,longestCamDeg),
  cycles:b.count(bakePlan.cycles,1,maxCycles),
  crankAngleDeg:b.count(bakePlan.crankAngleDeg,0,CYCLE_DEG),
  initialRpm:b.count(bakePlan.initialRpm,2400,5000),
  spark:b.choice(sparkOptions,sparkOn),
  exhaust:b.choice(exhaustOptions,resolved),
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
const camBase=4.1, camWidth=2.8, camSegments=180, camReduction=2
const camShaft=1.5, camBack=4, bearingDepth=3, bearingRadius=3, camMarkRadius=0.65
const rollerRadius=1.1, rollerWidth=3.2, followerRise=1.5, forkWall=0.5, forkWidth=1.4
const rollerHeight=stemLength+capDepth+followerRise
const camHeight=rollerHeight+rollerRadius+camBase
const plugRadius=2.8, plugHeight=10, electrodeProjection=1.1, electrodeRadius=0.75
const terminalHeight=2
const origin:Vec3=[0,0,0], identity:RigidPose={translation:origin,rotation:[1,0,0,0]}
const crankHandle={bodies:["crank"],center:origin,axis:[0,1,0]} as const
const quarterTurn=Math.PI/2, xyz=3, liveScale=1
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

// The roller centre describes the pitch curve in the rotating cam frame.
// Offset along the curve normal so the face touches the roller at each lift.
function camshaft(material:typeof steel,liftMm:number,duration:number) {
  const contour=Array.from({length:camSegments},(_,i)=>{
    const phi=2*Math.PI*i/camSegments
    const {lift,slope}=camAt(liftMm,duration,CYCLE_DEG*i/camSegments)
    const radius=camBase+rollerRadius+lift, dr=slope*camReduction
    const offset=rollerRadius/Math.hypot(radius,dr)
    const radial=radius*(1-offset), tangent=offset*dr
    return [radial*Math.sin(phi)+tangent*Math.cos(phi),
            -radial*Math.cos(phi)+tangent*Math.sin(phi)] as const
  })
  const shaft=b.circle(camShaft)
  const lobe=b.poly(contour).cut(shaft).extrude(camWidth).material(material).on(-camWidth/2)
  const depth=camBack+bearingDepth
  const axle=shaft.extrude(depth+camWidth/2).material(steel).on(-depth)
  const nose=duration*Math.PI/CYCLE_DEG
  const mark=b.circle(camMarkRadius).at(camBase*Math.sin(nose),-camBase*Math.cos(nose))
    .extrude(flange).material(gold).on(camWidth/2)
  return b.assembly({lobe,axle,mark})
}

function follower() {
  const roller=b.circle(rollerRadius).extrude(rollerWidth).material(bright).on(-rollerWidth/2)
  const fork=b.rect(forkWidth,followerRise).at(0,-followerRise/2)
    .add(b.circle(forkWidth/2)).extrude(forkWall).material(steel)
  return b.assembly({roller,front:fork.on(rollerWidth/2),rear:fork.on(-rollerWidth/2-forkWall)})
}

function camBearings() {
  const rise=camHeight-headDepth
  return b.rect(2*bearingRadius,rise).at(0,-rise/2).add(b.circle(bearingRadius))
    .cut(b.circle(camShaft+runningFit)).grid(2,1,2*portX,0)
    .extrude(bearingDepth).material(steel).on(-camBack-bearingDepth)
}

// Manufacture each group on its own XY sketch plane. The rigid mounts
// in motionAt() orient the transverse extrusions and place every component.
export function model({bore,stroke,clearance:gap,camLift,camDurationDeg}:Settings) {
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
  return b.assembly({frame,support,crank,rod,piston,wrist,intake:valve(inlet),exhaust:valve(outlet),
    intakeCam:camshaft(inlet,camLift,camDurationDeg),exhaustCam:camshaft(outlet,camLift,camDurationDeg),
    intakeFollower:follower(),exhaustFollower:follower(),camBearings:camBearings()})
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
  const phase=((deg%CYCLE_DEG)+CYCLE_DEG)%CYCLE_DEG
  const exhaustOpen=CYCLE_DEG-(spec.camDurationDeg ?? standardCamDeg)
  const axleZ=deck+u.mm(camHeight)
  function poppet(x:number,angle:number) {
    const cam=valveAt(spec,angle)
    const z=deck-cam.lift
    const vz=-cam.slope*omega
    const pose:RigidPose={translation:[u.mm(x),0,z],rotation:identity.rotation}
    const shaft=transverse(2*Math.PI*angle/CYCLE_DEG,[u.mm(x),0,axleZ])
    const tappet=transverse(0,[u.mm(x),0,z+u.mm(rollerHeight)])
    return {pose,shaft,tappet,vector:[u.mm(x),-u.mm(capRadius+runningFit),z+u.mm(stemLength+capDepth/2),0,0,vz]}
  }
  const intake=poppet(-portX,phase), exhaust=poppet(portX,phase-exhaustOpen)
  const poses:Placements={
    frame:identity, support:transverse(0), crank:transverse(theta),
    rod:transverse(rodAngle,[crankX,0,crankZ]), wrist:transverse(0,[0,0,wristZ]),
    piston:{translation:[0,0,wristZ],rotation:identity.rotation},
    intake:intake.pose, exhaust:exhaust.pose,
    intakeCam:intake.shaft, exhaustCam:exhaust.shaft,
    intakeFollower:intake.tappet, exhaustFollower:exhaust.tappet,
    camBearings:transverse(0,[0,0,axleZ]),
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

function validateBake(plan:EngineBake) {
  function check(name:typeof initialControls[number],value:number) {
    const {min,max}=controls[name]
    if (!Number.isSafeInteger(value) || value<min || value>max) throw new RangeError(badInput+name)
  }
  for (const name of initialControls) check(name,plan[name])
  if (!Number.isFinite(plan.playbackScale) || plan.playbackScale<=0 ||
      !Number.isSafeInteger(plan.displayStride) || plan.displayStride<1) throw new RangeError(badPlayback)
  let previous=-Infinity
  for (const step of plan.keyframes) {
    if (!Number.isFinite(step.atMs) || step.atMs<0 || step.atMs<=previous ||
        (step.throttlePct===undefined && step.loadMilliNm===undefined)) throw new RangeError(badKeyframe)
    for (const name of driveControls) if (step[name]!==undefined) check(name,step[name])
    previous=step.atMs
  }
}

export default function createEngineStudy() {
  const design=createEngine({controls,model})
  const grip:{targetDeg:number|null;driveRpm?:number}={targetDeg:null}
  function grabCrank(targetDeg:number|null,driveRpm?:number) {
    if ((targetDeg!==null && !Number.isFinite(targetDeg)) ||
        (driveRpm!==undefined && (targetDeg===null || !Number.isFinite(driveRpm)))) throw new RangeError(badGrab)
    grip.targetDeg=targetDeg
    grip.driveRpm=driveRpm
  }
  function specification():EngineSpec {
    const {bore,stroke,clearance,initialRpm,spark,heatJ,advanceDeg,throttlePct,camLift,camDurationDeg}=design.settings
    const {piston,wrist,rod}=design.resolve().bodies
    return {boreM:u.mm(bore), strokeM:u.mm(stroke), clearanceM:u.mm(clearance), rodM:u.mm(rodLength),
      throttle:throttlePct/fullThrottle,camDurationDeg,valve:{...standardValve,liftM:u.mm(camLift)},
      ...(design.settings.exhaust===resolved && {exhaustHeadM:u.mm(headDepth)}),
      pistonKg:piston.mass+wrist.mass, rodKg:rod.mass, inertiaKgM2:flywheelInertia(),
      initialRpm,loadNm:design.settings.loadMilliNm*milli,sparkEnabled:spark===sparkOn,heatJ,advanceDeg}
  }
  function cycle() {return engineCycle(specification(),design.settings.crankAngleDeg)}
  // The restore closure holds only the saved quantities and the live owner.
  // It never keeps an old generator or a chain of prior branches alive.
  function savedEngine(saved:SavedEngine):LiveCheckpoint {
    return {bytes:saved.solver.bytes+monitorOverhead,restore:()=>liveStream(saved)}
  }
  function stream(plan?:EngineBake,saved?:SavedEngine) {
    const snapshot=specification(), startDeg=plan?.crankAngleDeg ?? design.settings.crankAngleDeg
    const analysis=snapshot.exhaustHeadM===undefined ? orificeStudy : airStudy
    const drive=plan && {...plan}
    const spec={...snapshot,
      boreM:saved?.solver.state.bore ?? snapshot.boreM,
      initialRpm:plan?.initialRpm ?? snapshot.initialRpm,
      get throttle(){return (drive ?? design.settings).throttlePct/fullThrottle},
      get loadNm(){return (drive ?? design.settings).loadMilliNm*milli},
      get heatJ(){return plan ? snapshot.heatJ : design.settings.heatJ},
      get sparkEnabled(){return plan ? snapshot.sparkEnabled : design.settings.spark===sparkOn},
      get advanceDeg(){return plan ? snapshot.advanceDeg : design.settings.advanceDeg},
    } satisfies EngineSpec
    // Poses remain relative to the actual CAD mesh, even with a start-angle override.
    const start=motionAt(spec,design.settings.crankAngleDeg).poses
    const bodies=Object.keys(start) as BodyName[]
    const deck=spec.rodM+spec.strokeM/2+u.mm(crownHeight)+spec.clearanceM
    const {barrel,head}=design.resolve().parts.frame.parts
    // cad/air_solver.hpp places the first cell centre half a cell above
    // the inside face. The port's local +X and +Z match the CAD frame.
    const spacing=head.depth/exhaustGrid.headLayers
    const aboveHead=(exhaustGrid.probeZ+exhaustGrid.cellCentre-exhaustGrid.headLayers)*spacing
    const audioProbeM:Vec3|undefined=spec.exhaustHeadM===undefined ? undefined :
      [u.mm(portX+exhaustGrid.probeX*spacing),0,u.mm(head.top+aboveHead)]
    const housing=b.housing(barrel.mat!,{radiusMM:spec.boreM/(2*milli),thicknessMM:liner,
      lengthMM:barrel.depth,capMM:head.depth,capMaterial:head.mat})
    const solver=engineSteps(spec,startDeg,plan?.cycles,plan ? undefined : grip,saved?.solver)
    function* frames() {
      let cursor=0
      for (const state of solver) {
        while (drive && cursor<drive.keyframes.length && drive.keyframes[cursor].atMs<=state.ms) {
          const step=drive.keyframes[cursor++]
          for (const name of driveControls) if (step[name]!==undefined) drive[name]=step[name]
        }
        const {angleDeg,pressureBar,mm,rpm}=state
        const {poses:current,vectors}=motionAt(spec,angleDeg,rpm)
        const height=spec.clearanceM+u.mm(mm)
        const gas=[deck-height,height,spec.boreM/2,pressureBar*pascalPerBar]
        const phaseLabel=state.spark ? state.stroke+sparkLabel : state.stroke
        yield {...state,...analysis,phaseLabel,gas,vectors,maxSpeed:maximumSpeed(vectors),
          ...(drive && {inputs:{throttlePct:drive.throttlePct,loadMilliNm:drive.loadMilliNm}}),
          poses:bodies.map(name=>delta(current[name],start[name]))}
        // The pose reference does not depend on bore. Resolve fresh CAD
        // masses only when the cylinder and piston have actually changed.
        if (!plan && spec.boreM!==u.mm(design.settings.bore)) {
          const {boreM,pistonKg}=specification()
          spec.boreM=boreM
          spec.pistonKg=pistonKg
        }
      }
    }
    return {bodies,housing,frames:frames(),checkpoint:solver.checkpoint,...(audioProbeM && {audioProbeM})}
  }
  function liveStream(saved?:SavedEngine) {
    const {checkpoint,...simulation}=stream(undefined,saved)
    const audio=saved?.audio.fork() ?? (design.settings.exhaust===resolved
      ? probeStream() : exhaustStream(design.settings.exhaust===estimated))
    return {...simulation,playbackScale:liveScale,speedScale,pressureScale,audio,
      checkpoint:()=>savedEngine({solver:checkpoint(),audio:audio.fork()})}
  }
  function bake(overrides:Partial<EngineBake>={}) {
    const plan={...bakePlan,...design.settings,...overrides}
    validateBake(plan)
    const {frames,bodies,housing,audioProbeM}=stream(plan)
    const samples=Array.from(frames)
    const stalled=samples.length<plan.cycles*CYCLE_DEG+1
    const audioWav=design.settings.exhaust===resolved ? probeSound(samples) : exhaustSound(samples,design.settings.exhaust===estimated)
    return {bodies,samples,housing,playbackScale:plan.playbackScale,displayStride:plan.displayStride,
      pressureScale,speedScale,stalled,audioWav,...(audioProbeM && {audioProbeM})}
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
  return definePlayback({
    controls, crankHandle, grabCrank,
    set:design.set, get settings(){return design.settings},
    get joints(){return design.joints}, get mechanism(){return design.mechanism},
    hasPhysics:design.hasPhysics,physics:design.physics,stress:design.stress,optimize:design.optimize,
    mesh,resolve,specification,cycle,
  },{live:liveStream,bake,liveControls,liveGeometryControls,bakeControls,pinnedControls,readouts,playbackUI})
}
