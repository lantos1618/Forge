import { b, Mate, u, type Controls, type Infer, type Input, type Node3D, type Vec3 } from "./ModelBuilders.ts"
import { createEngine } from "./Engine.ts"
import { direction } from "./CoilMesh.ts"
import type { RigidPose } from "./Mechanism.ts"
import { CYCLE_DEG, RAD_PER_RPM, linkage, camAt, valveAt, standardCamDeg, longestCamDeg } from "./EngineCycle.ts"
import { cylinderPhaseDeg, bankTiltDeg, v8Valve, type V8Spec } from "./V8Cycle.ts"
import { flowGeometry, guideHeightMM, pipeBank, pipeMesh, tailDiameter } from "./V8Pipes.ts"

// Four shared throws along Y. All sketches are in millimetres. Place the
// sectioned block and every moving part with the same transforms used for
// exporting a pose. The engine solver takes SI dimensions and CAD masses.
const cylinders=[1,2,3,4,5,6,7,8] as const
const banks=[{name:"Right",ids:[1,3,5,7],outward:1},{name:"Left",ids:[2,4,6,8],outward:-1}] as const
const inlet="Intake", outlet="Exhaust", crank="Crankshaft", frame="Main bearings", bed="Bedplate"
const origin:Vec3=[0,0,0], shaftAxis:Vec3=[0,1,0], xyz=3, fullThrottle=100, sparkOn=1
const quarter=Math.PI/2, turn=2*Math.PI, camReduction=2, mmPerM=1000
const pitch=118, throws=cylinders.length/banks.length, blockLength=pitch*throws, span=blockLength-pitch
const rodLength=150, rodWidth=18, rodDepth=19, bigEnd=31, smallEnd=16
const pin=21, wrist=10, shell=2, bearingGap=0.08, cheekGap=1, pairOffset=(rodDepth+cheekGap)/2
const journal=25, cheekDepth=16, counterRadius=34, counterDrop=32, cheekRadius=28
const pinLength=2*pairOffset+rodDepth+2*cheekGap, throwWidth=pinLength+2*cheekDepth
const frontEnd=blockLength/2+42, backEnd=blockLength/2+48
const rim=150, rimWidth=32, web=123, webWidth=11, wheelY=blockLength/2+30
const windows=8, windowPitch=89, diagonalPitch=windowPitch/Math.SQRT2, windowRadius=16
const pulley=61, pulleyDepth=23, pulleyY=blockLength/2+16
const bolt=5, boltPitch=48, boltDepth=4, timingMark=5
const mainWidth=17, foot=rim+2, railX=89, railWidth=17, railDepth=17
const bedDepth=10, bedWidth=2*railX+2*railWidth, castingRadius=8
const innerRace=33, outerRace=42, bearerWall=9
const saddleInner=35, saddleOuter=52, reliefWidth=36, reliefHeight=73
const crown=30, skirtDrop=21, skirtWall=3, ringDepth=2.5, land=20, runningFit=0.22
const wristEnd=34, pinBossGap=rodDepth/2+cheekGap
const liner=4, flange=3, collar=5, headDepth=17, headWidth=114
const portX=24, portR=mmPerM*v8Valve.portRadiusM, stemR=mmPerM*v8Valve.stemRadiusM
const guideDepth=5, mountDepth=4, collarRadius=19, collarTop=headDepth+mountDepth
const poppetR=19, seatDepth=2, stemLength=86, retainerR=11, retainerDepth=3
const plug=4.5, plugHeight=17, electrode=2.7, terminalHeight=6
const camBase=16, camAxle=8, camEnd=13, camWidth=13, camSegments=144
const roller=5, rollerWidth=camWidth+2*cheekGap, forkRise=7, forkWidth=7, forkWall=2
const rollerHeight=stemLength+retainerDepth+forkRise, camHeight=rollerHeight+roller+camBase
const colors={alloy:"#A5B9C9",steel:"#405572",bright:"#DFE9ED",blue:"#206FB5",gold:"#E3AB52",
  intake:"#169E99",exhaust:"#D9583A",piston:"#EA8738",ceramic:"#F1EEE5",header:"#B27B54"}
