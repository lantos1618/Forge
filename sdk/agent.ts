import { once } from "node:events"
import { availableParallelism } from "node:os"
import { pathToFileURL } from "node:url"
import { parseArgs } from "node:util"
import { Worker } from "node:worker_threads"

const WORKER = new URL("./AgentWorker.ts", import.meta.url)
const EXAMPLE = new URL("../examples/02-enclosure.ts", import.meta.url)
const DEFAULT_JOBS = Math.min(4, availableParallelism())
const MAX_JOBS = 64
const LOG_STREAMS = 2 // Worker stdout and stderr both feed the diagnostic stream.
const MAX_INPUT_BYTES = 64 * 1024
const LF = 10
const UTF8 = "utf8"
const BAD_JOBS = `--jobs must be an integer from 1 to ${MAX_JOBS}`
const LOST_WORKER = "CAD worker exited unexpectedly"
const BROKEN_PIPE = "EPIPE"

// A single shared async iterator. Only workers with an empty slot ask for a
// line. Discard oversized rows through the delimiter without buffering them.
async function* requests() {
  const buffer = Buffer.allocUnsafe(MAX_INPUT_BYTES)
  let length = 0
  function line() {
    const text = length > MAX_INPUT_BYTES ? null : buffer.toString(UTF8, 0, length).trim()
    length = 0
    return text
  }
  for await (const chunk of process.stdin) {
    let start = 0
    while (start < chunk.length) {
      const end = chunk.indexOf(LF, start)
      const stop = end < 0 ? chunk.length : end
      if (length + stop - start <= MAX_INPUT_BYTES) chunk.copy(buffer, length, start, stop)
      length += stop - start
      if (end < 0) break
      const row = line()
      if (row !== "") yield row
      start = end + 1
    }
  }
  if (length) {
    const row = line()
    if (row !== "") yield row
  }
}

async function consume(worker: Worker, input: ReturnType<typeof requests>) {
  await once(worker, "message") // Model loaded. Propagate startup failures even on empty stdin.
  for (;;) {
    const row = await input.next()
    if (row.done) return
    const reply = once(worker, "message")
    worker.postMessage(row.value)
    const [text] = await reply
    // An entire reply is a single write. Wait for its callback even when
    // another worker's large response has already filled the output pipe.
    await new Promise<void>((resolve, reject) =>
      process.stdout.write(text, error => error ? reject(error) : resolve()))
  }
}

async function run() {
  const { values } = parseArgs({ options: { jobs: { type: "string" }, model: { type: "string" } } })
  const jobs = Number(values.jobs ?? DEFAULT_JOBS)
  if (!Number.isInteger(jobs) || jobs < 1 || jobs > MAX_JOBS) throw new Error(BAD_JOBS)
  const model = values.model === undefined ? EXAMPLE : pathToFileURL(values.model)
  process.stderr.setMaxListeners(process.stderr.getMaxListeners() + jobs*LOG_STREAMS)
  const input = requests()
  const pool: Worker[] = []
  try {
    const tasks = Array.from({ length: jobs }, () => new Promise<void>((resolve, reject) => {
      const worker = new Worker(WORKER, { workerData: model.href, stdout: true })
      pool.push(worker)
      worker.stdout.pipe(process.stderr, { end: false })
      worker.once("error", reject)
      worker.once("exit", code => reject(new Error(`${LOST_WORKER} (${code})`)))
      consume(worker, input).then(resolve, reject)
    }))
    await Promise.all(tasks)
  } finally {
    process.stdin.destroy()
    await Promise.all(pool.map(worker => worker.terminate()))
  }
}

// A downstream reader such as head may close the output pipe early.
process.stdout.on("error", error => {
  if (error.code !== BROKEN_PIPE) throw error
})
try {
  await run()
} catch (error) {
  if ((error as NodeJS.ErrnoException)?.code !== BROKEN_PIPE) {
    console.error(error instanceof Error ? error.message : error)
    process.exitCode = 1
  }
}
