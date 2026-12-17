import assert from "node:assert/strict"
import { test } from "node:test"
import createLever from "../examples/lever.ts"
import { b, u, definePlugin, type Mechanism, type MeshPart } from "../src/index.ts"
import { session } from "../viewer.ts"

const START = [0,90] as const
const PULL = [60,70] as const
const MISS = 36
const LIMIT = 12
const FULL = 30
const RATE = 220
const SPRING_LENGTH = 58
const HELD = u.ms(600)
const RETURN = u.ms(500)
const SAMPLE = u.ms(30)
const TOLERANCE = 1e-7
const TOOL = "check-pose", ASSEMBLY_EXPORT = "3mf"
const GRIP = "grip", SLIDER = "carriage"
const XYZ = 3

function near(actual: number, expected: number) {
  assert.ok(Math.abs(actual-expected)<TOLERANCE, actual+" differs from "+expected)
}
function held(live: Mechanism) {
  live.grab(START)
  live.drag(PULL)
  live.step(HELD)
  return live.step(SAMPLE)
}

test("material and geometry drive the live hinge, contact force and return", () => {
  const engine = createLever()
  const live = engine.mechanism!
  const { parameters: p, springStart, springEnd } = live.description
  near(live.state().gap, u.mm(engine.settings.clearance))
  near(p.mass, engine.resolve().bodies.carriage.mass)
  near(p.mass, 2700*u.mm(25)**2*u.mm(13))
  near(springEnd[0]-springStart[0], SPRING_LENGTH)
  assert.ok(p.inertia > 0)
  const compressed = held(live)
  assert.ok(compressed.travel > u.mm(FULL-1) && compressed.travel < u.mm(FULL))
  near(compressed.gap, 0)
  near(compressed.contactForce, RATE*compressed.travel)
  near(compressed.contactForce, -compressed.springForce)
  near(compressed.contactTorque, -compressed.grabTorque)
  live.release()
  const returning = live.step(u.ms(5))
  assert.ok(returning.velocity<0 && returning.angularVelocity>0)
  live.step(RETURN)
  const free = live.step(SAMPLE)
  near(free.travel, 0)
  near(free.contactForce, 0)
  near(free.springForce, 0)
  assert.ok(free.gap > 0)
  live.reset()
  near(live.state().angle, 0)
  engine.set({gripReach:110})
  assert.ok(engine.mechanism!.description.parameters.inertia > p.inertia)
})

test("changing clearance and stroke alters actual contact and limits", () => {
  const engine = createLever()
  engine.set({ clearance:MISS })
  const free = held(engine.mechanism!)
  assert.ok(free.angle < 0 && free.gap > 0)
  near(free.contactForce, 0)
  near(free.travel, 0)
  engine.set({ clearance:3, stroke:LIMIT })
  const atStop = held(engine.mechanism!)
  near(atStop.travel, u.mm(LIMIT))
  near(atStop.springForce, -RATE*u.mm(LIMIT))
  assert.ok(atStop.contactForce > -atStop.springForce)
  assert.throws(() => engine.mechanism!.step(u.ms(0)), /duration/)
  const {frame,lever} = engine.resolve().parts
  assert.throws(() => b.joint.hinge(frame, lever, {pivot:START,limits:[u.deg(1),u.deg(2)]}), RangeError)
})

test("the viewer supplies the resolved mechanism and tools receive its current pose", async () => {
  const engine = createLever()
  const initial = engine.mesh()
  let output: readonly MeshPart[] = []
  const worker = session(engine,[definePlugin({
    id:TOOL, label:TOOL, scope:"assembly",
    run: ({parts}) => { output=parts; return TOOL },
  })])
  const scene = await worker({})
  assert.ok("mechanism" in scene)
  assert.deepEqual(scene.mechanism, engine.mechanism!.description)
  const pose = held(engine.mechanism!)
  const relaxed = await worker({tool:ASSEMBLY_EXPORT})
  const compressed = await worker({tool:ASSEMBLY_EXPORT,pose})
  assert.ok("data" in relaxed && "data" in compressed)
  assert.notEqual(relaxed.data, compressed.data)
  await worker({tool:TOOL,pose})
  assert.equal(output.length, initial.length)
  for (const [i,solid] of initial.entries()) {
    const end = solid.path.at(-1)
    for (const key of ["edges","triangles"] as const) {
      const input = solid[key], result = output[i][key]
      for (let j=0; j<input.length; j+=XYZ) {
        const x=input[j], y=input[j+1]
        if (end===SLIDER) near(result[j], x+pose.travel)
        else if (end===GRIP) {
          near(result[j], x*Math.cos(pose.angle)-y*Math.sin(pose.angle))
          near(result[j+1], x*Math.sin(pose.angle)+y*Math.cos(pose.angle))
        } else if (solid.path[0]==="frame") near(result[j], x)
        near(result[j+2],input[j+2])
      }
    }
  }
  await assert.rejects(worker({tool:TOOL,pose:{...pose,travel:Infinity}}), /angle and travel/)
  assert.deepEqual(engine.mesh(),initial)
})
