# Valve Lab 0.19.0 · Playback and venting

[100 bar starting view](Handoff/overview-0.19.0.png) · [Cell sizes and streamlines during a 60 bar pulse](Handoff/section-0.19.0.png)

## How long will a solve take?

The timeline reports simulated milliseconds per wall second. **Fastest** delivered **0.193 ms/s** in a short playback run on this M2 Pro. That works out to about **52 seconds to compute 10 ms** if the rate holds. The solver takes smaller steps when required by gas conditions. Display refresh and physical time advance independently. Real time requires 1,000 ms/s.

| Playback on the 704 × 280 mm domain | Real seconds | Simulated ms | Simulated ms/s |
| --- | ---: | ---: | ---: |
| [Fastest, coarse exterior](Handoff/playback-0.19.0.csv) | 8.001 | 1.545 | 0.1931 |
| [Fastest, uniform grid](Handoff/uniform-0.19.0.csv) | 8.005 | 0.801 | 0.1001 |
| [Target of 0.05 ms/s](Handoff/paced-0.19.0.csv) | 8.003 | 0.394 | 0.0493 |

These eight-second runs include the playback worker, data transfers and field rendering. They exclude the window compositor. The input changes after four wall seconds, so the runs reach the change at different simulated times. They measure interactive throughput and cannot be used to compare trajectories.

The [matched 100 bar pulse](Handoff/release-0.19.0.csv) uses identical command and endpoint ticks. It includes diagnostic sampling and excludes rendering. The 0.18.0 build completed 8.716 simulated ms in 89.95 s. Version 0.19.0 took 52.80 s, a **1.70× speedup**. The peak sampled exhaust rates were 119.09 and 119.23 g/s. This compares two releases with different domain sizes. Timing varies with other GPU work.

Use **Fastest → Target speed…** to set a maximum in simulated ms/s. **Limited** indicates that throughput fell below 90% of the request. The solver preserves its adaptive gas steps and rejection checks. Fastest reduces the number of field snapshots. **Auto** favours smoother playback.

## Is the cylinder emptying?

From 11.2771 to 18.8877 ms in the reported run the pressure-side gas mass fell from 172.80 to 68.29 mg. The cylinder lost 104.51 mg in 7.6106 simulated ms, an average of 13.73 g/s. The same interval took 79 wall seconds. The tank stays charged because the sleeve isolates it in the vent position. The last frame still shows 7.6 N from the gas opposing a 1.5 N spring. The stop carries the remaining load.

The [light ram replay](Handoff/light-ram-0.19.0.csv) uses 115 bar absolute, 4,429 mg and 10 N/m from the screenshots. The exact switch time was unavailable. The replay requests venting at 4.473 ms. New starters retain the original 25,000 mg and 80 N/m and use 100 bar absolute.

| Simulated ms | Cylinder bar abs | Travel mm | Gas N | Spring N | Rod m/s |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 5.964 | 26.961 | 150.000 | 343.626 | −1.505 | 0 |
| 23.855 | 1.159 | 150.000 | 1.835 | −1.505 | 0 |
| 24.314 | 1.130 | 150.000 | 1.478 | −1.505 | −0.0001 |
| 24.773 | 1.105 | 149.997 | 1.166 | −1.505 | −0.0192 |
| 25.690 | 1.069 | 149.932 | 0.719 | −1.504 | −0.1350 |

The first saved negative velocity precedes a visible change in rounded position. The replay ends during the return. From 5.964 ms onward, the connected gas inventory fell from 596.099 to 61.824 mg. The outlet integral was 534.290 mg. The largest sampled discrepancy was 0.015 mg. The connected inventory includes passages outside the cylinder.

### Why does delivery look faster?

The [two gauge traces](Handoff/flow-probes-0.19.0.csv) cover the first 9.175 ms of the light replay. Positive values mean rightward flow. Delivery peaked at +182.85 g/s during supply. It briefly reversed through the pilot tube after switching. Exhaust peaked at +170.22 g/s at 5.390 ms and fell to +58.12 g/s by 9.175 ms. The tank feeds the pilot at high pressure, while the cylinder starts venting from a lower pressure and loses pressure as it empties. Comparing peak rates alone cannot determine total discharge time.

