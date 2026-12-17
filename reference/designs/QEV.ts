// Design inputs. These placements are editable by dragging their assemblies.
const valveRoot = assembly("Valve").at(mm(84), mm(70))
const tankRoot = assembly("Tank").at(mm(36), mm(126))
const tubeRoot = assembly("Tube").at(mm(118), mm(78))
const qevRoot = assembly("QEV").at(mm(130), mm(72))
const outletRoot = assembly("Outlet").at(mm(147), mm(75))
const cylinderRoot = assembly("Cylinder").at(mm(130), mm(95))

enum PartID {
  Upper = "Upper", Lower = "Lower", Sleeve = "Sleeve", Barrel = "Barrel", Collar = "Collar",
  FrontSeal = "FrontSeal", MiddleSeal = "MiddleSeal", RearSeal = "RearSeal", Rim = "Rim",
  Core = "Core", Inlet = "Inlet", Delivery = "Delivery", Riser = "Riser", Feed = "Feed",
  SupplyPorts = "SupplyPorts", PilotPorts = "PilotPorts", LeftDome = "LeftDome", RightDome = "RightDome",
  LeftEnd = "LeftEnd", RightEnd = "RightEnd", Shell = "Shell", Storage = "Storage", Neck = "Neck",
  Boss = "Boss", Supply = "Supply", TopRim = "TopRim", LowerRim = "LowerRim", Piston = "Piston",
  TopLip = "TopLip", LowerLip = "LowerLip", Wing = "Wing", Shoulder = "Shoulder", Middle = "Middle",
  PadCentre = "PadCentre", SkirtBore = "SkirtBore", Cavity = "Cavity", Pilot = "Pilot", Bottom = "Bottom",
  ExhaustSeat = "ExhaustSeat", Exhaust = "Exhaust", Throat = "Throat", Cylinder = "Cylinder", Bore = "Bore",
  Head = "Head", Rod = "Rod", Ram = "Ram", EndCap = "EndCap", RodHole = "RodHole",
  Breather = "Breather", UpperBreather = "UpperBreather"
}
enum Side { Top = -1, Bottom = 1 }
enum Tap { Upper = "upper", Middle = "middle", Lower = "lower" }
const probePath = { top:"QEV.TopLip", lower:"QEV.LowerLip", core:"QEV.PadCentre" }
const controls = [button("Supply", "s", 1), button("Vent pilot", "e", 0)]
const viewport = { mode: View.Model, plane: Plane.XY, z: mm(0) }
const domain = {
  solver: FlowSolver.Local3D, width:mm(704), height:mm(280), depth:mm(10),
  resolution:mm(0.5), sponge:mm(12), freeAirLOD:4, stepsPerTick:"auto"
} as const
const exterior = freeAir(mm(122), mm(39))
const charge = slider(bar(100)).range(bar(1.02), bar(300))
const target = slider(bar(100)).range(bar(1.02), bar(300))
const refill = slider(gramsPerSecond(30)).range(gramsPerSecond(0.1), gramsPerSecond(500))
const helium = slider(ratio(0)).range(ratio(0), ratio(1))
const shear = slider(MPa(3)).range(MPa(1), MPa(12))
const throat = slider(mm(11)).range(mm(1), mm(11)).step(mm(0.5))
const ramRate = slider(NPerM(80)).range(NPerM(10), NPerM(2400))
const ramMass = slider(mg(25000)).range(mg(150), mg(60000))

