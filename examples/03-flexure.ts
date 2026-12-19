import { Axis, Mate, b, createEngine, PlaybackControl as Tool, u, type Infer, type Node3D } from "../sdk/index.ts"

const playbackUI={controls:[Tool.Details,Tool.Capture,Tool.Stress,Tool.Spectrum]} as const

// Drag the orange pad along Y. Increase the link count to refine the bend
// without changing the intended cantilever section or its overall reach.
export const controls = b.inputs({
  length: b.mm(180).range(150, 220),
  thickness: b.mm(7).range(4, 10),
  width: b.mm(20).range(12, 26),
  links: b.count(5).range(5, 8),
})
type Dimensions = Infer<typeof controls>
const SPAN = "span", BEND = "bend", ROOT = "root", TIP = "tip"
const clearance = 0.24, bendLimit = u.deg(24)
const clampLength = 34, clampHeight = 66, clampCorner = 5, mountingPitch = 42, boreRadius = 4
const padLength = 20, padHeight = 28, padCorner = 6, overhang = 3
const viscosity = 4e6 // Pa·s, illustrative Kelvin–Voigt bending viscosity
const rectangularSection = 12

// Illustrative polymer properties. Replace these with the measured grade.
export const blade = b.material({
  density: u.kgPerM3(1_250), youngsModulus: u.MPa(650), poissonsRatio: 0.4,
  yieldStrength: u.MPa(30), friction: 0.35, restitution: 0.1, color: "#354B63",
})
const mount = b.material({
  density: u.kgPerM3(2_700), youngsModulus: u.GPa(69), poissonsRatio: 0.33,
  yieldStrength: u.MPa(250), friction: 0.2, restitution: 0.1, color: "#A1B4C9",
})
const grip = b.material({ ...blade, color: "#FC772B" })

function name(index: number, count: number) {
  return index === count-1 ? TIP : SPAN + (index+1)
}

export function model({ length, thickness, width, links }: Dimensions) {
  const interval = length/links
  const depth = width + 2*overhang
  const bores = b.circle(boreRadius).grid(1,2,0,mountingPitch)
  const clamp = b.rect(clampLength,clampHeight).round(clampCorner).cut(bores)
    .extrude(depth).material(mount).at(-(clampLength+clearance)/2,0,-depth/2)
  const pad = b.rect(padLength,padHeight).round(padCorner)
    .extrude(depth).material(grip).at(length,0,-depth/2)

  // The small reliefs leave room for the neighbouring rigid sections to
  // rotate. The last section meets the flat side of the grip flush.
  const half = thickness/2
  const relief = half*Math.tan(bendLimit/2)
  const parts: Record<string,Node3D> = { clamp }
  for (let i=0; i<links; ++i) {
    const last = i===links-1
    const left = i*interval + clearance/2
    const right = last ? length-padLength/2 : (i+1)*interval-clearance/2
    const edge = last
      ? [[right,-half], [right,half]] as const
      : [[right-relief,-half], [right,0], [right-relief,half]] as const
    const section = b.poly([
      [left,0], [left+relief,-half], ...edge, [left+relief,half],
    ]).extrude(width).material(blade).on(-width/2)
    parts[name(i,links)] = last ? b.assembly({section,pad}) : section
  }
  return b.assembly(parts).resolve(p => [Mate.fix(p.clamp)])
}

export default function createFlexure() {
  return createEngine({
    controls, playbackUI, model,
    mechanism: (parts,{ length, thickness, width, links }) => {
      const interval = length/links
      const secondMoment = u.mm(width)*u.mm(thickness)**3/rectangularSection
      const joints = Array.from({length:links}, (_,i) => {
        // Integrate curvature between adjacent segment centres. The first
        // interval runs only from the clamp face to the first centre.
        const span = i===0 ? interval/2 : interval
        const limit = u.rad(bendLimit*span/interval)
        const from = i===0 ? parts.clamp : parts[name(i-1,links)]
        const to = parts[name(i,links)]
        return [i===0 ? ROOT : BEND+(i+1), b.joint.hinge(from,to,{
          axis:Axis.Z, pivot:[i*interval,0,0], limits:[u.rad(-limit),limit],
          damping:u.NmsPerRad(viscosity*secondMoment/u.mm(span)),
          flexure:b.flexure(blade,{width,thickness,length:span}),
        })] as const
      })
      return { joints:Object.fromEntries(joints) }
    },
  })
}