Only the local cavity uses an XYZ grid. The pilot tube, exhaust and cylinder gas use an XY section. Both flow gauges integrate across a 10 mm depth. In this model the 3 mm and 11 mm probe spans represent nominal areas of 30 and 110 mm² before masking. A circular cross-section would have a different area ratio. The solver uses an ideal gas, first-order fluxes and simplified moving surfaces. These figures check the simulated gas balance and do not validate hardware timing.

## Mesh and verification

The XY area increased by 44.7%. The starter adds 96 mm downstream, 36 mm above and 20 mm below. The 0.5 mm grid remains near the mechanism, moving envelopes, gauges and local 3D block. Distant air uses 2 mm squares. Each coarse cell exchanges flux across its fine neighbours. This fixed layout smooths small features in the free jet. Use `freeAirLOD: 1` for a uniform comparison. **Display → Solver cells** reveals the actual grid. **Emphasize slow flow** changes arrow length and contrast only.

The grid retains 796,224 storage slots. Merging 41,218 exterior tiles reduces the update list to 177,954 entries, including solids and off-plane cells. A tracer pulse crosses a coarse boundary in each direction with relative inventory error below 0.001%. A stationary contact with matching pressure now produces zero mass flux. The revised QEV snapshots reflect the new world and charge. The car reference and comparison tolerances are unchanged.

To reproduce from the ValveLab directory, use the following commands. The last command uses the bundled starter. The light replay was captured from a temporary copy with the mass and spring values above. Rows marked `tap` report simulated ms, Delivery g/s and Exhaust g/s.

```sh
app="Valve Lab.app/Contents/MacOS/ValveLab"
"$app" --profile-cycle --playback
"$app" --profile-cycle --playback --uniform
"$app" --profile-cycle --playback --target-ms-s 0.05
"$app" --spatial --release 100 --short --taps
```

---

## Archived 0.18.0 · Cavity flow and frame times

## Can it present a new solution every 8.33 ms?

On this M2 Pro the 3D pressure cutaway missed that deadline on all 192 measured samples. This test takes 64 sequential samples per phase. Each includes a complete 16-tick coupling interval, a copy into the display state and a cutaway render with arrows. It excludes the window compositor and SwiftUI annotations. Normal playback overlaps the next solve with the previous render. Other work on the GPU affects both measurements.

| Median wall time in ms | Solve | Copy | Render | Combined | 95th percentile combined |
| --- | ---: | ---: | ---: | ---: | ---: |
| Idle | 9.76 | 0.88 | 9.61 | 21.23 | 30.62 |
| Supply | 16.52 | 0.94 | 11.48 | 29.07 | 47.55 |
| Vent | 23.49 | 0.92 | 11.25 | 36.33 | 55.22 |

[Frame measurements](Handoff/frames-0.18.0.csv) include separate percentiles for each stage. The median of the combined samples can differ from the sum of stage medians. Reproduce with `"Valve Lab.app/Contents/MacOS/ValveLab" --profile-cycle --frame-budget`.

Each 16-tick solve advances 1.792 µs. At 120 Hz, matching elapsed wall time requires roughly 4,650 such coupling intervals **per display frame**. A better display rate alone cannot provide real-time simulation.

## What happens at the two turns?

An off-plane point near the side of a ring can project onto the solid seat or the exhaust centre in an XY drawing. The previous axial interface rejected those cells. Each open face now uses the corresponding radial row on its side of the axis. Gas momentum rotates into and out of the local radial basis. The same area weights apply on both sides, including the mirror plane. The radial passage extends into the revolved cavity and the gas opening follows the drill footprint.

The solver advances compressible mass, momentum, total energy and gas species. The section uses HLLC fluxes and the three-dimensional block uses Rusanov fluxes. A pressure drop can accelerate gas without inserting a separate Bernoulli correction. The model omits physical wall viscosity and turbulence closure. A 0.5 mm pitch, first-order numerical diffusion, a mirrored local volume and a planar cylinder limit the accuracy of individual velocities. No comparison with measured hardware is implied.

