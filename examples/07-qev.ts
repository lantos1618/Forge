import { Axis, Mate, b, createEngine, PanelPlacement as Place, PlaybackControl as Tool,
  PlaybackWidget as Widget, u, type Shape2D } from "../sdk/index.ts"

const supplyInput="supplyBarAbs"
const playbackUI={
  controls:[Tool.Details,Tool.Capture,Tool.Stress,Tool.Pressure,Tool.Thermal,Tool.Audio,Tool.Spectrum],
  panels:[
    {title:"Gas & pilot",placement:Place.Left,widget:Widget.Gas},
    {title:"Actuator",placement:Place.Right,widget:Widget.Motion},
    {title:"Spring",placement:Place.Right,widget:Widget.Stress},
    {title:"Regulator",placement:Place.Right,inputs:[supplyInput]},
  ],
} as const

// All sections share the front cut at Y=0. Heights are in world mm.
export const pilotBase = [0,0,0] as const
export const pilotBore = 20, pilotLength = 9, pilotDiameter = 3.175
export const padDiameter = 12, exhaustDiameter = 10, lift = 2
export const lipHeight = 0.8, lipTop = pilotLength + 2, seatZ = lipTop + 1.5
export const portSize = 6, portTop = seatZ + portSize
export const cavityTop = portTop + 2, exhaustTop = cavityTop + 10.5
export const ramBase = [32,0,0] as const
export const ramBore = 16, ramLength = 20, stroke = 30
export const springLength = 54, meanDiameter = 12, wireDiameter = 1.3, turns = 10
const [ramX,ramY,ramZ] = ramBase
const pistonDepth = 6, pistonZ = ramZ + ramLength
export const springStart = [ramX,ramY,pistonZ + pistonDepth] as const
export const springEnd = [ramX,ramY,springStart[2] + springLength] as const

const halfSpan = ramX/2, wall = 3, clearance = 0.2
const pilotRadius = pilotBore/2, ramRadius = ramBore/2
const valveOutside = pilotRadius + wall, barrelOutside = ramRadius + wall
const plateLength = ramX + 46, plateWidth = 32, plateDepth = 5, corner = 5
const boltRadius = 2.25, boltInset = 5
const fittingRadius = 4, fittingLength = 7, fittingCollar = 1.5
const portWall = 2, bridgeBase = seatZ - portWall
const lipRadius = pilotRadius - clearance, webRadius = lipRadius - 0.8
const coverDepth = 3, nozzleWall = 2, flangeDepth = 1.5
const guideDepth = 4, bossDepth = 2, rodRadius = 2.5, rodProjection = 8
const buttonRadius = 6.5, buttonDepth = 4
const ventRadius = 1, ventOffset = 6

const aluminium = b.material({
  density:u.kgPerM3(2700), youngsModulus:u.GPa(69), poissonsRatio:0.33,
  yieldStrength:u.MPa(276), friction:0.15, restitution:0.1, color:"#A8BDCD",
})
const mount = b.material({ ...aluminium, color:"#3D5670" })
const collar = b.material({ ...aluminium, color:"#247BA8" })
const pistonMaterial = b.material({ ...aluminium, color:"#168D87" })
const grip = b.material({ ...aluminium, color:"#F47832" })
const rubber = b.material({
  density:u.kgPerM3(1150), youngsModulus:u.MPa(9), poissonsRatio:0.49,
  yieldStrength:u.MPa(12), friction:0.6, restitution:0, color:"#0EA181",
})
const steel = b.material({
  density:u.kgPerM3(7850), youngsModulus:u.GPa(200), poissonsRatio:0.3,
  yieldStrength:u.MPa(250), friction:0.1, restitution:0.1, color:"#788DA3",
})
export const springSteel = b.material({ ...steel, yieldStrength:u.MPa(1350), color:"#BC7B26" })
// Inelastic steel/rubber contact avoids a series of tiny opening impacts.
const contactSteel = b.material({ ...steel, restitution:0 })

