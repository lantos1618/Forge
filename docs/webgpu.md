# Forge on WebGPU

The [browser viewer](../web/) draws Forge assemblies with WebGPU. The [V8 solver](../engine/webgpu/) runs WGSL compute through [Dawn for Node](https://github.com/dawn-gpu/node-webgpu). The two devices are independent. You can keep the WebGPU viewport while switching the V8 between CPU, Metal and WebGPU.

## Run the viewer

Use Node 24, a C++20 compiler and a browser with hardware WebGPU enabled. For Windows use the x64 C++ tools from Visual Studio and CMake. For Linux use a recent GCC or Clang, CMake and a working Vulkan driver. Run these commands from a clean checkout.

```sh
npm ci
npm run build:portable
npm run web
```

Open [127.0.0.1:4173](http://127.0.0.1:4173/) in the browser on the same machine. Keep the terminal open. The [local server](../web/server.mjs) only accepts the ten numbered examples and their controls. It executes the checked-out TypeScript on your machine. It does not serve arbitrary paths or accept code from the page.

On a Mac use `npm run build` in place of `npm run build:portable` to include native Metal for side-by-side comparison. If you already have a current addon in `build/cad.node`, start with `npm run web`. The CMake target disables the Apple-specific parts of the C++ addon. WebGPU compute is still available through Node.

1. Choose **09 · V8 engine**. Under **Exhaust**, choose **3D coupled**, **WebGPU**, **Uniform** and **9.83 mm**. The default 64 mm tailpipes give 5,218 cells.
2. Press **Play**. Check the live panel for the actual solver. Adjust throttle or brake load and watch shaft speed and C1 exhaust pressure. The target rate is a request. The actual rate includes transport and browser scheduling.
3. Drag to orbit, Shift-drag to pan and scroll to zoom. Use **Assembly** to hide parts. Reset restarts with the current controls.

The web viewer covers live and static studies, camera controls, part visibility, pressure overlays and parameter edits. The macOS desktop retains its native renderer, project editor, full timeline, bakes, audio playback and spectrogram. The web V8 solver still generates the two physical outlet signals used in the tests.

Browser support and Node compute support can differ. The viewer needs a WebGPU browser even for a CPU simulation. If the default V8 compute device cannot start, the viewer announces a CPU fallback. A forced WebGPU benchmark raises an error if it cannot use a hardware adapter. The [Windows and Linux workflow](../.github/workflows/portable.yml) builds the native library and SDK and checks the Dawn import. GPU tests require a separate hardware run.

## What executes where

| Work | Execution |
|---|---|
| Model, parameter edits, control schedule, checkpoint and audio packaging | Shared Forge TypeScript SDK in Node |
| CAD geometry, Jolt and sparse pipe rasterization | C++20 addon |
| View, lighting, shadows, feature edges and gas display | Browser [WebGPU renderer](../web/renderer.js) and [WGSL](../web/viewport.wgsl) |
| Eight charges, combustion model, shaft, valve exchange and outlet samples | [V8 compute shader](../engine/webgpu/V8.wgsl) |
| Uniform 3D exhaust, CFL wave speed and mass and energy flux | [Exhaust compute shader](../engine/webgpu/Exhaust.wgsl) |
| Adaptive and two-rate V8 meshes | Existing CPU or native Metal path |
| Other studies | Existing solvers. Rendering a study in WebGPU does not change its physics backend. |

The [compute worker](../sdk/WebGPUWorker.ts) keeps one grid resident. Each gas step uses a control dispatch with one lane per cylinder followed by a parallel cell dispatch. The solver limits the step using the fastest wave speed. It keeps the original one-degree crank integration and both 48 kHz outlet clocks. The GPU can finish a request early or continue the same batch in another submission. A completed batch returns observations, the field and boundary exports to the SDK for checkpoints. Restoring a checkpoint rebuilds pressure and sound speed from conserved quantities on the GPU. A single exceptionally slow step beyond the bounded trace can use the CPU split path. The paired benchmark rejects any split step.

[Dawn](https://dawn.googlesource.com/dawn/+/refs/heads/main/README.md) can target Metal on macOS, D3D12 on Windows and Vulkan on Linux. Use the portable CPU solver as a reference and keep native Metal available on Macs. [OpenBLAS](https://www.openmathlib.org/OpenBLAS/) is a potential dependency for dense linear algebra. The current gas solver applies nonlinear fluxes across sparse neighbours. The [previous vector-add experiment](v8.md) found that splitting off a CBLAS call cost time. This build has no BLAS dependency.

## Full-resolution V8 comparison

Apple M2 Pro, macOS 26.6.2, Node 24.24.0, `webgpu` 0.6.2. Each GPU used 16 groups, a uniform 9.83 mm grid, 4,403 initial rpm, 97% throttle and a 15 N·m reference brake load. Each trial warmed up with six 2 ms requests and measured 24 more. GPU order alternated across six pairs. The double-precision CPU reference ran three times. [Raw trials](../benchmarks/results/v8-webgpu-m2-pro.jsonl) include settings, counters, traces compared and durations.

| Backend | Median real-time rate | Mean wall time per 2 ms request¹ | GPU time per request¹ |
|---|---:|---:|---:|
| Native Metal | 0.1877× | 10.67 ms | 9.14 ms |
| WebGPU through Dawn | 0.1056× | 18.94 ms | 14.70 ms |
| CPU | 0.0397× | 50.39 ms | — |

¹ Median of trial means. The worker clock includes solver submission, readback, audio processing, checkpointing and JSON. It excludes browser transport, rendering and audio output. GPU counters cover the native command buffer or WebGPU compute pass. Wait time overlaps GPU execution.

WebGPU delivered 56.3% of native Metal throughput and 2.66× CPU throughput here. Reaching real time would require about 9.5× the observed WebGPU rate. Both GPU paths advanced 1,352 crank degrees and 17,203 gas steps in the measured window. Across 48 ms, C1 gauge pressure differed by 1.11 Pa RMS and the two source traces by 0.00202% relative RMS over 4,608 matched samples. Final speed differed by less than 0.001 rpm. These comparisons check numerical agreement on this workload. They do not establish physical accuracy or predict performance on a Windows or Linux GPU.

### Reproduce

With a Metal-enabled Mac addon, run the pair below. Add `--webgpu-first` to reverse the measurement order. The comparison always uses native Metal as its reference.

```sh
node benchmarks/bench-v8.ts --mode 3d --backend gpu --pitch 9.83 --load loaded --rpm 4403 --throttle 97 --brake 15 --groups 16 --batch 2 --warmup 6 --repeats 24
```

For Windows, Linux or a portable Mac build, change `--backend gpu` to `--backend webgpu`. Use `--backend cpu --groups auto` for the reference. Run `npm run test:web` for offscreen rendering and live interaction checks. To require GPU compute and compare against the CPU, set `FORGE_TEST_WEBGPU=1` in your environment and run `node --test tests/sdk/v8_webgpu.test.ts`.

### Hardware benchmark on Windows, Linux and macOS

After building the addon, run `npm run bench:v8:gpu`. The [benchmark](../benchmarks/bench-v8-gpu.ts) launches six separate processes at the settings above. It checks the adapter, workgroup count, cell updates, simulation interval, final shaft speed, pressure trace and both audio clocks. It rejects software adapters and mixed CPU/GPU stepping. On a Metal-enabled Mac, use `npm run bench:v8:gpu -- --paired` to alternate the two backends and compare the traces directly.

| Output under `build/v8-gpu/` | Contents |
|---|---|
| `trials.jsonl` | Per-trial timing, host, driver information where available, solver counters and trace lengths |
| `summary.json` | Median throughput, time per request, speedup needed for 1× and reference identity |
| `summary.md` | Report for GitHub Actions or local review |

The standalone report uses the **recorded 0.1877× Metal median** above. A paired run measures Metal again on the same computer. These comparisons include CPU and driver costs. A Windows or Linux result compared with an M2 Pro measures two different systems.

A [second set of six pairs at 7b05a5b](../benchmarks/results/v8-gpu-7b05a5b-m2-pro.jsonl) measured 0.0912× Metal and 0.0540× WebGPU on the M2 Pro. Both completed the same 17,203 gas steps and 1,352 crank steps per trial as the earlier series. Three interleaved checks of the previous revision also ran more slowly than the first series. The cause of the difference between sessions is unknown. Keep the series separate when comparing machines.

### Running the benchmark on GitHub

The [workflow](../.github/workflows/v8-gpu.yml) builds the native addon on standard runners and packages the exact sources for each OS. Pushes that change the workflow on Forge's `cpp` branch exercise both packages on standard runners. A green **Package check** means the addon loaded and the hardware-independent tests passed. Only **GPU** jobs execute the full hardware parity tests and benchmarks.

For an isolated benchmark repository, install the workflow at `.github/workflows/v8-gpu.yml` on its default branch. Use a private repository and [restrict the runner group](https://docs.github.com/en/actions/how-tos/manage-runners/larger-runners/manage-larger-runners) to it. The two x64 runner labels are `forge-windows-gpu` and `forge-linux-gpu`. They need D3D12 on Windows or a working hardware Vulkan driver on Linux. A GPU exposed only to CUDA will not suffice.

Dispatch **Full-resolution V8 GPU benchmark** from that default branch, supplying the full reviewed SHA currently at the tip of `lantos1618/Forge` branch `cpp`. The build rejects a different revision before executing its code. Each GPU job has a ten-minute timeout. It first checks CPU agreement, audio, checkpoint restore and reverse drive. Successful jobs publish their summaries and `v8-results-win32` or `v8-results-linux` artifacts for 14 days. A missing hardware adapter fails the run.