// Local feature dimensions. Each box uses [x, y, width, height] in mm.
type BoxMM = readonly [x:number, y:number, width:number, height:number]
const sleeveBore = inches(1/8)
const ramBore = inches(1/2)
const pad = mm(12)
const exhaust = mm(11)
const skirtRadius = mm(9)
const chamber = mm(11)
const ambient = atm(1)
const actuator = {
  color:"#168cbd", mass:mg(400), stroke:mm(6), motorForce:newtons(42), damping:NsPerM(1.6)
}
const sleeveLayout = {
  top:{seal:5, barrel:2.5, rim:2}, bottom:{seal:16, barrel:19, rim:19},
  barrelX:10, barrelLength:13.5, barrelWall:2.5, collarWall:0.5, sealHeight:3,
  frontWidth:2, middleX:20.5, middleWidth:3, rearX:26.5, rearWidth:2.5
}
const boreY = mm(12 - sleeveBore/2)
const valveSpec = {
  axis:mm(12), bridge:{x:mm(23.5), width:mm(3), inner:mm(7), outer:mm(9.5)},
  core:[4,8,30,8], inlet:[6,boreY,15,sleeveBore], delivery:[23,boreY,11,sleeveBore],
  riser:[5,14,5,42], feed:[6,12,3,44], supplyPorts:[18,8,2,8], pilotPorts:[24,8,2,8]
} as const
const capacityMM3 = 68 * inches(1)**3
const radius = mm(45)
const straight = mm(capacityMM3/(Math.PI*radius**2) - 4*radius/3)
const tankSpec = {
  left:mm(48), right:mm(48 + straight), axis:mm(48), outer:mm(48),
  shell:[48,0,straight,96], storage:[48,3,straight,90], boss:[53,-1,5,4], neck:[54,-1,3,4],
  fill:{x:mm(3),y:mm(3),width:mm(straight+2*radius),height:mm(2*radius),capacityMM3,pressure:charge,helium},
  generator:{target,rate:refill,active:false}
} as const
const tubeSpec = {axis:mm(4), upper:[0,0,12,4-sleeveBore/2], lower:[0,4+sleeveBore/2,12,4-sleeveBore/2]} as const

const rubber = {name:"Rubber", density:950, shear, damping:NsPerM(1.3)}
const travel = {material:rubber, color:"#109888", stroke:mm(2)}
const bond = {to:PartID.Piston, material:rubber, width:mm(0.75), thickness:mm(0.5)}
const rimSpec = {damping:NsPerM(0.12), top:[2,10-pad/2,0.5,pad/2-3], lower:[2,13,0.5,pad/2-3]} as const
const tip = skirtRadius - pad/2
const wing = {
  bendDegrees:35, points:[[2,0],[2.5,0],[2.5,1],[3,tip-0.5],[4,tip-0.5],[4,tip],[2.5,tip],[2,1]]
} as const
const band = {
  x:mm(1.5), size:mm(1), stroke:mm(2.5),
  shoulder:{id:PartID.Shoulder, parent:PartID.Piston, inner:2, backTravel:mm(0.5), width:mm(0.5), thickness:mm(2)},
  middle:{id:PartID.Middle, parent:PartID.Shoulder, inner:1, backTravel:mm(0.5), width:mm(1), thickness:mm(1)},
  centre:{id:PartID.PadCentre, parent:PartID.Middle, inner:0, backTravel:mm(1), width:mm(1), thickness:mm(1)}
}
const seat = {
  axis:mm(10), shell:[0,9-chamber,17,2*chamber+2], skirt:[2,10-skirtRadius,4,2*skirtRadius],
  cavity:[6,10-chamber,6,2*chamber], pilot:[0,10-sleeveBore/2,2,sleeveBore], inlet:[1,10-skirtRadius,1,2*skirtRadius],
  boss:[5.5,10+chamber,6,2], bottom:[6,10+chamber-1,5,3],
  land:[4.5,10-pad/2,7.5,pad], exhaust:[4.5,10-exhaust/2,12.5,exhaust],
  volume:{x:mm(8),length:mm(4),axis:mm(10),inner:mm(6),outer:chamber},
  fill:{x:mm(1),y:mm(4),width:mm(1),height:mm(12),pressure:ambient}
} as const
const outletSpec = {axis:mm(7), shell:[0,0,10,14], throat:[0,7-throat.value/2,10,throat.value]} as const
const stroke = mm(150)
const cap = mm(24 + stroke + 9)
const spring = {fixedX:cap, movingX:mm(24), y:mm(6), radius:mm(1.25), freeLength:mm(cap-24+0.5), rate:ramRate}
const top = mm(10 - ramBore/2)
const cylinderSpec = {
  axis:mm(10), travel:{mass:ramMass,stroke,coil:spring,damping:NsPerM(0.35)},
  head:[21,top,3,ramBore], rod:[24,8,cap+10-24,4], shell:[0,0,cap,20], bore:[2,top,cap-2,ramBore],
  boss:[5.5,-0.5,6,4.5], feed:[6,-0.5,5,5], end:[cap,0,4,20], rodHole:[cap,8,4,4],
  upper:[cap-5,0,3,5], lower:[cap-5,15,3,5], fill:{x:mm(2),y:top,width:mm(19),height:ramBore,pressure:ambient}
} as const
const probes = {
  Exhaust:flux({x:mm(155), y:mm(76.5), height:mm(11)}),
  Delivery:flux({x:mm(124), y:mm(80.5), height:mm(3)}),
  TopFlex:lipOpening(probePath.top), LowerFlex:lipOpening(probePath.lower),
  UpperFlow:lipFlow(probePath.top), LowerFlow:lipFlow(probePath.lower),
  PadShear:shearOffset(probePath.core), Refill:refillRate(),
  Upper:annulusPressure(Tap.Upper), Around:annulusPressure(Tap.Middle), Lower:annulusPressure(Tap.Lower),
  AroundFlow:annulusFlow()
}

