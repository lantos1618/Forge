# Archived simulation data

These files preserve measurements and designs from the retired desktop simulator. The C++ library and Node addon build independently of the repository root.

- [Valve cycle recording](forge-valve-cycle.gif) shows 92 snapshots over 10.38 ms of simulated time. The [discharge section](measurements/section-0.19.0.png) shows the original workspace.
- [Valve](designs/QEV.ts) and [car](designs/Car.ts) use the old editor's global scripting API. For a runnable model using the current API, see the [enclosure](../examples/02-enclosure.ts).
- [GPU kernels](Flow.metal) preserve the original gas update and measurement calculations. The native engine has no host for these kernels.
- [Measurements](measurements) include flow probes, timing reports and a [numerical baseline](measurements/reference.json). To compare a candidate with the same schema, run `python3 reference/measurements/compare.py candidate.json` from the repository root.

The [ram force trace](../tests/engine/data/light-ram-0.19.0.csv) is part of the current [mechanical replay test](../docs/physics.md#replaying-the-archived-ram). It supplies recorded forces during hold and retraction.