const metal={friction:0.12,restitution:0.1}
const alloy=b.material({...metal,density:u.kgPerM3(2700),youngsModulus:u.GPa(69),
  poissonsRatio:0.33,yieldStrength:u.MPa(276),color:colors.alloy})
const steel=b.material({...metal,density:u.kgPerM3(7850),youngsModulus:u.GPa(200),
  poissonsRatio:0.3,yieldStrength:u.MPa(250),color:colors.steel})
const plated=(color:string)=>b.material({...steel,color})
const bright=plated(colors.bright), blue=plated(colors.blue), gold=plated(colors.gold)
const intake=plated(colors.intake), exhaust=plated(colors.exhaust)
const header=plated(colors.header)
const aluminium=b.material({...alloy,color:colors.piston})
const ceramic=b.material({density:u.kgPerM3(3800),youngsModulus:u.GPa(340),poissonsRatio:0.23,
  yieldStrength:u.MPa(300),friction:0.2,restitution:0.1,color:colors.ceramic})
const firstCylinder=cylinders[0]
const names=(n:number)=>({piston:`Piston ${n}`,rod:`Rod ${n}`,pin:`Wrist pin ${n}`,
  intake:`${inlet} ${n}`,exhaust:`${outlet} ${n}`,intakeRoller:`Intake roller ${n}`,exhaustRoller:`Exhaust roller ${n}`})
const bankNames=(name:string)=>({head:`${name} bank`,bearings:`${name} cam carriers`,
  intake:`${name} intake cam`,exhaust:`${name} exhaust cam`,pipes:`${name} exhaust`})
const indexName={throw:"Throw ",journal:"Main ",support:"Support ",lobe:"Lobe "}
export const geometryControls={
  bore:b.mm(95).range(90,100),stroke:b.mm(88).range(80,96),clearance:b.mm(10).range(8,14),
  camLift:b.mm(v8Valve.liftM*mmPerM).range(4,v8Valve.liftM*mmPerM),
  camDurationDeg:b.count(220,standardCamDeg,longestCamDeg),
  tailDiameter:b.mm(tailDiameter.initial).range(tailDiameter.min,tailDiameter.max),
}
export const crankHandle={bodies:[crank],axis:shaftAxis,center:origin}
type Bank=typeof banks[number]
type Settings=Infer<typeof geometryControls>
type RequiredControls=typeof geometryControls & Record<"initialRpm"|"throttlePct"|"loadNm"|"spark"|"heatJ"|"advanceDeg"|"crankAngleDeg",Input>
type Group=Record<string,Node3D>
type Rotation=RigidPose["rotation"]
type Placements=Record<string,RigidPose>
const throwY=(i:number)=>i*pitch-span/2
const mainY=(i:number)=>i*pitch-blockLength/2
const bankY=(bank:Bank)=>-bank.outward*pairOffset
const tilt=(bank:Bank)=>u.deg(bankTiltDeg(bank.ids[0]))
const skirtBottom=(stroke:number)=>rodLength-stroke/2-skirtDrop
type Deck=Pick<V8Spec,"strokeM"|"clearanceM">

function headers(spec:Deck,tailDiameterMM:number) {
  const deck=deckHeightM({...spec,rodM:u.mm(rodLength)})
  return banks.map(bank=>{
    const angle=tilt(bank),cos=Math.cos(angle),sin=Math.sin(angle)
    const axis:Vec3=[sin,0,cos],outward:Vec3=[bank.outward*cos,0,-bank.outward*sin]
    const inlets=bank.ids.map((_,i)=>{
      const center:Vec3=[axis[0]*deck+outward[0]*u.mm(portX),u.mm(throwY(i)+bankY(bank)),
        axis[2]*deck+outward[2]*u.mm(portX)]
      return {center,axis,radius:v8Valve.portRadiusM}
    })
    return pipeBank(bankNames(bank.name).pipes,bank.ids,inlets,outward,u.mm(tailDiameterMM/2))
  })
}

export function v8Pipes(spec:Deck,tailDiameterMM:number) {
  return flowGeometry(headers(spec,tailDiameterMM))
}

