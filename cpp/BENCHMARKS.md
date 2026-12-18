# How fast is Forge?

A 1,500-step guided slide took **85.2 µs** in C++ and **94.3 µs** through TypeScript at the median. Both runs started from a resolved assembly and executed the same 6,000 substeps. See the tables below for the cost of building the assembly and running a full study.

Measured on an Apple M2 Pro running macOS 26.6.2, with Apple Clang 21.0.0 and Node 24.24.0. All timings are observations on this machine. Re-run the commands below to compare a change.

## 3D air at 300 bar

[Benchmark source](../ts/bench-air.ts) · [3 mm samples](results/air-300bar-3mm.json) · [2 mm samples](results/air-300bar-2mm.json)

The [quick exhaust valve](../ts/examples/qev.ts) starts with both chambers at 1 bar absolute, the supply at 300 bar absolute, the gate clear and the sheet free to move. Each trial fills for 24 simulated ms, switches to vent and advances another 8 ms. The first 2 ms of venting are included in that 8 ms. Real time would take 32 ms for the whole cycle.

| Grid | Air solver | Fill | Vent | Full cycle | Simulated ms per wall second |
| --- | --- | ---: | ---: | ---: | ---: |
| 3 mm · 4,275 cells | CPU | 246 ms | 673 ms | 919 ms | 34.8 |
| 3 mm · 4,275 cells | Metal | 248 ms | 762 ms | 979 ms | 32.7 |
| 2 mm · 14,812 cells | CPU | 334 ms | 3,267 ms | 3,601 ms | 8.9 |
| 2 mm · 14,812 cells | Metal | 330 ms | 815 ms | 1,149 ms | 27.8 |

On this M2 Pro the finer grid ran **3.13× faster overall on Metal**, with a 4.01× speedup during venting. The smaller grid took 6.5% longer on Metal. Its five Metal cycles ranged from 918 to 1,079 ms. The median Metal cycle took 30.6 times real time at 3 mm and 35.9 times real time at 2 mm.

The closed seat kept the external field at rest during filling. Jolt still solved the ram, guide, spring and contacts. Once the valve opened, the 3 mm grid took 7,842 active air steps in 2,375 Metal submissions. The 2 mm grid took 11,724 steps in 2,582 submissions. The CPU needs the resulting pressures and wall loads before it can advance the coupled bodies. GPU command execution alone took a median 267 ms and 221 ms respectively. The full timings also include CPU work, queueing, synchronisation and field snapshots.

At 2 ms after venting, the root mean square pressure difference between Metal and the double-precision CPU across fluid cells was 0.45 Pa at 3 mm and 0.41 Pa at 2 mm. At 8 ms the two solvers agreed on cylinder pressure to within 0.000003 bar on both grids. The absolute Metal mass balance residual was at most 1.0 × 10⁻¹⁰ kg at that point. These comparisons establish agreement between implementations of the same ideal-gas model. They do not establish the physical accuracy of a 300 bar device.

The Node benchmark alternates backend order, warms each backend once and takes five timed samples per grid and backend. Each column reports its own median. The benchmark excludes model creation, shader compilation, reset and rendering. Each timed run includes the selector change and three complete field snapshots. Run from the repository root on a Mac with a Metal device and the TypeScript dependencies installed.

```sh
make -C cpp -j4 addon
cd ts
npm run bench:air -- --backend both --spacing 3 --repeats 5
npm run bench:air -- --backend both --spacing 2 --repeats 5
```

Use `--backend cpu` or `--backend metal` for individual runs. The default `auto` selects the same backend as the viewer. Explicit Metal requests fail if no compatible device is available.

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
