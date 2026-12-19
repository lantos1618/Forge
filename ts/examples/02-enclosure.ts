import { b, u, Axis, Mate, Integrator, Analysis, createEngine, PlaybackControl as Tool, runMode, type Infer } from "../src/index.ts"

const border = 10
const slotY = -8
const releaseAt = u.mm(18)
const driveControl = "driveN", defaultDrive = 45, maxDrive = 100
const liveControls = [driveControl] as const
const minimumSafety = 2.5
const maximumDeflection = u.mm(0.25)
const stopLength = 24
const stopWidth = 8
const mmPerMeter = 1000
const gramsPerKg = 1000

const playbackUI={
  controls:[Tool.Details,Tool.Peak,Tool.Spectrum],
  panels:[{title:"Slide drive",inputs:[driveControl],readouts:[{field:"mm",label:"Travel",unit:"mm",digits:2}]}],
} as const

export const Controls = b.inputs({
  runMode,
  [driveControl]: b.count(defaultDrive, 0, maxDrive),
  width: b.mm(80).range(40, 200),
  height: b.mm(50).range(42, 150),
  thickness: b.mm(3).range(1, 10),
  holeRadius: b.mm(2).range(1, 4),
  travel: b.mm(20).range(0, 40),
  stopThickness: b.mm(4).range(0.5, 8),
})
export type Settings = Infer<typeof Controls>

export const Aluminium6061 = b.material({
  density: u.kgPerM3(2700), youngsModulus: u.GPa(68.9), poissonsRatio: 0.33,
  yieldStrength: u.MPa(276), friction: 0.42, restitution: 0.2, color: "#a8b5c2",
})
const Rubber = b.material({
  density: u.kgPerM3(950), youngsModulus: u.MPa(50), poissonsRatio: 0.48,
  yieldStrength: u.MPa(15), friction: 0.85, restitution: 0.6, damping: 1.3, color: "#109888",
})

const slot = b.rect(16, 4).round(2).at(0, slotY)
const handle = b.rect(24, 8).add(b.circle(4).at(12, 0).symX())
  .extrude(6).material(Rubber).at(0, 4)
const mountHole = b.circle(1.5).at(2.5, 15)
const bracket = b.poly([[0, 0], [30, 0], [30, 5], [5, 5], [5, 30], [0, 30]])
  .cut(mountHole).extrude(4).material(Aluminium6061).expose({ mountHole })

export function enclosure({ width, height, thickness, travel, holeRadius, stopThickness }: Settings) {
  const mounts = b.circle(holeRadius).grid(2, 2, width - border, height - border)
  const opening = b.rect(width - 2 * border, height - 2 * border)
  const frame = b.rect(width, height).cut(opening).cut(mounts)
    .extrude(thickness).material(Aluminium6061).expose({ mounts })
  const plate = opening.cut(slot).extrude(thickness).material(Aluminium6061)
  const cover = b.assembly({ plate, handle: handle.on(plate.top) })
  // Test the sampled load separately on an axial stop coupon.
  const stop = b.rect(stopLength, stopWidth).at(width, 0).extrude(stopThickness).material(Aluminium6061)
  return b.assembly({ frame, cover, left: bracket, right: bracket.flipX(), stop })
    .resolve(p => [
      Mate.fix(p.frame), Mate.fix(p.stop),
      Mate.flush(p.left.faces.back, p.frame.faces.front),
      Mate.flush(p.left.faces.left, p.frame.faces.left),
      Mate.flush(p.left.faces.bottom, p.frame.faces.bottom),
      Mate.flush(p.right.faces.back, p.frame.faces.front),
      Mate.flush(p.right.faces.right, p.frame.faces.right),
      Mate.flush(p.right.faces.bottom, p.frame.faces.bottom),
      Mate.coplanar(p.cover.parts.plate.faces.back, p.frame.faces.back),
      Mate.flush(p.cover.parts.plate.faces.bottom, p.frame.faces.top),
    ])
    .joints(p => ({
      coverSlide: b.joint.slide(p.frame, p.cover, {
        axis: Axis.X, limits: [0, travel], damping: u.NsPerM(0.35),
        spring: { rate: u.NPerM(80), freeLength: u.mm(30) },
      }),
      leftWeld: b.joint.fixed(p.frame, p.left),
      rightWeld: b.joint.fixed(p.frame, p.right),
    }))
}

export const SlideSim = b.physics(enclosure, {
  integrator: Integrator.XPBD, step: u.ms(1), substeps: 4,
  scenario(sim) {
    const slide = sim.joints.coverSlide
    slide.drive({ force: u.N(defaultDrive), forceControl: driveControl,
      until: s => s.position >= releaseAt || s.peakReactionForce > 0 })
    sim.then(() => slide.release())
    sim.record({ duration: u.s(1.5), trackPeakReactionForces: true })
  },
})

export const StopStress = b.stress(enclosure, {
  analysis: Analysis.LinearStatic, targetSafetyFactor: minimumSafety, resolution: 4,
  bar: parts => parts.stop, force: SlideSim.peakLoads,
})
export const Lightweight = b.optimize({
  controls: Controls, vary: ["stopThickness"],
  minimize: ctx => ctx.model.mass,
  require: ctx => [
    ctx.stress(StopStress).passed,
    ctx.stress(StopStress).maxDisplacement <= maximumDeflection,
  ],
})
export const createEnclosure = () => Object.assign(createEngine({
  controls: Controls, playbackUI, model: enclosure, physics: SlideSim, stress: { stop: StopStress },
}), { liveControls })
export default createEnclosure

if (import.meta.main) {
  const engine = createEnclosure()
  const resolved = engine.resolve()
  const motion = await engine.physics.run()
  const initial = await engine.stress.stop.solve()
  const best = await engine.optimize(Lightweight)
  engine.set(best.settings)
  const optimized = await engine.stress.stop.solve()
  console.table({
    degreesOfFreedom: resolved.degreesOfFreedom,
    coverGrams: resolved.bodies.cover.mass * gramsPerKg,
    travelMm: motion.position * mmPerMeter,
    peakReactionN: motion.peakReactionForce,
    initialSafetyFactor: initial.safetyFactor,
    stopThicknessMm: best.settings.stopThickness,
    optimizedSafetyFactor: optimized.safetyFactor,
    evaluations: best.evaluations,
  })
}