// +90° about X makes sketch Y point up (+Z), extrusion depth toward −Y.
function crankshaft(stroke:number) {
  const parts:Group={}
  for (const [i,n] of banks[0].ids.entries()) {
    const phase=u.deg(bankTiltDeg(n)+cylinderPhaseDeg(0,n))
    const x=Math.sin(phase), z=Math.cos(phase), radius=stroke/2
    const profile=b.circle(counterRadius).at(-counterDrop*x,-counterDrop*z)
      .add(b.circle(cheekRadius)).add(b.circle(cheekRadius).at(radius*x,radius*z))
    const cheek=profile.extrude(cheekDepth).material(blue)
    const journalPin=b.circle(pin).at(radius*x,radius*z).extrude(pinLength).material(bright)
    const y=throwY(i)
    parts[indexName.throw+(i+1)]=b.assembly({front:cheek.on(-y+pinLength/2),
      rear:cheek.on(-y-throwWidth/2),pin:journalPin.on(-y-pinLength/2)})
  }
  for (let i=0;i<=throws;i++) {
    const front=i ? throwY(i-1)+throwWidth/2 : -frontEnd
    const rear=i===throws ? backEnd : throwY(i)-throwWidth/2
    parts[indexName.journal+(i+1)]=b.circle(journal).extrude(rear-front).material(bright).on(-rear)
  }
  // Exact symmetry avoids near-coincident slices when exporting the disc.
  const hole=b.circle(windowRadius)
  const centre=b.circle(web).cut(b.circle(journal))
    .cut(hole.at(windowPitch,0).symX()).cut(hole.at(0,windowPitch).symY())
    .cut(hole.at(diagonalPitch,diagonalPitch).symXY())
  const disc=centre.extrude(webWidth).material(blue).on(-wheelY-webWidth/2)
  const ring=b.circle(rim).cut(b.circle(web)).extrude(rimWidth).material(steel).on(-wheelY-rimWidth/2)
  const damper=b.circle(pulley).cut(b.circle(journal)).extrude(pulleyDepth).material(steel).on(pulleyY)
  const fasteners=b.circle(bolt).grid(2,2,boltPitch,boltPitch).extrude(boltDepth).material(bright).on(damper.top)
  const pointer=b.rect(timingMark,pulley-journal).at(0,(pulley+journal)/2)
    .extrude(boltDepth).material(gold).on(damper.top)
  return b.assembly({...parts,flywheel:b.assembly({disc,ring}),damper,fasteners,pointer})
}

function bearings(stroke:number) {
  const parts:Group={}
  const seat=b.circle(innerRace).cut(b.circle(journal+bearingGap)).extrude(mainWidth).material(gold)
  // Each saddle ends flush with the underside of a tilted bank. Keep it
  // clear of the piston bores at the largest allowed bore diameter.
  const bottom=skirtBottom(stroke)
  const support=(x:number,z:number)=>[(x+z)/Math.SQRT2,(z-x)/Math.SQRT2] as const
  const saddles=b.poly([support(0,0),support(innerRace,0),support(saddleOuter,bottom),
    support(saddleInner,bottom)]).symX()
  const relief=b.rect(reliefWidth,reliefHeight).round(castingRadius).at(0,-(foot+outerRace)/2)
  const cap=b.circle(outerRace).add(b.rect(2*innerRace,foot).at(0,-foot/2))
    .add(saddles).cut(b.circle(innerRace)).cut(relief).extrude(mainWidth).material(alloy)
  for (let i=0;i<=throws;i++) {
    const front=-mainY(i)-mainWidth/2
    parts[indexName.support+(i+1)]=b.assembly({cap:cap.on(front),seat:seat.on(front)})
  }
  return b.assembly(parts)
}

function bedplate() {
  const pan=b.rect(bedWidth,blockLength+2*mainWidth).round(castingRadius)
    .cut(b.rect(2*innerRace,pitch-mainWidth).grid(1,throws,0,span))
    .extrude(bedDepth).material(steel).on(-foot-bedDepth)
  const rails=b.rect(railWidth,blockLength+mainWidth).grid(2,1,2*railX,0)
    .extrude(railDepth).material(blue).on(pan.top)
  return b.assembly({pan,rails})
}