- `--check-components` tags a gas voxel on either side whose projection falls over the central opening. One step must move tracer to the corresponding radial row without sending any through the seat. The test bounds relative tracer loss by 0.001%.
- `--spatial --release 300 --short` measures the upper and lower turns and pressure-side cylinder peak speed during a short numerical pulse. At 2.294 ms the two advective estimates were 112.48 and 119.86 g/s inward, the exhaust gauge was 213.19 g/s outward and the peak cylinder gas speed was 58.88 m/s. Those cuts surround a region with changing inventory. They are instantaneous readings from different locations.
- `--spatial --release 300 --balance` integrates the signed exhaust flow against the gas left in the connected volume. Its connectivity walk follows open section faces, three-dimensional neighbours and the same port table as the solver. The old manual jump from one side of the cavity to the other is gone.

The [300 bar connected-volume run](Handoff/balance-0.18.0.csv) separates the speed of gas inside the cylinder from the speed of the ram. At 9.634 ms, the ram was stationary at its 150 mm stop while the fastest gas on its pressure side was moving at 92.96 m/s. The first saved negative ram velocity occurred at 25.231 ms. At 25.690 ms the ram had moved back 0.004 mm. The run covers the onset of return only. Across the balance samples, the largest mass discrepancy was 0.017 mg out of 1,605.480 mg. Empty balance columns precede the start of discharge accounting. This instrumented run took 369.70 seconds of wall time and includes extra diagnostic work.

The [2D section](Handoff/turn-section-0.18.0.png) and [3D cutaway](Handoff/turn-flow-0.18.0.png) show the same 60 bar pulse at 2.294 ms. Press **V** to frame the valve, choose **Pressure** and turn on **Display → Streamlines**. The curves follow the instantaneous in-plane velocity. The cavity inset scales its colours to its own labelled pressure range. Press **R** to frame the ram.

The 0.18.0 reference updates four later QEV snapshots after correcting the interface. Two independent builds produced byte-identical numerical samples. The car, both exported scene descriptions and the QEV samples through tick 1,024 matched the prior release. The reference comparison tolerances remain unchanged. At 2.294 ms in the short 60 bar case the old and new outlet readings were 75.34 and 75.18 g/s. The old model already vented through part of the opening. The change restores previously missing paths around the ring.

---

## Archived 0.17.1 performance and verification

On the M2 Pro, Auto advanced **2.324 ms in 8.011 seconds** in the [playback run](Handoff/playback-0.17.1.csv). At this rate, 1 ms of motion takes about **3.45 seconds** to compute. The worker, state transfers and 3D cutaway render are included. This command-line measurement excludes the window compositor. Pressure, motion and other workloads on the GPU change the rate.

## Comparing the Metal paths

The full path runs one general kernel over the grid. The optimized path separates ordinary gas cells from cells requiring wall, motion, aperture, volume or boundary handling. It builds the two lists once per design, including all positions the moving surfaces can reach. Both kernels read the same prior state, use the same flux calculation and finish before the next gas pass. Cells resume the full flux calculation as soon as their neighbourhood leaves equilibrium. The field renderer also divides its pixel work between CPU cores. Auto groups complete 16-tick intervals for each displayed snapshot.

The [paired benchmark](Handoff/dispatch-0.17.1.csv) starts two copies of the same state after 2,048 warm-up ticks. It reverses the run order every 128 ticks. Each row covers 1,024 ticks. The 22 comparisons matched byte for byte across gas cells, solid masks and mesh data including wall impulses. The solver completed the same 2.523 ms of model time in **7.881 s** with partitioning and **13.917 s** with the full path. Transfers, comparisons and rendering are outside the timers.

| Phase | Full grid, simulated ms/s | Partitioned, simulated ms/s | Speedup |
| --- | ---: | ---: | ---: |
| Idle | 0.342 | 0.550 | 1.61× |
| Supply | 0.198 | 0.345 | 1.74× |
| Vent | 0.154 | 0.277 | 1.80× |
| Whole cycle | 0.181 | 0.320 | **1.77×** |