// Construction
function feature(id:PartID, [x,y,w,h]:BoxMM) {
  return rectangle(mm(w),mm(h)).at(mm(x),mm(y)).name(id)
}
function sleeveHalf(side: Side) {
  const s = sleeveLayout
  const upper = side === Side.Top
  const y = upper ? s.top : s.bottom
  return assembly(upper ? PartID.Upper : PartID.Lower).add(
    feature(PartID.Barrel,[s.barrelX,y.barrel,s.barrelLength,s.barrelWall]),
    feature(PartID.Collar,[s.barrelX,y.rim,s.frontWidth,s.collarWall]),
    feature(PartID.FrontSeal,[s.barrelX,y.seal,s.frontWidth,s.sealHeight]),
    feature(PartID.MiddleSeal,[s.middleX,y.seal,s.middleWidth,s.sealHeight]),
    feature(PartID.Rim,[s.rearX,y.rim,s.rearWidth,s.sealHeight]),
    feature(PartID.RearSeal,[s.rearX,y.seal,s.rearWidth,s.sealHeight])
  )
}
const sleeve = slide(PartID.Sleeve,actuator).add(sleeveHalf(Side.Top),sleeveHalf(Side.Bottom))
const valve = valveRoot.revolve(valveSpec.axis,{
  ports:[PartID.SupplyPorts,PartID.PilotPorts,PartID.Feed], vertical:[PartID.Riser], bridge:valveSpec.bridge
}).add(feature(PartID.Core,valveSpec.core))
  .subtract(feature(PartID.Inlet,valveSpec.inlet), feature(PartID.Delivery,valveSpec.delivery))
  .add(feature(PartID.Riser,valveSpec.riser))
  .subtract(feature(PartID.Feed,valveSpec.feed), feature(PartID.SupplyPorts,valveSpec.supplyPorts),
    feature(PartID.PilotPorts,valveSpec.pilotPorts))
  .add(sleeve)

const tank = tankRoot.revolve(tankSpec.axis,{ports:[PartID.Neck],vertical:[PartID.Boss]})
  .add(circle(tankSpec.outer).at(tankSpec.left,tankSpec.axis).name(PartID.LeftDome),
    circle(tankSpec.outer).at(tankSpec.right,tankSpec.axis).name(PartID.RightDome),
    feature(PartID.Shell,tankSpec.shell))
  .subtract(circle(radius).at(tankSpec.left,tankSpec.axis).name(PartID.LeftEnd),
    circle(radius).at(tankSpec.right,tankSpec.axis).name(PartID.RightEnd),
    feature(PartID.Storage,tankSpec.storage))
  .add(feature(PartID.Boss,tankSpec.boss)).subtract(feature(PartID.Neck,tankSpec.neck))
  .fill(PartID.Supply,tankSpec.fill).generator(PartID.Supply,tankSpec.generator)