function rod() {
  const bearing=(outer:number,inner:number)=>b.circle(outer).cut(b.circle(inner+bearingGap))
    .extrude(rodDepth).material(gold).on(-rodDepth/2)
  const beam=b.poly([[-rodWidth,0],[rodWidth,0],[rodWidth/2,rodLength],[-rodWidth/2,rodLength]])
    .add(b.circle(bigEnd)).add(b.circle(smallEnd).at(0,rodLength))
    .cut(b.circle(pin+shell)).cut(b.circle(wrist+shell).at(0,rodLength))
    .extrude(rodDepth).material(bright).on(-rodDepth/2)
  return b.assembly({beam,crankBearing:bearing(pin+shell,pin),wristBearing:bearing(wrist+shell,wrist).at(0,rodLength)})
}

function piston(bore:number) {
  const r=bore/2-runningFit
  const skirt=b.circle(r).cut(b.circle(r-skirtWall)).cut(b.rect(r,2*bore))
    .extrude(land+skirtDrop).material(aluminium).on(-skirtDrop)
  const pistonLand=b.circle(r).extrude(crown-land-2*ringDepth).material(aluminium).on(land)
  const ring=b.circle(bore/2-bearingGap).cut(b.circle(r-skirtWall))
    .extrude(ringDepth).material(steel).on(pistonLand.top)
  const core=b.circle(r-skirtWall).extrude(ringDepth).material(aluminium).on(pistonLand.top)
  const cap=b.circle(r).extrude(ringDepth).material(alloy).on(core.top)
  return b.assembly({skirt,pistonLand,ring,core,cap})
}

function wristPin() {
  const ear=b.circle(smallEnd).add(b.rect(2*smallEnd,land).at(0,land/2)).cut(b.circle(wrist))
    .extrude(wristEnd-pinBossGap).material(aluminium)
  const gudgeon=b.circle(wrist).extrude(2*wristEnd).material(steel).on(-wristEnd)
  return b.assembly({gudgeon,front:ear.on(pinBossGap),rear:ear.on(-wristEnd)})
}

function block({bore,stroke,clearance}:Settings,bank:Bank) {
  const radius=bore/2, outer=radius+liner
  const bottom=skirtBottom(stroke), deck=rodLength+stroke/2+crown+clearance
  const bores=(r:number)=>b.circle(r).grid(1,throws,0,span)
  const tube=b.circle(outer).cut(b.circle(radius))
  const section=tube.intersect(b.rect(headWidth,headWidth).at(0,headWidth/2))
  const barrels=section.grid(1,throws,0,span).extrude(deck-bottom-2*collar).material(alloy).on(bottom+collar)
  const flangeProfile=b.circle(outer+flange).cut(b.circle(radius)).grid(1,throws,0,span)
  const foot=b.rect(headWidth,blockLength+mainWidth).at(0,-bankY(bank))
    .cut(bores(radius)).extrude(collar).material(steel).on(bottom)
  const lip=flangeProfile.extrude(collar).material(blue).on(deck-collar)
  const ports=b.circle(portR).grid(2,throws,2*portX,span)
  const head=b.rect(headWidth,blockLength).round(castingRadius).cut(ports).cut(bores(plug))
    .extrude(headDepth).material(steel).on(deck)
  const plugs=bores(plug).extrude(headDepth+plugHeight).material(ceramic).on(deck)
  const terminals=bores(electrode).extrude(terminalHeight).material(gold).on(plugs.top)
  return b.assembly({barrels,foot,lip,head,plugs,terminals})
}

function exhaustMounts({stroke,clearance}:Settings,bank:Bank) {
  const x=portX*bank.outward, deck=rodLength+stroke/2+crown+clearance
  const collar=(hole:number)=>b.circle(collarRadius).cut(b.circle(hole)).grid(1,throws,0,span).at(x,0)
  const flanges=collar(portR).extrude(mountDepth).material(steel).on(deck+headDepth)
  const guides=collar(stemR+bearingGap).extrude(guideDepth).material(gold).on(deck+guideHeightMM)
  return b.assembly({flanges,guides})
}

