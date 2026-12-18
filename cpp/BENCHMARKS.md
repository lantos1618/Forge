# How fast is Forge?

A 1,500-step guided slide took **85.2 µs** in C++ and **94.3 µs** through TypeScript at the median. Both runs started from a resolved assembly and executed the same 6,000 substeps. See the tables below for the cost of building the assembly and running a full study.

Measured on an Apple M2 Pro running macOS 26.6.2, with Apple Clang 21.0.0 and Node 24.24.0. All timings are observations on this machine. Re-run the commands below to compare a change.

## 3D air at 300 bar

[Benchmark source](../ts/bench-air.ts) · [3 mm results](results/coupled-300bar-3mm.json) · [2 mm results](results/coupled-300bar-2mm.json) · [Processor assignments](../docs/motion.md#where-forge-runs-the-physics)

The [valve](../ts/examples/qev.ts) starts with both chambers at 1 bar absolute, a 300 bar absolute supply, the gate clear and the sheet free to move. Each trial fills for 24 simulated ms, switches to vent and advances another 8 ms. Real time would take **32 ms**. The fastest median on the M2 Pro took **468 ms** or **0.0684× real time**.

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

Across both grids and all five repeats, the largest differences at the three checkpoints were under 0.046% for cylinder pressure, 0.044% for pilot pressure, 0.023% for net port mass, 0.00002 mm for ram position and 0.025 mm for sheet position. These checks sample the end of fill and 2 ms and 8 ms after the switch. A [separate regression](../ts/tests/coupled.test.ts) samples travel at 1 ms while the ram is moving and checks pressure at the stop. The CPU and GPU share an ideal-gas chamber model. Implementation agreement gives no experimental validation at 300 bar.

At 2 ms into venting the first trial's root mean square pressure difference across matching air cells was 6.58 Pa at 3 mm and 9.19 Pa at 2 mm. At 8 ms it was 2.95 Pa and 2.36 Pa. The absolute external mass balance residual at the final checkpoint stayed below 2 × 10⁻¹⁰ kg on both grids in that trial.

### Reproduce the comparison

The Node benchmark rotates backend order, warms each backend once and takes five timed samples per grid and backend. Timings exclude model creation, shader compilation, reset and rendering. They include the selector change and three complete field snapshots. Run from the repository root on a Mac with a Metal device and the TypeScript dependencies installed.

```sh
make -C cpp -j4 addon
cd ts
npm run bench:air -- --backend all --spacing 3 --repeats 5
npm run bench:air -- --backend all --spacing 2 --repeats 5
```

Choose `cpu`, `metal` or `coupled` for an individual run. `both` compares CPU and coupled Metal. The default `auto` uses the viewer's selection. Explicit Metal requests fail without a supported GPU. The [previous 3 mm](results/air-300bar-3mm.json) and [previous 2 mm](results/air-300bar-2mm.json) reports predate coupled mode. The table above uses fresh baselines measured alongside the new implementation.

## C++20 · native functions

[Raw samples summary](results/native.csv) · [timing code](bench/benchmark.cpp) · [workload definitions](examples/enclosure.hpp)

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

[Raw timing summary](results/api.csv) · [timing code](../ts/bench.ts) · [previous unbatched run](results/api-unbatched.csv)

| Workload | Median | 95th percentile |
| --- | ---: | ---: |
| Build model, encode, compute masses and resolve | 509.5 µs | 808.8 µs |
| Run the same 1,500-step slide after resolution | 94.3 µs | 113.5 µs |
| Search the whole model, rebuilding every trial | 36.70 ms | 46.26 ms |

Only the slide row directly matches the native slide workload. Node previously crossed the native boundary on every outer step, costing 1.351 ms at the median. It now batches all ticks between possible decisions while keeping each C++ timestep unchanged. The summed peak reaction matched across the two runs. The TypeScript search rebuilds the assembly, including the specimen, and repeats the slide on every trial. The native example isolates the independent specimen and reuses one slide result.

### Streaming independent studies

Run `npm run bench:agent` from [ts](../ts). The [benchmark](../ts/bench-agent.ts) compares 1,200 independent stress jobs on one and four workers. Each job rebuilds a design, resolves it, runs the slide and loads the stop specimen. The benchmark checks all returned summaries for exact equality by job ID.

| CPU workers | First reply | Total elapsed | Jobs per second |
| ---: | ---: | ---: | ---: |
| 1 | 112.54 ms | 688.96 ms | 1,742 |
| 4 | 122.14 ms | 315.70 ms | 3,801 |

This M2 Pro run includes Node 24.24.0 process startup, pipes and JSON parsing. Four workers improved batch throughput by 2.18×. Starting the extra workers took longer to produce the first reply. Keep a session open for interactive requests. This benchmark measures independent studies and excludes rendering.

### Ram force replay

The [replay test](tests/physics_test.cpp) uses 44 logged force samples from [a light ram](tests/data/light-ram-0.19.0.csv), covering 5.964–25.690 ms after extension. It matched the first sampled retraction at tick 217,088. Maximum differences were 1.2943 µm in travel and 0.00148 m/s in velocity. The load came from the recording. This check covers mechanical response during hold and release only.

## Reproduce

Run both suites from the repository root with a C++20 compiler, Make, Node 24 and npm.

```sh
make -C cpp -j4 test
make -C cpp bench
cd ts
npm ci
npm test
npm run bench
```

For a timing comparison, close other compute-heavy workloads and use the same machine, scene, input schedule and solver settings.
