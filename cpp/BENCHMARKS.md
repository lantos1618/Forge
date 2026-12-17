# How fast is Forge?

A 1,500-step guided slide took **85.2 µs** in C++ and **94.3 µs** through TypeScript at the median. Both runs started from a resolved assembly and executed the same 6,000 substeps. See the tables below for the cost of building the assembly and running a full study.

Measured on an Apple M2 Pro running macOS 26.6.2, with Apple Clang 21.0.0 and Node 24.24.0. All timings are observations on this machine. Re-run the commands below to compare a change.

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