function valve(material:typeof steel) {
  const head=b.circle(poppetR).extrude(seatDepth).material(material).on(-seatDepth)
  const stem=b.circle(stemR).extrude(stemLength).material(bright)
  const retainer=b.circle(retainerR).extrude(retainerDepth).material(material).on(stemLength)
  return b.assembly({head,stem,retainer})
}

function tappet() {
  const wheel=b.circle(roller).extrude(rollerWidth).material(bright).on(-rollerWidth/2)
  const fork=b.rect(forkWidth,forkRise).at(0,-forkRise/2).add(b.circle(forkWidth/2))
    .extrude(forkWall).material(steel)
  return b.assembly({wheel,front:fork.on(rollerWidth/2),rear:fork.on(-rollerWidth/2-forkWall)})
}

// Form all four lobes on each continuous half-speed shaft. The roller's
// centre follows the lift law used to calculate valve curtain area.
function camshaft(bank:Bank,{camLift,camDurationDeg}:Settings,opening:number,material:typeof steel) {
  const parts:Group={}
  const axle=b.circle(camAxle)
  const length=blockLength+2*camEnd
  const shaft=axle.extrude(length).material(steel).on(-length/2)
  for (const [i,n] of bank.ids.entries()) {
    const offset=u.deg(cylinderPhaseDeg(0,n)-opening)/camReduction
    const contour=Array.from({length:camSegments},(_,j)=>{
      const phi=turn*j/camSegments-offset
      const {lift,slope}=camAt(camLift,camDurationDeg,CYCLE_DEG*j/camSegments)
      const radius=camBase+roller+lift, derivative=camReduction*slope
      const correction=roller/Math.hypot(radius,derivative)
      const radial=radius*(1-correction), tangent=correction*derivative
      return [radial*Math.sin(phi)+tangent*Math.cos(phi),
             -radial*Math.cos(phi)+tangent*Math.sin(phi)] as const
    })
    parts[indexName.lobe+n]=b.poly(contour).cut(axle).extrude(camWidth).material(material).on(-throwY(i)-camWidth/2)
  }
  return b.assembly({shaft,...parts})
}

function camBearings() {
  const rise=camHeight-headDepth, radius=camAxle+bearerWall/2
  const bridge=b.rect(2*radius,rise).at(0,-rise/2).add(b.circle(radius))
    .cut(b.circle(camAxle+bearingGap)).grid(2,1,2*portX,0).extrude(bearerWall).material(alloy)
  return b.assembly(Object.fromEntries(Array.from({length:throws+1},(_,i)=>
    [indexName.support+(i+1),bridge.on(-mainY(i)-bearerWall/2)])))
}

export function model(settings:Settings) {
  const parts:Group={[bed]:bedplate(),[frame]:bearings(settings.stroke),[crank]:crankshaft(settings.stroke)}
  const carriers=camBearings(), link=rod(), pinBody=wristPin(), slug=piston(settings.bore)
  const inletValve=valve(intake), outletValve=valve(exhaust), follower=tappet()
  for (const bank of banks) {
    const keys=bankNames(bank.name)
    parts[keys.head]=block(settings,bank)
    parts[keys.pipes]=exhaustMounts(settings,bank)
    parts[keys.bearings]=carriers
    parts[keys.intake]=camshaft(bank,settings,0,intake)
    parts[keys.exhaust]=camshaft(bank,settings,CYCLE_DEG-settings.camDurationDeg,exhaust)
    for (const n of bank.ids) {
      const k=names(n)
      parts[k.piston]=slug
      parts[k.pin]=pinBody
      parts[k.rod]=link
      parts[k.intake]=inletValve
      parts[k.exhaust]=outletValve
      parts[k.intakeRoller]=follower
      parts[k.exhaustRoller]=follower
    }
  }
  return b.assembly(parts).resolve(nodes=>Object.values(nodes).map(body=>Mate.fix(body)))
}

