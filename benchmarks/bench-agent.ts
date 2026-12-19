import assert from "node:assert/strict"
import { spawn } from "node:child_process"
import { once } from "node:events"
import { createInterface } from "node:readline"
import { fileURLToPath } from "node:url"

const CLI = fileURLToPath(new URL("../sdk/agent.ts", import.meta.url))
const JOBS = 1_200, SERIAL = 1, PARALLEL = 4
const MIN_WIDTH = 60, WIDTH_COUNT = 100
const MS_PER_SECOND = 1_000
const HEADER = "workers,completed,first_reply_ms,elapsed_ms,jobs_per_second"
const NEWLINE = "\n"
const input = Array.from({ length: JOBS }, (_, id) => JSON.stringify({
  id, op: "stress", study: "stop", values: { width: MIN_WIDTH + id % WIDTH_COUNT },
})).join(NEWLINE) + NEWLINE

async function measure(workers: number) {
  const results = new Map<number, unknown>()
  let first: number | undefined
  const start = performance.now()
  const child = spawn(process.execPath, [CLI, "--jobs", String(workers)], { stdio: ["pipe", "pipe", "inherit"] })
  const closed = once(child, "close")
  const replies = createInterface({ input: child.stdout })
  child.stdin.end(input)
  try {
    for await (const line of replies) {
      first ??= performance.now() - start
      const { id, ok, result, error } = JSON.parse(line)
      assert.ok(ok && Number.isFinite(result?.maxVonMises), error ?? `Invalid result for job ${id}`)
      assert.ok(Number.isSafeInteger(id) && id >= 0 && id < JOBS && !results.has(id), `Unexpected id ${id}`)
      results.set(id, result)
    }
    const [status] = await closed
    const elapsed = performance.now() - start
    assert.equal(status, 0)
    assert.equal(results.size, JOBS)
    const rate = JOBS * MS_PER_SECOND / elapsed
    return { results, row: [workers, results.size, first!.toFixed(2), elapsed.toFixed(2), rate.toFixed(1)] }
  } finally {
    if (child.exitCode === null) child.kill()
  }
}

const serial = await measure(SERIAL)
const parallel = await measure(PARALLEL)
for (const [id, result] of serial.results)
  assert.deepEqual(parallel.results.get(id), result, `Result mismatch for job ${id}`)

console.log(HEADER)
for (const run of [serial, parallel]) console.log(run.row.join(","))
