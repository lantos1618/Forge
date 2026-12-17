# Stream CAD jobs to Forge

Keep one process open while an agent explores different dimensions. Send one JSON object per line and consume results as soon as they finish. Each job starts from the model's defaults. Match responses by `id`, since independent jobs may complete in any order.

## Start a session

Use Node 24, npm, Make and a C++20 compiler. Run these commands from [ts](./).

```sh
npm ci
npm run build
node agent.ts --jobs 2
```

The default model is the [enclosure](examples/enclosure.ts). Paste the following lines into the process. You can keep sending jobs after a reply. Close stdin to finish.

```jsonl
{"id":"catalog","op":"describe"}
{"id":"wide","op":"resolve","values":{"width":120}}
{"id":"short","op":"physics","values":{"travel":15}}
{"id":"path","op":"trace","maxSamples":2048,"values":{"travel":15}}
{"id":"thin","op":"stress","study":"stop","values":{"travel":15,"stopThickness":1}}
{"id":"frame","op":"tool","tool":"stl","part":0,"values":{"width":120}}
```

For npm, use `npm run --silent agent -- --jobs 2` so npm's command banner stays off stdout.

## Protocol

The input requires an `id` (string or safe integer) and an `op`. Give each job a distinct ID. Optional `values` maps control names to numbers in millimetres. Repeat a patch on every job that needs it. The CLI never applies an earlier job's settings to a later job.

| Operation | Request options | Successful result |
| --- | --- | --- |
| `describe` or `schema` | | Control names, bounds and values, available operations, physics support, stress study names, tools and indexed parts with assembly paths. |
| `resolve` | | Total `mass` in kg, geometric degrees of freedom, residual and named bodies. Each body has a mass in kg, translation in metres and a quaternion ordered w, x, y, z. |
| `physics` | | Guided motion summary. Position is in metres, velocity in m/s, forces in N and times in s. |
| `trace` | Optional `maxSamples`, integer 2–8192, default 2048 | Motion summary plus `samples`. Each sample includes `time`, position, velocity, spring and stop forces, and running peak reaction in SI units. |
| `stress` | Required `study` name | Static stress summary including force in N, peak von Mises stress in Pa, maximum displacement in metres, safety factor, pass flag and solver diagnostics. The nodal field stays in the worker. |
| `mesh` | Optional `solved` boolean | Scene with per-part `triangles` and `edges` as base64 Float32 buffers in world metres, packed xyz in native byte order. Triangles group three vertices and lines group two. `grams` is in g. |
| `tool` | Required `tool` ID, zero-based `part` for part tools, optional `solved` boolean | `data` contains base64 file bytes or `message` contains text. Discover the extension and scope with `describe`. |

For a model with physics, `solved: true` runs its motion study. The mesh response includes the final displacement in `motion.offset` in millimetres and the moving top-level names in `motion.names`. Apply that displacement to those meshes once. The tool operation already applies the displacement before export.

Each output line contains `{"id":…,"ok":true,"result":…}` or `{"id":…,"ok":false,"error":…}`. Malformed JSON, missing IDs and oversized requests get a null ID. A failed job leaves the stream usable. JSON represents nonfinite study values such as an infinite unloaded safety factor as null.

## Motion samples

Use `await engine.physics.trace(maxSamples)` in TypeScript or the `trace` operation above. Both run the native dynamics from the initial pose. Samples always include time zero and the final state. The stride in outer steps is `ceil(steps / (maxSamples - 1))`. The final interval can be shorter. A smaller budget skips intermediate observations, while drive checks and integration substeps still run at full frequency. The summary records the release time even if that tick falls between samples.

The default enclosure returns 1,501 states at 1 ms intervals, including its drive release at 4 ms. Use `physics` for just the final summary and peak load during large sweeps.

## Save binary output

The CLI leaves file naming to the caller. Decode one completed STL job into the current directory with this pipeline.

```sh
printf '%s\n' '{"id":1,"op":"tool","tool":"stl","part":0}' |
  node agent.ts --jobs 1 |
  node --input-type=module -e '
    import { readFileSync, writeFileSync } from "node:fs"
    const reply = JSON.parse(readFileSync(0, "utf8"))
    if (!reply.ok) throw new Error(reply.error)
    writeFileSync("frame.stl", Buffer.from(reply.result.data, "base64"), {flag: "wx"})
  '
```

## Parallelism and model code

- `--jobs N` sets the worker count from 1 to 64. The default is the smaller of four and Node's available CPU count. Each worker runs one request at a time and waits for its reply to flush before taking more input. Read stdout concurrently while writing large batches to avoid filling both pipes.
- The process reads UTF-8 lines up to 64 KiB each. Blank rows are skipped. Memory use still depends on the model and size of each result. Prefer `resolve` and `stress` for large sweeps and export the shortlisted designs.
- `--model ./path/to/design.ts` imports a **trusted local module** from the current working directory. Its default export is a zero-argument factory returning a fresh [engine](README.md). It can also export a `plugins` array. The module loads once per worker. Keep shared module state immutable to make results independent of scheduling.
- The model and plugins run with the process's permissions. Their logs go to stderr. Startup failures and worker crashes stop the process with a nonzero status. Track outstanding IDs if the caller needs to recover interrupted work.

## Compare one and four workers

After building the addon, run `node bench-agent.ts` from [ts](./). The benchmark sends the same 1,200 enclosure stop stress requests through two fresh CLI processes. Width cycles from 60 to 159 mm. Each job resolves the model, runs the slide and applies its peak reaction to the stop specimen.

The CSV reports completed jobs, time to the first complete reply, total elapsed time and completed jobs per wall second. Timing starts before process launch and ends at exit, including worker startup, native calculations, pipe transport and reply parsing. The benchmark checks every result against the single-worker run by ID before it prints timings. Repeat the command under similar system load to compare throughput. The measurement covers independent studies, with no viewport or file export.
