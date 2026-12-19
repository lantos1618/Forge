import { Axis, Mate, b, createEngine, PlaybackControl as Tool, u, type Infer } from "../src/index.ts"

const playbackUI={controls:[Tool.Details,Tool.Capture,Tool.Stress,Tool.Pressure,Tool.Thermal,Tool.Audio,Tool.Spectrum]} as const

// A sealed gas charge expands against a guided steel coil. The front half
// of the barrel is cut away to show the piston, rod and spring. The chamber
// uses the full circular bore and assumes a perfect sliding seal.
const energy = [0, 1, 2, 4, 6] as const, duration = [10, 20, 40] as const
const heatLabel = " J", durationLabel = " ms", unheated = 0, initialDuration = 1
const charges = [1, 1.5, 2, 2.5, 3] as const
const rates = [1, 0.1, 0.02] as const
const initialCharge = 3, initialRate = 2
const rateLabel = "×"
const ambient = u.bar(1), temperature = 293.15, gamma = 1.4
const guideDamping = u.NsPerM(9)
const stroke = 30, springLength = 54, meanDiameter = 14
const wall = 3, capDepth = 5, pistonDepth = 8, clearance = 0.2
const rodRadius = 3.5, projection = 9, buttonRadius = 7, buttonDepth = 4
const footMargin = 12, footCorner = 4, holeRadius = 2.5
const boreControls = b.inputs({
  bore: b.mm(24).range(20, 30),
  initialLength: b.mm(28).range(20, 40),
  wireDiameter: b.mm(1.25).range(1, 1.5),
  turns: b.count(10).range(8, 12),
  playback: b.choice(rates.map(rate => rate + rateLabel), initialRate),
})
const aluminium = b.material({
  density:u.kgPerM3(2700), youngsModulus:u.GPa(69), poissonsRatio:0.33,
  yieldStrength:u.MPa(276), friction:0.15, restitution:0.1, color:"#AABCCF",
})
const mount = b.material({ ...aluminium, color:"#425977" })
const steel = b.material({
  density:u.kgPerM3(7850), youngsModulus:u.GPa(200), poissonsRatio:0.3,
  yieldStrength:u.MPa(250), friction:0.1, restitution:0.1, color:"#778DA8",
})
const springSteel = b.material({ ...steel, yieldStrength:u.MPa(1350), color:"#BC7B26" })
const pistonMaterial = b.material({ ...aluminium, color:"#159780" })
const buttonMaterial = b.material({ ...aluminium, color:"#F47832" })

export function model({ bore, initialLength }: Infer<typeof boreControls>) {
  const radius = bore/2, outside = radius + wall
  const holes = b.circle(holeRadius).grid(2, 2, 2*outside + footMargin, 2*radius)
  const foot = b.rect(2*(outside + footMargin), 2*outside).round(footCorner).cut(holes)
    .extrude(capDepth).material(mount).on(-capDepth)
  const face = b.circle(radius-clearance).extrude(pistonDepth).material(pistonMaterial).on(initialLength)
  const cutaway = b.rect(2*outside, outside).at(0, -outside/2)
  const barrel = b.circle(outside).cut(b.circle(radius)).cut(cutaway)
    .extrude(face.top + springLength).material(aluminium)
  const guide = b.circle(outside).cut(b.circle(rodRadius+clearance))
    .extrude(capDepth).material(mount).on(barrel.top)
  const rod = b.circle(rodRadius).extrude(guide.top + projection - face.top).material(steel).on(face.top)
  const button = b.circle(buttonRadius).extrude(buttonDepth).material(buttonMaterial).on(rod.top)
  const cylinder = b.assembly({foot,barrel,guide})
  const piston = b.assembly({face,rod,button})
  return b.assembly({ cylinder, piston }).resolve(({cylinder}) => [Mate.fix(cylinder)])
}

// Optional prescribed heat input to the same sealed charge.
export default function createPneumatic() {
  const controls = b.inputs({
    chargeBarAbs:b.choice(charges.map(String), initialCharge),
    heat:b.choice(energy.map(value=>value+heatLabel), unheated),
    pulse:b.choice(duration.map(value=>value+durationLabel), initialDuration),
    ...boreControls,
  })
  return createEngine({
    controls, playbackUI, model: settings => model(settings),
    mechanism: ({cylinder, piston}, settings) => {
      const {bore, initialLength, turns, wireDiameter, playback} = settings
      const {barrel,foot}=cylinder.parts
      const chamber = b.chamber({
        base:[0,0,0], sliceNormal:Axis.NegY,
        housing:b.housing(barrel.mat!,{radiusMM:bore/2, thicknessMM:wall, lengthMM:barrel.depth,
          capMM:foot.depth, capMaterial:foot.mat}),
        bore, initialLength, temperature, gamma, backPressure:ambient,
        pressure:u.bar(charges[settings.chargeBarAbs]),
        heatJ:energy[settings.heat], heatDuration:u.ms(duration[settings.pulse]),
      })
      const spring = b.coil(springSteel, { wireDiameter, meanDiameter, turns, freeLength:springLength })
      return {
        timeScale: rates[playback],
        joints: {
          stroke: b.joint.slide(cylinder, piston, {
            axis:Axis.Z, limits:[0,stroke], damping:guideDamping, chamber,
          }),
        },
        coils: {
          returnSpring: spring.between(piston, [0,0,piston.parts.face.top],
            cylinder, [0,0,cylinder.parts.guide.bottom]),
        },
      }
    },
  })
}
