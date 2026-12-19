import assert from "node:assert/strict"
import {test} from "node:test"
import {readFileSync} from "node:fs"
import {metalBaseline,summarize} from "../../benchmarks/bench-v8-gpu.ts"
import {dawnBackend} from "../../sdk/WebGPUAdapter.ts"

test("V8 GPU benchmark reads each paired Metal trial regardless of order",()=>{
  const trials=metalBaseline()
  const summary=summarize(trials,"metal")
  assert.equal(summary.rate.toFixed(4),"0.1877")
  assert.equal(summary.needed.toFixed(2),"5.33")
  assert.equal(summary.wallMs.toFixed(2),"10.67")
  assert.equal(summary.gpuMs?.toFixed(2),"9.14")
  assert.throws(()=>summarize(trials.slice(1),"metal"),/six independent trials/)
  trials[0].results.find(r=>r.backend==="metal")!.airCalls++
  assert.throws(()=>summarize(trials,"metal"))
})

test("V8 GPU results require the full mesh, real adapter and both physical audio tracks",()=>{
  // Add the new instrumentation fields to the original recorded timings.
  const trials=metalBaseline()
  for (const t of trials) {
    const r=t.results.find(r=>r.backend==="webgpu")!
    r.adapter={backend:dawnBackend,vendor:"test",device:"test",architecture:"",description:"",isFallbackAdapter:false}
    r.trace={pressureSamples:r.steps,sourcePcmHz:48000,sourcePcmSamples:[2304,2304]}
  }
  assert.equal(summarize(trials,"webgpu").rate.toFixed(4),"0.1056")
  const row=trials[0].results.find(r=>r.backend==="webgpu")!
  row.cells=1610
  assert.throws(()=>summarize(trials,"webgpu"))
  row.cells=5218
  row.adapter={...row.adapter!,isFallbackAdapter:true}
  assert.throws(()=>summarize(trials,"webgpu"),/fallback/)
  row.adapter={...row.adapter,isFallbackAdapter:false}
  assert.ok(row.trace)
  row.trace.sourcePcmSamples.pop()
  assert.throws(()=>summarize(trials,"webgpu"))
})

test("V8 benchmark package contains both WGSL modules",()=>{
  for (const module of ["Exhaust","V8"]) {
    const url=new URL("../../engine/webgpu/"+module+".wgsl",import.meta.url)
    assert.match(readFileSync(url,"utf8"),/@compute/)
  }
})
