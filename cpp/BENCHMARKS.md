# How fast is Valve Lab?

The **Mac app** advanced **0.217 simulated milliseconds per wall second** during playback. The **C++20 library** ran 1.5 seconds of guided motion in **85 µs**. These workloads solve different problems. The app evolves a compressible gas field and moving boundaries. The library takes an applied load and solves for the slide.

Measured on an Apple M2 Pro running macOS 26.6.2, with Apple Clang 21.0.0 and Node 24.24.0. All timings are observations on this machine. Re-run the commands below to compare a change.

## Mac app · Swift and Metal

| Workload | Simulated time | Wall time | Simulated ms per wall second |
| --- | ---: | ---: | ---: |
| [Fastest playback](results/playback.csv) | 1.73466 ms | 8.00015 s | 0.21683 |
| [100 bar absolute, short pulse](results/release.csv) | 8.716 ms | 43.23 s | 0.202 |

At the playback rate, 10 simulated milliseconds take about **46 seconds** to compute. Real time requires 1,000 ms/s. The playback test changes the input after four wall seconds. It includes the worker, snapshots and Metal rendering and excludes the window compositor.

The short pulse uses fixed command ticks and adaptive gas stepping. Supply ends at tick 12,288. The test ends at tick 77,824. At 112 ns per nominal tick that is 8.716288 ms. The headless run includes diagnostic sampling, with a peak outlet reading of **119.23 g/s**. See the [simultaneous delivery and exhaust samples](results/taps.csv). The README recording uses a different vent time.

### Where the frame budget goes

The [frame profiler](results/frame.csv) measures 64 sequential frames per phase, each with 16 ticks, a state transfer and a rendered cutaway. All 192 frames exceeded the 8.33 ms budget for 120 Hz. Each frame advanced just 1.792 µs of model time. Live playback can overlap work and vary the batch size.

| Phase | Median frame | 95th percentile |
| --- | ---: | ---: |
| Idle | 18.31 ms | 25.25 ms |
| Supply | 18.36 ms | 28.29 ms |
| Vent | 20.09 ms | 26.25 ms |

The QEV uses an XY field with a local XYZ volume around the seat. The app solves this flow much more slowly than wall time. The recording uses offline snapshots.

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

### Mechanical replay of the Mac app

The [replay test](tests/physics_test.cpp) uses 44 logged force samples from [a light ram](../Handoff/light-ram-0.19.0.csv), covering 5.964–25.690 ms after extension. It matched the first sampled retraction at tick 217,088. Maximum differences were 1.2943 µm in travel and 0.00148 m/s in velocity. The load came from the recording. This check covers mechanical response during hold and release only.

## Reproduce

From the repository root on the `cpp` branch, with the Mac app already built, run

```sh
app="Valve Lab.app/Contents/MacOS/ValveLab"
"$app" --profile-cycle --playback
"$app" --profile-cycle --frame-budget
"$app" --spatial --release 100 --short --taps

make -C cpp -j4 test
make -C cpp bench
cd ts
npm ci
npm test
npm run bench
```

The release CSV contains the numeric progress rows. The separate taps CSV contains each `tap` line in simulation order. For a timing comparison, close other compute-heavy workloads and use the same machine, scene, input schedule and solver settings.