Rates use total simulated time divided by total solver time within each phase. The comparison isolates the dispatch change in this build. Separate app runs varied significantly with load.

## Why older versions looked faster

The archived 0.12 sleeve-and-ram benchmark used 256 × 112 cells and reported 11,287 ticks/s at 112 ns per tick, or 1.26 simulated ms/s. Version 0.13 increased the planar grid to 1,216 × 448 and reported 1,867 ticks/s. The current model has 19 times as many planar cells as 0.12, plus a local 8 × 44 × 45 XYZ cavity with mirrored depth. The geometry changed too. These historical timings describe different workloads.

Real time would be **1,000 simulated ms/s**, or about 8.93 million nominal ticks each second. The 112 ns tick describes the physical interval. Auto adapts the number of numerical passes per interval. The **Real** clock measures live elapsed time and **Sim** measures the model. UI and field frame rates count displayed and generated images.

## Reproduce

Run these from the ValveLab folder on a Mac with Metal.

```sh
app="Valve Lab.app/Contents/MacOS/ValveLab"
"$app" --profile-cycle --compare-dispatch
"$app" --profile-cycle --playback
"$app" --profile-cycle --auto --3d
./verify.command
```

The first command stops on a mismatch. The second drives normal Auto playback for eight seconds and switches to vent halfway through. The third breaks down GPU, motion, diagnostics, handoff and rendering costs. The verification script checks the installed bundle, moving geometry, interface and saved numerical samples.

The short supply test now watches 65,536 ticks after the vent command, the same observation period used after a long supply. At 300 bar the cylinder was still filling immediately after the command. The test still requires measurable exhaust and lower final mass and pressure than at the command. These are numerical checks of an ideal-gas model. They do not validate real hardware or high-pressure material behaviour.

---

## Archived 0.17.0 results

The gas calculation dominates the cycle. In the Auto run the GPU used about 206 ms of the 213 ms solver time per 128 nominal ticks during venting. Changing the display cadence alone cannot recover real time at this resolution.

### Measured on the local Mac

Run `"Valve Lab.app/Contents/MacOS/ValveLab" --profile-cycle --auto` from the project folder. The benchmark uses the starter pressure, 0.5 mm cells, a 1,216 × 448 XY grid, a local 8 × 44 × 45 XYZ block with mirrored depth and the 2D speed display. It warms up for 2,048 nominal ticks. Timings are means over two idle windows and ten windows each for supply and vent. Each window contains 1,024 ticks.

| Phase | Simulated ms per solver second | Solver ms per 128 ticks | GPU ms | Motion ms | Render ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Idle | 0.15061 | 95.39 | 89.42 | 0.41 | 8.42 |
| Supply | 0.08957 | 166.97 | 160.43 | 0.67 | 9.25 |
| Vent | 0.06920 | 212.96 | 206.43 | 0.57 | 9.14 |

GPU and motion are included in solver time. Rendering and state transfer are separate. The rate column averages individual window rates. The live stopwatch also includes waiting for the app. The run used the new solver before the final constant extraction. Performance depends on machine load, pressure, gas composition and geometry.

The earlier build with its original grid and fixed cadence averaged 558.21 ms of solver time and 523.09 ms of GPU time per 128 vent ticks. Both the solver and the cadence changed, so this comparison cannot isolate the effect of either change.

### Checks and limits

- `--check-components` compares two fixed geometries. A pressure disturbance reached the probe behind a blocked centre slice through an open Z path (+1,542 Pa). Sealing that path gave 0 Pa change.
- `--spatial` exercised the moving assembly. The measured centre offset reached −0.412 mm relative to the supporting rim after venting. The signed cavity reading at that sample was +11.50 g/s. This is a reduced elastic model.
- `--spatial --release 100 --short` advanced 3.211 ms in 73.73 wall seconds. The numerical check detected outflow and falling chamber mass and pressure.
- A pressure difference between two locations can persist while gas moves. The bypass test checks connectivity. It does not establish spatial convergence, material accuracy or agreement with an instrumented valve. The moving assembly uses the local solver. A whole-volume run is limited to fixed geometry.