const tube = tubeRoot.revolve(tubeSpec.axis)
  .add(feature(PartID.Upper,tubeSpec.upper),feature(PartID.Lower,tubeSpec.lower))

function lip(side:Side) {
  const points = wing.points.map(([x,d]):[Length,Length] => [mm(x), mm(seat.axis + side*(pad/2+d))])
  const id = side === Side.Top ? PartID.TopLip : PartID.LowerLip
  return slide(id,{...travel,bond:{...bond,bendDegrees:wing.bendDegrees}}).add(polygon(points).name(PartID.Wing))
}
function stemBand(spec: typeof band.centre) {
  const strip = rectangle(band.size,band.size)
  return slide(spec.id,{...travel,stroke:band.stroke,backTravel:spec.backTravel,
    bond:{...bond,to:spec.parent,width:spec.width,thickness:spec.thickness}
  }).add(strip.at(band.x,mm(seat.axis-band.size-spec.inner)).name(PartID.Upper),
    strip.at(band.x,mm(seat.axis+spec.inner)).name(PartID.Lower))
}
const piston = slide(PartID.Piston,{...travel,damping:rimSpec.damping})
  .add(feature(PartID.TopRim,rimSpec.top),feature(PartID.LowerRim,rimSpec.lower))
const qev = qevRoot.revolve(seat.axis,{ports:[PartID.Bottom],vertical:[PartID.Boss]})
  .add(feature(PartID.Shell,seat.shell))
  .subtract(feature(PartID.SkirtBore,seat.skirt),feature(PartID.Cavity,seat.cavity),
    feature(PartID.Pilot,seat.pilot),feature(PartID.Inlet,seat.inlet))
  .add(feature(PartID.Boss,seat.boss)).subtract(feature(PartID.Bottom,seat.bottom))
  .add(feature(PartID.ExhaustSeat,seat.land)).subtract(feature(PartID.Exhaust,seat.exhaust))
  .annulus(seat.volume)
  .add(piston,lip(Side.Top),lip(Side.Bottom),stemBand(band.shoulder),stemBand(band.middle),stemBand(band.centre))
  .fill(PartID.Pilot,seat.fill)
const outlet = outletRoot.revolve(outletSpec.axis).add(feature(PartID.Sleeve,outletSpec.shell))
  .subtract(feature(PartID.Throat,outletSpec.throat))
const ram = slide(PartID.Ram,cylinderSpec.travel)
  .add(feature(PartID.Head,cylinderSpec.head),feature(PartID.Rod,cylinderSpec.rod))
const cylinder = cylinderRoot.revolve(cylinderSpec.axis,{
  ports:[PartID.Feed,PartID.Breather,PartID.UpperBreather],vertical:[PartID.Boss]
}).add(feature(PartID.Cylinder,cylinderSpec.shell)).subtract(feature(PartID.Bore,cylinderSpec.bore))
  .add(feature(PartID.Boss,cylinderSpec.boss)).subtract(feature(PartID.Feed,cylinderSpec.feed))
  .add(feature(PartID.EndCap,cylinderSpec.end)).subtract(feature(PartID.RodHole,cylinderSpec.rodHole),
    feature(PartID.UpperBreather,cylinderSpec.upper),feature(PartID.Breather,cylinderSpec.lower))
  .add(ram).fill(PartID.Barrel,cylinderSpec.fill)

const engine = createEngine().view(viewport).domain(domain)
engine.register(charge,target,refill,helium,shear,throat,ramRate,ramMass,...controls)
engine.scene([exterior,valve,tank,tube,qev,outlet,cylinder])
engine.measure(probes)
engine.pause()