// The regulator and pilot selector are ideal pressure boundaries. Only
// switching the boundary is commanded. Shuttle and ram motion are free.
const ambientBar = 1, defaultSupply = 3, maxSupplyBar = 300
const rates = [1, 0.1, 0.02, 0.005] as const
const defaultPlayback = 0, speedSuffix = "×"
const gravity = Axis.NegZ.scale(u.mPerS2(9.80665))
export const outlet = {origin:[0,0,exhaustTop], axis:Axis.Z, spacing:3, width:15, depth:19} as const
const grids = [outlet, {...outlet, spacing:2, width:23, depth:28}] as const
const defaultGrid = 0, spacingSuffix = " mm"
export const Resolution = {uniform:0, adaptive:1} as const
const resolutions = ["Uniform", "Adaptive"] as const
export const Exhaust = {free:0, openReceiver:1, closedReceiver:2} as const
const exhaustOptions = ["Sheet and gate", "Open receiver", "Closed receiver"] as const
const receiverRadius = 11, receiverWall = 4.5, receiverDepth = 24, receiverEnd = 6
const gateWidth = exhaustDiameter + 2*nozzleWall, gateThickness = 1, gateTravel = 16
const handleLength = 23, handleWidth = 8
const gateDamping = u.NsPerM(2)
const sheetWidth = 34, sheetDepth = 42, sheetThickness = 0.6, sideShift = 32
const airGap = 12, railDepth = 2, railWidth = 2, railPitch = 26, supportPitch = 30
const sheetZ = exhaustTop + airGap, railBase = sheetZ-railDepth
export const catchRise = 52
const restingLift = 0, maxSheetLift = catchRise-sheetThickness
const postX = sheetWidth/2 + railWidth
const catchLength = postX + railWidth/2 + supportPitch/2
const paperboard = b.material({
  density:u.kgPerM3(850), youngsModulus:u.GPa(3), poissonsRatio:0.3,
  yieldStrength:u.MPa(25), friction:0.42, restitution:0, color:"#FFC366",
})
const gas = {pressure:u.bar(ambientBar), backPressure:u.bar(ambientBar), temperature:293.15, gamma:1.4, sliceNormal:Axis.NegY}
const shuttleDamping = u.NsPerM(2), ramDamping = u.NsPerM(8)
const maxLipGap = 0.5, lipStiffness = u.NPerM(20000), discharge = 0.7
const annulusLength = cavityTop-lipTop, portLength = ramX-ramRadius-pilotRadius
// Integrate the square passage to its intersections with the two curved bores.
function portEndArea(radius:number) {
  const half = portSize/2
  return radius*portSize - half*Math.sqrt(radius**2-half**2) - radius**2*Math.asin(half/radius)
}
const portVolume = portSize*(portSize*portLength+portEndArea(pilotRadius)+portEndArea(ramRadius))
const deadVolume = Math.PI*(pilotRadius**2-(padDiameter/2)**2)*annulusLength + portVolume

function housingParts() {
  const front = b.rect(plateLength,plateWidth).at(halfSpan,-plateWidth/2)
  const section = (profile: Shape2D) => profile.cut(front)
  const inlet = b.circle(pilotDiameter/2)
  const bolts = b.circle(boltRadius).grid(2,2,plateLength-2*boltInset,plateWidth-2*boltInset).at(halfSpan,0)
  const foot = b.rect(plateLength,plateWidth).round(corner).at(halfSpan,0).cut(bolts).cut(inlet)
    .cut(b.rect(pilotDiameter,plateWidth).at(0,-plateWidth/2))
    .extrude(plateDepth).material(mount).on(-plateDepth)
  const fitting = section(b.circle(fittingRadius).cut(inlet))
    .extrude(fittingLength).material(steel).on(foot.bottom-fittingLength)
  const ferrule = section(b.circle(fittingRadius+fittingCollar).cut(inlet))
    .extrude(fittingCollar).material(collar).on(fitting.bottom-fittingCollar)
  const pilot = b.assembly({fitting,ferrule})

  // Cut the complete transverse gas passage through both walls and the
  // connecting web before removing the front half for inspection.
  const valve = b.circle(valveOutside), bore = b.circle(pilotRadius)
  const barrel = b.circle(barrelOutside).at(ramX,ramY), cylinder = b.circle(ramRadius).at(ramX,ramY)
  const bridge = b.rect(ramX,portSize+2*portWall).at(halfSpan,0)
  const port = b.rect(ramX,portSize).at(halfSpan,0)
  const block = valve.add(bridge).add(barrel).cut(bore).cut(cylinder)
  const lower = section(block).extrude(portWall).material(aluminium).on(bridgeBase)
  const passage = section(block.cut(port)).extrude(portSize).material(aluminium).on(seatZ)
  const upper = section(block).extrude(cavityTop-portTop).material(aluminium).on(portTop)
  const manifold = b.assembly({lower,passage,upper})

  const skirt = section(valve.cut(bore)).extrude(bridgeBase).material(aluminium)
  const outlet = b.circle(exhaustDiameter/2)
  const seat = section(b.circle(padDiameter/2).cut(outlet))
    .extrude(cavityTop-seatZ).material(contactSteel).on(seatZ)
  const cover = section(valve.cut(outlet)).extrude(coverDepth).material(collar).on(cavityTop)
  const nozzleRadius = exhaustDiameter/2 + nozzleWall
  const nozzle = section(b.circle(nozzleRadius).cut(outlet))
    .extrude(exhaustTop-flangeDepth-cover.top).material(steel).on(cover.top)
  const rim = section(b.circle(nozzleRadius+flangeDepth).cut(outlet))
    .extrude(flangeDepth).material(mount).on(nozzle.top)
  const exhaust = b.assembly({skirt,seat,cover,nozzle,rim})

  const tube = section(barrel.cut(cylinder))
  const base = tube.extrude(bridgeBase-ramZ).material(aluminium).on(ramZ)
  const wall = tube.extrude(springEnd[2]-cavityTop).material(aluminium).on(cavityTop)
  const rodHole = b.circle(rodRadius+clearance)
  const vents = b.circle(ventRadius).grid(2,1,2*ventOffset,0)
  const guide = b.circle(barrelOutside).cut(rodHole).cut(vents)
    .extrude(guideDepth).material(mount).at(ramX,ramY,wall.top)
  const bushing = b.circle(fittingRadius).cut(rodHole)
    .extrude(bossDepth).material(steel).at(ramX,ramY,guide.top)
  const actuator = b.assembly({base,wall,guide,bushing})
  return b.assembly({foot,pilot,exhaust,manifold,actuator})
}

