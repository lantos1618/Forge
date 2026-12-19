import { Axis, Mate, b, createEngine, PlaybackControl as Tool, u, type Infer } from "../src/index.ts"

const playbackUI={controls:[Tool.Details,Tool.Capture,Tool.Stress,Tool.Spectrum]} as const

// Edit the dimensions here, or use Forge's live dimensions in millimetres.
// The guided coil acts between two seats. The slide only guides the carriage.
const methods = ["beam","quick"] as const
const seatSpacing = 58
export const controls = b.inputs({
  springModel: b.choice(["Beam","Quick"]),
  wireDiameter: b.mm(0.7).range(0.45, 1.2),
  meanDiameter: b.mm(10).range(8, 11),
  turns: b.count(10).range(6, 18),
  freeLength: b.mm(seatSpacing).range(42, 70),
  gripReach: b.mm(90).range(77, 110),
  pinReach: b.mm(52).range(49, 55),
  leverLift: b.mm(0).range(0, 12),
  clearance: b.mm(3).range(0, 36),
  stroke: b.mm(30).range(5, 35),
  pinRadius: b.mm(6).range(4, 8),
})
const railDamping = u.NsPerM(2.7)
const pivotDamping = u.NmsPerRad(0.0018)
const angleLimits = [u.deg(-42), u.deg(6)] as const
const pivot = [0, 0, 0] as const
const guideY = 47
const sliderWidth = 25, sliderHeight = 25, sliderDepth = 13
const plateBottom = -16, plateLeft = -21, plateMargin = 17
const plateDepth = 5, railWidth = 4, railHeight = 8
const runningClearance = 0.12
const sliderBase = plateDepth + runningClearance
const armWidth = 9, armDepth = 5
const pinLength = sliderDepth + runningClearance - railHeight
const pinBore = 3, gripRadius = 9, gripDepth = 12, seatWidth = 8
const capRadius = 6, capDepth = 2, hubRadius = 8
const plateCorner = 8, railCorner = 1
const mountingOffset = 7, mountingRadius = 2.4
const steel = b.material({
  density: u.kgPerM3(7_850), youngsModulus: u.GPa(200), poissonsRatio: 0.3,
  yieldStrength: u.MPa(250), friction: 0.1, restitution: 0.12, color: "#53657a",
})
// Illustrative elastic properties and yield threshold, editable for your wire grade.
const springSteel = b.material({ ...steel, yieldStrength:u.MPa(1350), color:"#BC7B26" })
const aluminium = b.material({
  density: u.kgPerM3(2_700), youngsModulus: u.GPa(69), poissonsRatio: 0.33,
  yieldStrength: u.MPa(276), friction: 0.1, restitution: 0.12, color: "#b3c2cf",
})
const blue = b.material({ ...aluminium, color: "#216ee0" })
const teal = b.material({ ...aluminium, color: "#159780" })
const gripMaterial = b.material({
  density: u.kgPerM3(1_180), youngsModulus: u.MPa(40), poissonsRatio: 0.48,
  yieldStrength: u.MPa(10), friction: 0.8, restitution: 0.3, color: "#f47832",
})

export function model({ gripReach, pinReach, pinRadius, clearance, leverLift }: Infer<typeof controls>) {
  const armBase = sliderBase + sliderDepth + runningClearance + leverLift
  const left = pinRadius + clearance
  const seatX = left + sliderWidth + seatSpacing
  const width = seatX + seatWidth + plateMargin - plateLeft
  const height = gripReach + plateMargin - plateBottom
  const holes = b.circle(mountingRadius).grid(2, 2, width - 2*mountingOffset, height - 2*mountingOffset)
  const plate = b.rect(width, height).round(plateCorner).cut(holes)
    .extrude(plateDepth).material(aluminium).at(plateLeft + width/2, plateBottom + height/2)
  const seat = b.rect(seatWidth, sliderHeight).extrude(sliderDepth).material(steel)
    .at(seatX + seatWidth/2, guideY, plateDepth)
  const railSpan = seatX - left + seatWidth
  const rails = b.rect(railSpan, railWidth).round(railCorner).grid(1, 2, 0, sliderHeight + railWidth + 2*runningClearance)
    .extrude(railHeight).material(steel).at(left + railSpan/2, guideY, plateDepth)
  const axle = b.circle(pinBore).extrude(armBase + armDepth + runningClearance - plateDepth).material(steel).on(plateDepth)
  const cap = b.circle(capRadius).extrude(capDepth).material(steel).on(axle.top)
  const frame = b.assembly({ plate, rails, seat, axle, cap })

  const arm = b.rect(armWidth, gripReach).at(0, gripReach/2)
    .add(b.circle(hubRadius)).add(b.circle(armWidth/2).at(0, gripReach)).cut(b.circle(pinBore + runningClearance))
    .extrude(armDepth).material(blue).on(armBase)
  const pin = b.circle(pinRadius).extrude(pinLength).material(steel).at(0, pinReach, armBase - pinLength)
  const grip = b.circle(gripRadius).extrude(gripDepth).material(gripMaterial).at(0, gripReach, arm.top)
  const lever = b.assembly({ arm, pin, grip })
  const carriage = b.rect(sliderWidth, sliderHeight).extrude(sliderDepth)
    .material(teal).at(left + sliderWidth/2, guideY, sliderBase)

  return b.assembly({ frame, carriage, lever }).resolve(p => [Mate.fix(p.frame)])
}

export default function createLever() {
  return createEngine({
    controls, playbackUI, model,
    mechanism: ({ frame, lever, carriage }, { stroke, pinRadius, clearance, springModel, wireDiameter, meanDiameter, turns, freeLength }) => {
      const start = pinRadius + clearance + sliderWidth
      const z = sliderBase + sliderDepth/2
      const spring = b.coil(springSteel, {
        wireDiameter, meanDiameter, turns, freeLength, method:methods[springModel],
      })
      return {
        joints: {
          pivot: b.joint.hinge(frame, lever, { pivot, axis: Axis.Z, limits: angleLimits, damping: pivotDamping }),
          guide: b.joint.slide(frame, carriage, {
            axis: Axis.X, limits: [0, stroke], damping: railDamping,
          }),
        },
        coils: {
          returnSpring: spring.between(carriage,[start,guideY,z],frame,[start+seatSpacing,guideY,z]),
        },
      }
    },
  })
}
