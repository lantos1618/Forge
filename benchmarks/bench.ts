import { performance } from "node:perf_hooks"
import { createEnclosure, Lightweight } from "../examples/02-enclosure.ts"

const warmup = 3
const samples = 25
const microsecondsPerMs = 1000
const csvHeader = "workload,samples,p50_us,p95_us,checksum"
const workload = {
  resolve: "api_build_resolve",
  slide: "api_slide_1500x4",
  pipeline: "api_enclosure_slide_stop_optimize",
}
const invalidOutput = "Nonfinite benchmark output"

async function measure(name: string, prepare: () => () => number | Promise<number>) {
  const times: number[] = []
  let checksum = 0
  for (let i = -warmup; i < samples; i++) {
    const run = prepare()
    const start = performance.now()
    const value = await run()
    const elapsed = performance.now() - start
    if (!Number.isFinite(value)) throw new Error(invalidOutput)
    if (i >= 0) {
      times.push(elapsed * microsecondsPerMs)
      checksum += value
    }
  }
  times.sort((a, b) => a - b)
  const quantile = (p: number) => times[Math.ceil(samples * p) - 1].toFixed(3)
  console.log([name, samples, quantile(0.50), quantile(0.95), checksum].join(","))
}

console.log(csvHeader)
await measure(workload.resolve, () => () => createEnclosure().resolve().mass)
await measure(workload.slide, () => {
  const engine = createEnclosure()
  engine.resolve()
  return async () => (await engine.physics.run()).peakReactionForce
})
await measure(workload.pipeline, () => async () => (await createEnclosure().optimize(Lightweight)).objective)