export function model() {
  const housing = housingParts()
  // One travelling rubber body. Three contiguous convex sections define its
  // stepped profile, including the outer lip and the central sealing pad.
  const web = b.circle(webRadius).extrude(lipTop-lipHeight-pilotLength).material(rubber).on(pilotLength)
  const lip = b.circle(lipRadius).extrude(lipHeight).material(rubber).on(web.top)
  const pad = b.circle(padDiameter/2).extrude(seatZ-lipTop).material(rubber).on(lip.top)
  const shuttle = b.assembly({web,lip,pad})

  const face = b.circle(ramRadius-clearance).extrude(pistonDepth)
    .material(pistonMaterial).at(ramX,ramY,pistonZ)
  const rodTop = housing.parts.actuator.parts.bushing.top + rodProjection
  const rod = b.circle(rodRadius).extrude(rodTop-face.top).material(steel).at(ramX,ramY,face.top)
  const button = b.circle(buttonRadius).extrude(buttonDepth).material(grip).at(ramX,ramY,rod.top)
  const ram = b.assembly({face,rod,button})
  return b.assembly({housing,shuttle,ram}).resolve(({housing}) => [Mate.fix(housing)])
}

// This is an ordinary assembly. Any solid in the air grid participates.
export function experiment(sheetX:number, gateX=-gateTravel, sheetLift=restingLift) {
  const base = model()
  const legs = b.rect(railWidth,railWidth).grid(2,2,supportPitch,railPitch)
    .extrude(railBase).material(steel)
  const rails = b.rect(sideShift+sheetWidth,railWidth).grid(1,2,0,railPitch)
    .extrude(railDepth).material(mount).at(-sideShift/2,0,railBase)
  // Open-sided catch rails keep the sheet in view on repeat cycles.
  const posts = b.rect(railWidth,railWidth).grid(1,2,0,railPitch)
    .extrude(sheetZ+catchRise).material(steel).at(postX,0,0)
  const catches = b.rect(catchLength,railWidth).grid(1,2,0,railPitch)
    .extrude(railDepth).material(contactSteel).at(postX+railWidth/2-catchLength/2,0,posts.top)
  const stand = b.assembly({legs,rails,posts,catches})
  const sheet = b.rect(sheetWidth,sheetDepth).extrude(sheetThickness).material(paperboard)
    .at(sheetX,0,sheetZ+sheetLift)
  // The slide only guides this plate. Its intersection with the air grid
  // determines which paths remain open, just as for any other solid.
  const handle = b.rect(handleLength,handleWidth).at(-(handleLength+gateWidth)/2,0)
  const gate = b.rect(gateWidth,gateWidth).add(handle)
    .extrude(gateThickness).material(grip).at(gateX,0,exhaustTop)
  return b.assembly({...base.parts,stand,sheet,gate})
    .resolve(parts => [Mate.fix(parts.housing),Mate.fix(parts.stand)])
}

