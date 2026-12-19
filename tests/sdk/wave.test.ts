import assert from "node:assert/strict"
import { test } from "node:test"
import { waveBenchmark } from "../../sdk/index.ts"

const COARSE=200, FINE=800
const TOLERANCE=1e-10
const REFERENCE_END=0.2

test("the 1D benchmark transmits independent fields and open-boundary balances", () => {
  const coarse=waveBenchmark({cells:COARSE}), fine=waveBenchmark({cells:FINE})
  const inert=waveBenchmark({cells:FINE,reactive:false})
  assert.deepEqual(fine.frames[0],inert.frames[0])
  for (const {mass,energy,frames} of [fine,inert]) {
    for (const b of [mass,energy]) assert.ok(Math.abs(b.final-b.initial-b.netInflow)<TOLERANCE)
    for (const f of frames) {
      assert.equal(f.pressure.length,FINE)
      assert.equal(f.reacted.length,FINE)
      assert.ok(f.pressure.every(v=>Number.isFinite(v) && v>0))
      assert.ok(f.reacted.every(v=>v>=0 && v<=1))
    }
  }
  const front=fine.frames.at(-1)!.front
  assert.ok(Math.abs(front-REFERENCE_END)<Math.abs(coarse.frames.at(-1)!.front-REFERENCE_END))
  assert.ok(front>inert.frames.at(-1)!.front)
  assert.throws(()=>waveBenchmark({cells:1 as typeof FINE}))
  assert.throws(()=>waveBenchmark({reactive:0 as unknown as boolean}))
})