function product([w,x,y,z]:Rotation,[a,b,c,d]:Rotation):Rotation {
  return [w*a-x*b-y*c-z*d,w*b+x*a+y*d-z*c,w*c-x*d+y*a+z*b,w*d+x*c-y*b+z*a]
}
export function delta(to:RigidPose,from:RigidPose):RigidPose {
  const [w,x,y,z]=from.rotation
  const rotation=product(to.rotation,[w,-x,-y,-z])
  const [a,b,c]=direction(rotation,from.translation)
  return {rotation,translation:[to.translation[0]-a,to.translation[1]-b,to.translation[2]-c]}
}

function rotationY(angle:number):Rotation {
  return [Math.cos(angle/2),0,Math.sin(angle/2),0]
}
function transverse(angle:number,translation:Vec3=origin):RigidPose {
  const flip:Rotation=[Math.cos(quarter/2),Math.sin(quarter/2),0,0]
  return {rotation:product(rotationY(angle),flip),translation}
}

export function deckHeightM(spec:Deck & Pick<V8Spec,"rodM">) {
  return spec.rodM+spec.strokeM/2+u.mm(crown)+spec.clearanceM
}

export function motionAt(spec:V8Spec,deg:number,rpm=0) {
  const theta=u.deg(((deg%CYCLE_DEG)+CYCLE_DEG)%CYCLE_DEG), omega=RAD_PER_RPM*rpm
  const placements:Placements={[bed]:{rotation:rotationY(0),translation:origin},[frame]:transverse(0),
    [crank]:transverse(theta)}
  const vectors:number[]=[], gasBases:Vec3[]=[], gasAxes:Vec3[]=[]
  const deck=deckHeightM(spec)
  const axle=deck+u.mm(camHeight), exhaustOpen=CYCLE_DEG-(spec.camDurationDeg ?? standardCamDeg)
  for (const bank of banks) {
    const angle=tilt(bank), rotation=rotationY(angle), keys=bankNames(bank.name)
    const sin=Math.sin(angle),cos=Math.cos(angle), offset=u.mm(bankY(bank))
    const local=(x:number,y:number,z:number):Vec3=>[cos*x+sin*z,y,cos*z-sin*x]
    const axis=local(0,0,1)
    const inward=-bank.outward*u.mm(portX)
    placements[keys.head]={rotation,translation:[0,offset,0]}
    placements[keys.pipes]=placements[keys.head]
    placements[keys.bearings]=transverse(angle,local(0,offset,axle))
    const shaft=angle+theta/camReduction
    placements[keys.intake]=transverse(shaft,local(inward,offset,axle))
    placements[keys.exhaust]=transverse(shaft,local(-inward,offset,axle))
    for (const [i,n] of bank.ids.entries()) {
      const y=u.mm(throwY(i))+offset, k=names(n), phase=cylinderPhaseDeg(deg,n)
      const {crankX,crankZ,wristZ,rodAngle,slope}=linkage(spec,phase)
      const top=local(0,y,wristZ), journal=local(crankX,y,crankZ)
      placements[k.piston]={rotation,translation:top}
      placements[k.pin]=transverse(angle,top)
      placements[k.rod]=transverse(angle+rodAngle,journal)
      gasBases[n-1]=local(0,y,wristZ+u.mm(crown))
      gasAxes[n-1]=axis
      vectors.push(...local(0,y-spec.boreM/2,wristZ+u.mm(crown-ringDepth)),...local(0,0,-slope*omega))
      vectors.push(...journal,...local(crankZ*omega,0,-crankX*omega))
      function poppet(x:number,a:number,valveName:string,rollerName:string) {
        const cam=valveAt(spec,a), z=deck-cam.lift
        placements[valveName]={rotation,translation:local(x,y,z)}
        placements[rollerName]=transverse(angle,local(x,y,z+u.mm(rollerHeight)))
        vectors.push(...local(x,y-u.mm(retainerR),z+u.mm(stemLength)),...local(0,0,-cam.slope*omega))
      }
      poppet(inward,phase,k.intake,k.intakeRoller)
      poppet(-inward,phase-exhaustOpen,k.exhaust,k.exhaustRoller)
    }
  }
  return {poses:placements,vectors,gasBases,gasAxes}
}

