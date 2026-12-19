# How fast is Forge?

A 1,500-step guided slide took **85.2 µs** in C++ and **94.3 µs** through TypeScript at the median. Both runs started from a resolved assembly and executed the same 6,000 substeps. See the tables below for the cost of building the assembly and running a full study.

Measured on an Apple M2 Pro running macOS 26.6.2, with Apple Clang 21.0.0 and Node 24.24.0. All timings are observations on this machine. Re-run the commands below from the repository root to compare a change.

For the V8, see [WebGPU versus Metal at 5,218 cells](../docs/webgpu.md#full-resolution-v8-comparison), [Live playback](../docs/v8.md#profile-live-playback) and the [comparison of uniform, adaptive and two-rate solving](../docs/v8.md#two-rate-benchmark). The [worker benchmark](bench-v8.ts) reports simulation throughput separately from viewport frame rate.

## 3D wave playback

**96 × 24 × 24** was the largest selectable grid that kept pace in every measured Live run with the [flexible beam](../examples/10-detonation-wave.ts). At 128 × 32 × 32 the median was almost 1× but two of five runs missed the latency budget. The default 64 × 16 × 16 retains more rewind history. For higher spatial detail, try Baked.

The [clock](../sdk/WaveStudy.ts) requests 100 outputs spaced 0.022 dimensionless units apart. At 1× this takes 2.2 wall seconds, or 45.45 updates/s. A pass requires at least 0.98 units/s through the last GPU draw and a 95th-percentile worker round trip of at most 22 ms. This measures playback speed. The model has no conversion to physical seconds.

| Flexible beam grid | GPU mean ms | Rate | Updates/s | Round trip p95 ms | Worst run p95 ms | Passed |
|---|---:|---:|---:|---:|---:|---:|
| 64 × 16 × 16 | 1.69 | 0.988× | 45.25 | 11.76 | 11.76 | 1/1 |
| 80 × 20 × 20 | 2.85 | 0.995× | 45.32 | 9.57 | 9.57 | 1/1 |
| 96 × 24 × 24 | 2.55 | 0.993× | 45.30 | 8.67 | 15.54 | 5/5 |
| 128 × 32 × 32 | 6.68 | 0.989× | 45.20 | 17.76 | 28.30 | 3/5 |
| 144 × 36 × 36 | 10.19 | 0.986× | 45.01 | 24.53 | 38.06 | 2/5 |
| 160 × 40 × 40 | 13.97 | 0.925× | 42.17 | 33.77 | 63.12 | 2/5 |
| 176 × 44 × 44 | 16.63 | 0.575× | 26.16 | 62.20 | 64.87 | 0/3 |
| 192 × 48 × 48 | 17.98 | 0.606× | 27.56 | 50.11 | 88.00 | 0/5 |
| 208 × 52 × 52 | 21.25 | 0.540× | 24.59 | 55.36 | 68.73 | 0/3 |
| 224 × 56 × 56 | 28.91 | 0.443× | 20.14 | 67.00 | 173.40 | 0/3 |
| 240 × 60 × 60 | 32.31 | 0.185× | 8.39 | 183.98 | 183.98 | 0/1 |
| 256 × 64 × 64 | 38.02 | 0.195× | 8.85 | 177.06 | 177.06 | 0/1 |
| 288 × 72 × 72 | 50.09 | 0.277× | 12.61 | 99.84 | 99.84 | 0/1 |
| 320 × 80 × 80 | 81.05 | 0.218× | 9.93 | 116.17 | 116.17 | 0/1 |

The [62 Live runs](results/wave-coupled-m2-pro.jsonl) include flexible, rigid and empty cases on the Apple M2 Pro. Each warms for ten steps and resets. Rate, updates/s and round-trip p95 in the table are medians of the flexible runs. The worker includes the solver, field transfer, state snapshot and beam mesh. End-to-end rate includes the production player, section widget, history and Metal drawing at 2400 × 1468 with 4× MSAA. The renderer completed draws for 99–100 distinct outputs per run. Most runs had no confirmed display timestamps, so these rates describe simulation throughput rather than screen refresh.

Timing varied between sweeps. The last four series used the final adaptive pressure legend and bracketed the fixed and empty tests with two flexible runs. At 192 × 48 × 48 the empty grid took 18.00 ms at p95, the locked beam took 30.76 ms and the moving beam took 28.30 and 27.12 ms. The spread makes it difficult to isolate the cost of motion from the cost of solving around a solid. Avoid interpreting the single high-resolution runs as a smooth scaling curve.

The [native benchmark](results/wave-coupled-native-m2-pro.jsonl) records command-buffer GPU execution separately. At 96 × 24 × 24, stepping, field copy, snapshot and scalar scan took 7.46 ms at p95. At 128 × 32 × 32 these took 15.28 ms. The GPU column comes from this separate sweep. It excludes worker transport and drawing.

The [Metal regression](../tests/engine/wave_metal_test.cpp) at width 64 compares every frame against the double-precision CPU reference. Maximum RMS difference across pressure and reaction progress was 3.74 × 10⁻⁷. The absolute mass residual was 4.34 × 10⁻⁸ and the energy residual was 3.45 × 10⁻⁷ after accounting for open-end fluxes, bending energy and damping. Restoring frame 50 and advancing to frame 100 reproduced the final Metal state exactly. Peak pressures vary with grid size. The solver agreement does not establish mesh convergence or physical accuracy.

The earlier [Live](results/wave-live-m2-pro.jsonl) and [native](results/wave-native-m2-pro.jsonl) results measured an unobstructed volume or a one-way static pressure probe. Their 224 × 56 × 56 playback limit predates the moving boundary.

Run from the repository root on macOS with the TypeScript dependencies installed.

```sh
make addon
node benchmarks/bench-wave.ts --backend metal --beam flexible
make -s -f benchmarks/wave_viewer.mk wave-viewer BACKEND=2 BEAM=1 CHOICES=all
make -s -f benchmarks/wave_viewer.mk wave-viewer BACKEND=2 BEAM=1 CHOICES="2 3 4 5 6 7 8 9 9 8 7 6 5 4 3 2"
make -s -f benchmarks/wave_viewer.mk wave-viewer BACKEND=2 BEAM=2 CHOICES="7 5 4 3 2"
make -s -f benchmarks/wave_viewer.mk wave-viewer BACKEND=2 BEAM=0 CHOICES="2 3 4 5 7"
```

`CHOICES` takes indices into `waveGrids`. Use `BACKEND=1` for CPU or `BACKEND=2` to require Metal. `BEAM` selects empty (0), flexible (1) or rigid (2).

## 3D air at 300 bar

The **3 mm uniform** grid was the fastest option in the [paired comparison](results/lod-300bar.json). It advanced 32 simulated milliseconds in **334 ms** on the M2 Pro. That is **0.096× real time**, about 10.5 seconds of wall time for each simulated second at that average rate. The same workload took 468 ms in the previous benchmark below. Clocks and system load vary between runs.

The [benchmark](bench-lod.ts) alternates the order of both modes, after one warmup each. Each row shows medians of five runs with profiling disabled. The valve uses a 300 bar absolute source, the sheet and open gate, 24 ms of filling and 8 ms of venting. Timing includes snapshots at 24, 26 and 32 ms and excludes rendering, reset and shader compilation. Vent is included in the total.

| Cell size | Resolution | Vent | Total | Real-time factor | Air passes | Fluid cell updates |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 3 mm | Uniform | 273 ms | 334 ms | 0.0957× | 6,358 | 26.42 M |
| 3 mm | Adaptive | 337 ms | 399 ms | 0.0802× | 6,379 | 22.13 M |
| 2 mm | Uniform | 480 ms | 549 ms | 0.0583× | 9,454 | 134.97 M |
| 2 mm | Adaptive | 584 ms | 652 ms | 0.0491× | 9,484 | 97.82 M |

**Adaptive costs more on these grids.** At 2 mm, merged volumes save about 28% of cell updates. Indexing the leaves, reducing mixed-size faces, writing eight copies of each parent state and rebuilding the layout add overhead. Every acoustic pass still includes the chamber controller and the finest cells still set the timestep. Adaptive keeps full-resolution buffers for geometry and sampling. Its main benefit here is fewer finite-volume updates. Uniform remains the default.

### Where the time goes

A separate instrumented run uses [Metal stage counters](https://developer.apple.com/documentation/metal/mtlcountersamplingpoint). Each dispatch has its own encoder, including reserved slots that turn out to be idle. These samples locate the expensive stages. Encoder boundaries and clock changes can make their sums exceed the uninstrumented wall times above.

| Grid | Resolution | Valve, slides and step control | 3D transport | Body impulses |
| --- | --- | ---: | ---: | ---: |
| 3 mm | Uniform | 204.5 ms | 62.8 ms | 3.2 ms |
| 3 mm | Adaptive | 346.0 ms | 198.4 ms | 4.5 ms |
| 2 mm | Uniform | 364.9 ms | 159.3 ms | 7.0 ms |
| 2 mm | Adaptive | 428.9 ms | 277.8 ms | 8.1 ms |

The coupled solver now sums the wave-speed bounds in each direction for its CFL check. That reduced the uniform pass count by about 18% at both pitches. A SIMD group reduces wall impulses per body. When both discharges remain sonic throughout an interval and the lip stays shut, the solver integrates the two independent adiabatic discharges analytically. It falls back to the split flow calculation when those conditions cannot be established. Pressure work, body motion, gas transport and Jolt contact still run.

### Checks

Across both grids, at the three checkpoints, the worst adaptive differences from uniform were 0.020% or less for cylinder pressure, 0.002% for pilot pressure, 0.0013% for net port mass and 0.008 mm for the sheet. At the end of venting, matched fluid cells differed by 348 Pa RMS at 3 mm and 545 Pa RMS at 2 mm. The largest absolute mass residual was below 0.23 µg.

Separate three-repeat comparisons against the CPU at [3 mm](results/check-300bar-3.json) and [2 mm](results/check-300bar-2.json) passed the [benchmark limits](bench-air.ts). The largest coupled differences were below 0.047% for cylinder pressure and 0.023% for net port mass. These are implementation comparisons. They cannot establish real-gas accuracy or safe pressure limits.

Run from the repository root on a Mac with Metal. Use `--no-profile` on devices without stage timestamp support.

```sh
npm run build
npm run bench:lod -- --repeats 5
npm run bench:air -- --backend all --spacing 3 --repeats 3
npm run bench:air -- --backend all --spacing 2 --repeats 3
```

## Previous coupled Metal baseline

[Benchmark source](bench-air.ts) · [3 mm results](results/coupled-300bar-3mm.json) · [2 mm results](results/coupled-300bar-2mm.json) · [Processor assignments](../docs/motion.md#where-forge-runs-the-physics)

The [valve](../examples/07-qev.ts) starts with both chambers at 1 bar absolute, a 300 bar absolute supply, the gate clear and the sheet free to move. Each trial fills for 24 simulated ms, switches to vent and advances another 8 ms. Real time would take **32 ms**. The fastest median on the M2 Pro took **468 ms** or **0.0684× real time**.

| Grid | Solver | Fill | Vent | Full cycle | Simulated ms per wall second | Wall time / simulated time |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 3 mm · 4,275 cells | CPU | 239 ms | 662 ms | 904 ms | 35.4 | 28.2× |
| 3 mm | Metal air only | 239 ms | 470 ms | 715 ms | 44.7 | 22.4× |
| 3 mm | Coupled Metal | 68 ms | 399 ms | **468 ms** | 68.4 | 14.6× |
| 2 mm · 14,812 cells | CPU | 319 ms | 3,128 ms | 3,439 ms | 9.3 | 107.5× |
| 2 mm | Metal air only | 321 ms | 697 ms | 1,018 ms | 31.4 | 31.8× |
| 2 mm | Coupled Metal | 68 ms | 724 ms | **791 ms** | 40.4 | 24.7× |

Each column reports its own median. Coupling improved full-cycle throughput by **1.53× at 3 mm** and **1.29× at 2 mm** over Metal air only in the same run. Compared with CPU execution, the gains were 1.93× and 4.35×. The biggest gain came from filling. At 2 mm, venting alone took about 4% longer with the coupled solver. The first 2 ms of venting were also slower on both grids. The raw results include those timings within the 8 ms vent window.

### How much synchronization remains?

| Grid | Backend | Active air passes | GPU chamber calls | GPU slide steps | Jolt updates | Metal submissions | Median GPU execution |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 3 mm | Metal air only | 7,842 | 0 | 0 | 10,141 | 2,375 | 59 ms |
| 3 mm | Coupled Metal | 7,778 | 8,918 | 3,513 | 346 | 348 | 380 ms |
| 2 mm | Metal air only | 11,724 | 0 | 0 | 10,141 | 2,582 | 142 ms |
| 2 mm | Coupled Metal | 11,529 | 12,434 | 3,278 | 401 | 428 | 648 ms |

Counts come from the first timed trial. Chamber calls can internally subdivide a flow interval. The GPU advances the two well-mixed volumes, drives the guided slides and integrates air loads into body velocities. Jolt still resolves collisions, constraints and world poses between batches. A burst can require more than one submission if the solver shortens its step to accommodate a faster wave. The number of submissions fell by 85% at 3 mm and 83% at 2 mm. GPU execution alone now exceeds the 32 ms budget, so removing the remaining host waits would still leave substantial work in the solver.

### Agreement with the CPU reference

Across both grids and all five repeats, the largest differences at the three checkpoints were under 0.046% for cylinder pressure, 0.044% for pilot pressure, 0.023% for net port mass, 0.00002 mm for ram position and 0.025 mm for sheet position. These checks sample the end of fill and 2 ms and 8 ms after the switch. A [separate regression](../tests/sdk/coupled.test.ts) samples travel at 1 ms while the ram is moving and checks pressure at the stop. The CPU and GPU share an ideal-gas chamber model. Implementation agreement gives no experimental validation at 300 bar.

At 2 ms into venting the first trial's root mean square pressure difference across matching air cells was 6.58 Pa at 3 mm and 9.19 Pa at 2 mm. At 8 ms it was 2.95 Pa and 2.36 Pa. The absolute external mass balance residual at the final checkpoint stayed below 2 × 10⁻¹⁰ kg on both grids in that trial.

### Reproduce the comparison

The Node benchmark rotates backend order, warms each backend once and takes five timed samples per grid and backend. Timings exclude model creation, shader compilation, reset and rendering. They include the selector change and three complete field snapshots. Run from the repository root on a Mac with a Metal device and the TypeScript dependencies installed.

```sh
make -j4 addon
npm run bench:air -- --backend all --spacing 3 --repeats 5
npm run bench:air -- --backend all --spacing 2 --repeats 5
```

Choose `cpu`, `metal` or `coupled` for an individual run. `both` compares CPU and coupled Metal. The default `auto` uses the viewer's selection. Explicit Metal requests fail without a supported GPU. The [previous 3 mm](results/air-300bar-3mm.json) and [previous 2 mm](results/air-300bar-2mm.json) reports predate coupled mode. The table above uses fresh baselines measured alongside the new implementation.

## C++20 · native functions

[Raw samples summary](results/native.csv) · [timing code](benchmark.cpp) · [workload definitions](../examples/native/enclosure.hpp)

| Workload | Median | 95th percentile |
| --- | ---: | ---: |
| Build enclosure and compute masses | 101.0 µs | 122.8 µs |
| Restore initial poses and solve mates | 24.9 µs | 28.1 µs |
| Advance slide for 1,500 steps × 4 substeps | 85.2 µs | 115.9 µs |
| Mesh and solve a 1,152-element static bar | 1.158 ms | 1.299 ms |
| Build, resolve, run slide and optimize a separate stop | 2.161 ms | 2.427 ms |

Three warmups precede 25 timed calls per row. Times use a monotonic clock, nearest-rank percentiles and an optimized build with `-O3`. Checksums sum one selected output over all samples. The slide benchmark starts from the same resolved geometry on each call. Its 15.4703 g cover moves under 45 N until it passes 18 mm or strikes the 20 mm limit. Damping, spring force and the hard-stop reaction act over 6,000 substeps.

The static test applies 150 N along a 24 × 8 × 8 mm bar. The solver returned 2.34375 MPa and approximately 0.8164 µm extension, matching the analytical axial solution. The optimizer varies the thickness of another 24 × 8 mm specimen. It applies the sampled 807.06 N stop reaction as a static axial force and uses four cells along the length. The 88 trial evaluations plus a final check yielded 0.914 mm at a target factor of 2.5. The assumed load and rigid impact timing dominate this number. It is a software regression fixture and gives no hardware rating.

## TypeScript · through the native addon

[Raw timing summary](results/api.csv) · [timing code](bench.ts) · [previous unbatched run](results/api-unbatched.csv)

| Workload | Median | 95th percentile |
| --- | ---: | ---: |
| Build model, encode, compute masses and resolve | 509.5 µs | 808.8 µs |
| Run the same 1,500-step slide after resolution | 94.3 µs | 113.5 µs |
| Search the whole model, rebuilding every trial | 36.70 ms | 46.26 ms |

Only the slide row directly matches the native slide workload. Node previously crossed the native boundary on every outer step, costing 1.351 ms at the median. It now batches all ticks between possible decisions while keeping each C++ timestep unchanged. The summed peak reaction matched across the two runs. The TypeScript search rebuilds the assembly, including the specimen, and repeats the slide on every trial. The native example isolates the independent specimen and reuses one slide result.

### Streaming independent studies

Run `npm run bench:agent` from the repository root. The [benchmark](bench-agent.ts) compares 1,200 independent stress jobs on one and four workers. Each job rebuilds a design, resolves it, runs the slide and loads the stop specimen. The benchmark checks all returned summaries for exact equality by job ID.

| CPU workers | First reply | Total elapsed | Jobs per second |
| ---: | ---: | ---: | ---: |
| 1 | 112.54 ms | 688.96 ms | 1,742 |
| 4 | 122.14 ms | 315.70 ms | 3,801 |

This M2 Pro run includes Node 24.24.0 process startup, pipes and JSON parsing. Four workers improved batch throughput by 2.18×. Starting the extra workers took longer to produce the first reply. Keep a session open for interactive requests. This benchmark measures independent studies and excludes rendering.

### Ram force replay

The [replay test](../tests/engine/physics_test.cpp) uses 44 logged force samples from [a light ram](../tests/engine/data/light-ram-0.19.0.csv), covering 5.964–25.690 ms after extension. It matched the first sampled retraction at tick 217,088. Maximum differences were 1.2943 µm in travel and 0.00148 m/s in velocity. The load came from the recording. This check covers mechanical response during hold and release only.

## Reproduce

Run both suites from the repository root with a C++20 compiler, Make, Node 24 and npm.

```sh
make -j4 test
make bench
npm ci
npm test
npm run bench
```

For a timing comparison, close other compute-heavy workloads and use the same machine, scene, input schedule and solver settings.