// The complete cup sits on the rim. Cutting a display section through
// these solids would also open a path for the gas to escape.
function withReceiver(closed:boolean) {
  const {housing,shuttle,ram} = model().parts
  const outside = b.circle(receiverRadius+receiverWall)
  const base = outside.cut(b.circle(exhaustDiameter/2))
    .extrude(receiverEnd).material(mount).on(housing.parts.exhaust.parts.rim.top)
  const shell = outside.cut(b.circle(receiverRadius))
    .extrude(receiverDepth).material(aluminium).on(base.top)
  const receiver = closed
    ? b.assembly({base,shell,lid:outside.extrude(receiverEnd).material(collar).on(shell.top)})
    : b.assembly({base,shell})
  const fitted = b.assembly({...housing.parts,receiver})
  return b.assembly({housing:fitted,shuttle,ram}).resolve(parts => [Mate.fix(parts.housing)])
}

type ValveParts = ReturnType<typeof model>["parts"]

export function mechanism({housing, shuttle, ram}:ValveParts, supplyBarAbs=defaultSupply, playback=defaultPlayback) {
  const {foot,actuator,exhaust}=housing.parts
  const {skirt,cover}=exhaust.parts, {base,guide}=actuator.parts
  const shell={thicknessMM:wall, capMM:foot.depth, capMaterial:foot.mat}
  const pilot = b.joint.slide(housing, shuttle, {
    axis:Axis.Z, limits:[-lift,0], damping:shuttleDamping,
    chamber:b.chamber({...gas, base:pilotBase, bore:pilotBore, initialLength:pilotLength,
      housing:b.housing(skirt.mat!,{...shell,radiusMM:pilotRadius,lengthMM:cover.bottom-skirt.bottom})}),
  })
  const cylinder = b.joint.slide(housing, ram, {
    axis:Axis.Z, limits:[0,stroke], damping:ramDamping,
    chamber:b.chamber({...gas, base:ramBase, bore:ramBore, initialLength:ramLength,
      housing:b.housing(base.mat!,{...shell,radiusMM:ramRadius,lengthMM:guide.bottom-base.bottom})}),
  })
  const spring = b.coil(springSteel, {wireDiameter, meanDiameter, turns, freeLength:springLength})
  const joints = {pilot, cylinder}
  return {
    timeScale: rates[playback],
    gravity,
    joints,
    coils: {returnSpring:spring.between(ram, springStart, housing, springEnd)},
    quickExhaust: {
      pilot, cylinder, supply:u.bar(supplyBarAbs),
      inletBore:pilotDiameter, ventBore:pilotDiameter, exhaustBore:exhaustDiameter,
      maxLipGap, lipStiffness, discharge, deadVolume, outlet,
      // These passages share the cylinder pressure. Their space is
      // included once in deadVolume, with shuttle sweep added at runtime.
      passages: [
        {base:[0,0,lipTop], axis:Axis.Z, radius:pilotRadius, innerRadius:padDiameter/2,
          length:annulusLength, followPilot:true},
        {base:[pilotRadius,0,seatZ+portSize/2], axis:Axis.X, radius:portSize/2,
          length:portLength, square:true},
      ] as const,
    },
  }
}

export default function createQev() {
  const controls = b.inputs({
    exhaust: b.choice(exhaustOptions, Exhaust.free),
    gateX: b.mm(-gateTravel).range(-gateTravel,0),
    sheetX: b.mm(0).range(-sideShift,0),
    sheetLift: b.mm(restingLift).range(restingLift,maxSheetLift),
    airCellSize: b.choice(grids.map(grid=>grid.spacing+spacingSuffix), defaultGrid),
    resolution: b.choice(resolutions, Resolution.uniform),
    [supplyInput]: b.bar(defaultSupply).range(ambientBar,maxSupplyBar),
    playback: b.choice(rates.map(rate => rate + speedSuffix), defaultPlayback),
  })
  return createEngine({
    controls, playbackUI,
    model: ({sheetX, gateX, sheetLift, exhaust}) => exhaust===Exhaust.free
      ? experiment(sheetX,gateX,sheetLift) : withReceiver(exhaust===Exhaust.closedReceiver),
    mechanism: (parts, {supplyBarAbs, playback, gateX, airCellSize, resolution}) => {
      const valve = mechanism(parts, supplyBarAbs, playback)
      const grid = {...grids[airCellSize],adaptive:resolution===Resolution.adaptive}
      const quickExhaust = {...valve.quickExhaust,outlet:grid}
      if (!("gate" in parts)) return {...valve,quickExhaust}
      const gate = b.joint.slide(parts.housing,parts.gate,{
        axis:Axis.X, limits:[-gateTravel-gateX,-gateX], damping:gateDamping,
      })
      return {...valve,quickExhaust,joints:{...valve.joints,gate}}
    },
  })
}