// Polar inertia of annular steel flywheel and damper, main journals and
// eccentric pins. Counterweights, fasteners and valve train are omitted.
function inertia(stroke:number) {
  const disc=(r:number,depth:number,distance=0)=>{
    const radius=u.mm(r), mass=steel.density*Math.PI*radius**2*u.mm(depth)
    return mass*(radius**2/2+u.mm(distance)**2)
  }
  const annulus=(a:number,b:number,width:number)=>disc(b,width)-disc(a,width)
  const wheel=annulus(web,rim,rimWidth)+annulus(journal,web,webWidth)-windows*disc(windowRadius,webWidth,windowPitch)
  const main=disc(journal,frontEnd+backEnd-throws*throwWidth)
  return wheel+annulus(journal,pulley,pulleyDepth)+main+throws*disc(pin,pinLength,stroke/2)
}

export function createV8Geometry<C extends Controls & RequiredControls>(controls:C) {
  const design=createEngine({controls,model})
  // Keep the bored tees rigidly attached to the CAD flanges. Cache their
  // tessellation independently of changes to combustion and shaft inputs.
  let cached: {stroke:number,clearance:number,tailDiameter:number,parts:ReturnType<typeof pipeMesh>} | undefined
  function pipes() {
    const {stroke,clearance,tailDiameter}=design.settings
    if (!cached || cached.stroke!==stroke || cached.clearance!==clearance || cached.tailDiameter!==tailDiameter) {
      const layout=headers({strokeM:u.mm(stroke),clearanceM:u.mm(clearance)},tailDiameter)
      const parts=layout.flatMap(bank=>pipeMesh(bank,u.mm(collarTop),header,bright))
      cached={stroke,clearance,tailDiameter,parts}
    }
    return cached.parts
  }
  function specification():V8Spec {
    const {bore,stroke,clearance,camDurationDeg,camLift,throttlePct,loadNm,spark,initialRpm,heatJ,advanceDeg}=design.settings
    const {bodies}=design.resolve(), first=names(firstCylinder)
    return {boreM:u.mm(bore),strokeM:u.mm(stroke),clearanceM:u.mm(clearance),rodM:u.mm(rodLength),
      pistonKg:bodies[first.piston].mass+bodies[first.pin].mass,rodKg:bodies[first.rod].mass,
      inertiaKgM2:inertia(stroke),valve:{...v8Valve,liftM:u.mm(camLift)},camDurationDeg,
      throttle:throttlePct/fullThrottle,loadNm,sparkEnabled:spark===sparkOn,initialRpm,heatJ,advanceDeg}
  }
  function mounts() {
    return motionAt(specification(),design.settings.crankAngleDeg).poses
  }
  function resolve() {
    const result=design.resolve(), poses=mounts(), bodies={...result.bodies}
    for (const [key,pose] of Object.entries(poses)) {
      bodies[key]={mass:bodies[key].mass,rotation:Float64Array.from(pose.rotation),translation:Float64Array.from(pose.translation)}
    }
    let mass=Number(result.mass)
    for (const part of pipes()) {
      const key=part.path[0]
      bodies[key]={...bodies[key],mass:u.kg(bodies[key].mass+part.mass)}
      mass+=part.mass
    }
    return {...result,bodies,mass:u.kg(mass)}
  }
  function mesh() {
    const poses=mounts(), solids=design.mesh()
    for (const part of solids) {
      const {rotation,translation}=poses[part.path[0]]
      for (const buffer of [part.edges,part.triangles]) {
        for (let i=0;i<buffer.length;i+=xyz) {
          const [x,y,z]=direction(rotation,[buffer[i],buffer[i+1],buffer[i+2]])
          buffer[i]=x+translation[0]; buffer[i+1]=y+translation[1]; buffer[i+2]=z+translation[2]
        }
      }
    }
    for (const part of pipes()) solids.push({...part,path:part.path.slice(),
      edges:part.edges.slice(),triangles:part.triangles.slice()})
    return solids
  }
  return {controls,set:design.set,resolve,mesh,specification,
    get settings(){return design.settings},get joints(){return design.joints},get mechanism(){return design.mechanism},
    hasPhysics:design.hasPhysics,physics:design.physics,stress:design.stress,optimize:design.optimize}
}
