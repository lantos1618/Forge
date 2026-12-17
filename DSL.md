# Valve Lab TypeScript DSL

**A slider is a typed value.** Pass it directly to a dimension, share it across components or derive another signal from it. Registration controls what appears in the interface. Geometry determines mass and inertia. The solver updates motion and temperature. Instruments read those results.

[TypeScript declarations](TypeScript/physical.d.ts) · [Inputs](#inputs-and-signals) · [Units](#units) · [Geometry](#geometry-and-materials) · [Engine](#engine-and-scene-ownership) · [Measurements](#measurements) · [Sections](#section-domains)

## Inputs and signals

```ts
type Input<T> = T | Signal<T>
type Dim = Input<Length>
```

| Type | Who supplies the value | When it changes |
| --- | --- | --- |
| `Quantity<U>` | A unit constructor | When the expression is evaluated |
| `Slider<T>` | The design author or the inspector | On a successful parameter edit |
| `Signal<T>` | A slider or a derived expression | When its inputs are rebuilt |
| `Observation<T>` | Geometry or the solver | When the body changes or the simulation advances |

A function parameter typed `Input<Length>` accepts a length, a length slider or a derived length signal. A parameter typed `Length` requires a quantity. TypeScript rejects pressure in a length slot. Observations are read-only and cannot drive inputs.

| Operation | Contract |
| --- | --- |
| `slider(initial)` | Returns a signal in the initial quantity’s dimension. Assign it to a uniquely named variable for a stable control key. |
| `.range(low, high)` | Both limits have the same dimension as the initial value. The interval must increase and contain the initial value. |
| `.step(interval)` | Sets a positive increment in the same dimension. |
| `.label(title)` | Changes the visible label while preserving the key. |
| `.mul(factor)`, `.div(factor)` | Scale by a number and preserve the signal type. Division requires a nonzero divisor. |
| `.add(input)`, `.sub(input)` | Combine two values of the same dimension and return a signal. |
| `.value` | Reads the quantity at build time. Ordinary numeric arithmetic drops the unit type. |
| `engine.register(...controls)` | Exposes controls. An unregistered slider still supplies its value to every consumer. |

Use a direct unit constructor inside `slider(...)` for editable defaults. The inspector rewrites the argument in the source and recompiles the design. A shared slider updates all its uses in that build. Derived dimensions, volume, mass and inertia are recalculated together.

TypeScript runs in an isolated compiler worker. Swift receives scene data and advances the simulation without running TypeScript on every tick. Compatible edits retain playback state. A resize can add or remove material at its current velocity and specific enthalpy. Grid or topology changes can require a new run. A rejected build leaves the previous scene in place.

## Units

| Quantity | Constructors | Stored unit |
| --- | --- | --- |
| `Length` | `mm`, `cm`, `m`, `metres`, `inches` | mm |
| `Pressure` | `Pa`, `kPa`, `MPa`, `bar`, `atm`, `psi` | bar, absolute for gas |
| `Mass` | `mg`, `grams`, `kg` | mg |
| `MassFlow` | `gramsPerSecond` | g/s |
| `Duration` | `microseconds`, `milliseconds`, `seconds` | µs |
| `Force` | `newtons` | N |
| `Stiffness` | `NPerM` | N/m |
| `Power` | `watts` | W |
| `Ratio` | `ratio` | dimensionless |
| `Damping` | `NsPerM` | N·s/m |
| `Acceleration` | `mps2` | m/s² |

All listed types except `Damping` and `Acceleration` support sliders.

`Units.convert(value, from, to)` returns a number and checks dimensional compatibility. `Units.pi(inputs)` accepts up to 32 named `[number, UnitName]` pairs with positive finite magnitudes. It returns independent dimensionless groups as `{ powers, value }` records using mass, length and time dimensions. The declarations list the accepted `UnitName` strings.

## Geometry and materials

A component is an ordinary TypeScript function. Return a fresh builder for each instance. Share inputs and material definitions freely. Geometry and assembly operations return new builders, so keep the result of each chain.

### Profiles and solids

| Operation | Result |
| --- | --- |
| `square(size)`, `rectangle(width, height)`, `circle(radius)` | A planar `Profile`. Dimensions are positive `Input<Length>` values. Each constructor also accepts a material as its first argument. |
| `.extrude(depth)` | A `Solid` with positive depth along Z. |
| `.revolve(Axis.Y, innerRadius?)` | A solid of revolution from an uncut rectangle. Width is the radial span. The inner radius defaults to zero. |
| `.subtract(cutter)` | One centred through-cut. Match profile with profile or solid with solid. The cutter must fit strictly inside the profile. A solid cutter must span the full depth and have no placement or body properties. Turned solids do not support this operation. |
| `.material(matter)` | Assigns a material to a profile or solid. |
| `physical({ geometry, material })` | Combines a solid and a material. |
| `physical().geometry(solid).material(matter)` | Fluent form of the same construction. |

The material-first, fluent and object forms produce the same body representation. A standalone body requires a solid with volume. Extrude or revolve a profile before passing it to `physical`.

### Material properties

`Matter` contains a name and positive density in kg/m³. `Materials` provides `Aluminium`, `Steel`, `Concrete`, `Delrin`, `Paper` and `Rubber`.

`material(base)` returns a `ContactMaterial`. Set `.friction(coefficient)` for equal static and dynamic friction or `.friction({ static, dynamic })` for separate coefficients. Static friction must be at least dynamic friction, and both must be nonnegative. `.restitution(value)` accepts 0 through 1.

### Placement and joints

- `.name(id)` gives the body a unique identifier. Begin with a letter or underscore and continue with letters, digits or underscores.
- `.position(x, y)` places the centre. Positive Y points upward in a solid scene.
- `.fixed()` anchors a body. `.draggable()` enables pointer interaction.
- `.joint(Joint.Axle, child, { anchor, axis })` attaches a circular child at a parent-relative pair of lengths. The axis defaults to `Axis.Z`. The child must be free, unpositioned and have no children of its own. Mount only the parent in the scene.

## Engine and scene ownership

Create one `PhysicalEngine` with `createEngine()` per single-file TypeScript program. Call `engine.scene(nodes)` once. Choose either standalone solids or a section domain. Each body belongs to one parent or one scene root. Attach instruments and heat sources to the final body instance.

| Method | Behaviour |
| --- | --- |
| `.view({ mode, plane, z })` | Choose `View.Model` or `View.Section`, `Plane.XY` and a signed `Length` offset. This sets the starting camera and cut plane for a gas domain. |
| `.backend(Backend.Metal)` | Selects Metal rendering. Solver dimensionality depends on the scene. |
| `.gravity(acceleration)` | Sets solid-scene gravity. The default magnitude is 9.81 m/s². |
| `.resolvers(...modes)` | Selects solid physics. All modes are enabled by default. `Resolver.Contact` requires `Resolver.Mechanics`. Heating requires both `Resolver.Thermal` and `Resolver.PhaseChange`. |
| `.register(...controls)` | Accepts sliders in either mode, gauges and graphs for solids, and manual buttons for sections. |
| `.play()`, `.pause()` | Select the initial playback state. |

Solid scenes accept 1–64 bodies, one optional `atmosphere({ pressure, temperature })` and heat sources. The environment defaults to 1 atm and 298.15 K. Supply temperature as a number in kelvin. `heatSource(power).attach(body)` applies nonnegative power to an aluminium body. Include the returned heater in the scene.

Solid mechanics advances in 1 ms steps with planar translation, disk rotation and discrete contacts on outer envelopes. Cutouts affect mass properties. Heating tracks uniform temperature and liquid fraction with fixed geometry. This model does not calculate internal stress, fracture or liquid flow.

## Measurements

`gauge(output)` displays a reading. `graph(output)` plots its history. Both accept `.label(title)`. A graph also accepts `.history(window)` with a positive `Duration`. Register the resulting instruments with the engine.

| Solid property | Meaning | Display |
| --- | --- | --- |
| `.mass` | Derived from material density and volume | `.unit("kg")`, `"g"` or `"mg"` |
| `.volume` | Net geometric volume | mm³ |
| `.inertia` | Mass moment of inertia | kg·m² |
| `.height` | Centre Y coordinate | `.unit("mm")` or `"m"` |
| `.temperature` | Uniform body temperature | K |
| `.liquidFraction` | Fraction melted | % |

## Section domains

`engine.domain({ solver, width, height, depth, resolution, sponge, freeAirLOD, stepsPerTick })` selects the gas grid. The five lengths are constant quantities. Resolution is 0.25 or 0.5 mm per cell. Use whole cells, 256–1536 columns, 112–768 rows, at most 800,000 XY cells and 1–100 mm depth. The total storage budget is 830,000 cells, including off-plane layers.

| Solver | Gas state and supported geometry |
| --- | --- |
| `FlowSolver.Planar` | Compressible XY flow with uniform section depth and moving boundaries. |
| `FlowSolver.Local3D` | A Cartesian XYZ volume in the stationary annulus exchanges gas with a planar grid. Moving bodies couple to the planar grid. Requires one `.annulus(...)`. |
| `FlowSolver.Volume3D` | The entire domain uses Cartesian XYZ cells. Supports fixed geometry, ideal gas and an open exterior. Omit slides, generators and annular blocks. |

`freeAirLOD?: 1 | 2 | 4` sets the exterior cell width as a multiple of `resolution`. The default is 1 for uniform spacing. Values 2 and 4 merge aligned squares of exterior gas that are reachable from an open edge. Each square advances one conservative state. At a shared boundary the coarse face averages the fluxes of all adjacent fine faces. The solver keeps the outer boundary, fills, flow gauges, the local 3D patch, walls and moving envelopes on the fine grid. The sponge uses the distance from the coarse cell centre. The full fine storage footprint still counts toward the cell limit. Coarser air smooths small eddies and pressure fronts. Use 1 for comparison. Whole-volume 3D supports 1 only.

The solver defaults to local 3D when a block is present and planar otherwise. Switching the view leaves the solver unchanged. Both volumetric modes use the same Metal finite-volume kernel. They evolve density, three momentum components, total energy and species. The negative Z half mirrors the positive half. Initial fills extend through the open layers in their XY footprint. Asymmetric Z geometry, viscosity and combustion are outside this model.

A local block joins a turned section by radius at each axial end. Each open voxel connects to the matching upper or lower radial band. The volume side resolves the radial component into Y and Z. The section side combines projected fluxes, with mirrored depth counted once per physical face. Radial openings also respect the drill footprint. A closed face carries no gas. This is a reduced coupling at the edge of the local block.

Whole-volume depth must contain an odd number of cells. With `N` depth cells, the solver stores `(N + 1) / 2` planes. The central plane lies at Z = 0. The nearest solved plane supplies off-centre readings. Speed includes all three components. Arrows show the projection in the displayed plane. In local mode the live XY section is at Z = 0 and the YZ inset samples the volume. Other cuts show geometry.

Keep design IDs, material definitions, positions, dimensions, controls and solver settings together at the beginning of the file. Use TypeScript enums for discrete choices and typed constants for quantities. Keep assembly placements in the form `assembly(id).at(x, y)` with literal names and millimetre arguments to retain direct manipulation.

### Assembly operations

| Operation | Meaning |
| --- | --- |
| `assembly(id).at(x, y)` | Creates a local origin with positive Y pointing down. Nested names form dot-separated paths. |
| `profile.at(x, y).name(id)` | Creates a positioned feature. Rectangles use the upper left corner and circles use the centre. |
| `polygon(points).name(id)` | Creates a feature from ordered pairs of lengths. |
| `.add(...items)` | Appends features or nested assemblies in order. `engine.add(...nodes)` appends section roots after the scene list. |
| `.subtract(...features)` | Removes earlier material with positioned rectangles or circles. |
| `.revolve(axisY, options)` | Defines the local axis for turned geometry. Options include `ports`, `vertical` and `bridge` with `x`, `width`, `inner`, `outer`. Supply at least one turned assembly. |
| `freeAir(x, y)` | Marks an exterior gas cell as a scene node. |
| `.fill(id, spec)` | Sets initial gas within `x, y, width, height` at absolute `pressure`. Optional `helium` gives the mass fraction with air as the remainder. Initial conditions apply on reset. Up to seven fills are supported. |
| `.generator(region, { active, target, rate })` | Attaches one controllable mass source to a named fill. A stationary generated region may specify `capacityMM3` on its fill. |
| `.annulus({ x, axis, length, inner, outer })` | Defines a grid-aligned volume between two radii, starting at local X. Keep it clear of the swept motion envelope and supply weights. |

### Motion and controls

`slide(id, travel)` returns an assembly with guided X travel. Up to eight slides are supported. `Travel` requires a `stroke` and either a `mass` or a `material` for mass derived from revolved geometry. A bonded rubber segment may set `backTravel` to a grid-aligned length for negative travel from its rest position. The swept region must clear stationary walls. The default is zero. Optional fields include `damping`, `motorForce`, `color`, `coil` and `bond`.

- `RubberLaw` defines `name`, `density`, shear modulus `shear` and `damping`.
- `ReturnSpring` defines `fixedX`, `movingX`, `y`, `radius`, `freeLength` and stiffness `rate`.
- `bond` references an earlier sibling by `to` and specifies `material`, `width`, `thickness` and optional `bendDegrees`. Compliance uses reduced shear and bending modes.
- `button(label, key, target)` binds a unique single key to a manual target between 0 and 1.

### Section probes and time

`engine.measure(namedProbes)` accepts up to 16 named readings. A probe path identifies a region within the assembly tree.

| Probe | Reading |
| --- | --- |
| `flux({ x, y, height })` | Signed mass flow across a vertical line in g/s, positive to the right |
| `lipOpening(path)` | Radial displacement in mm |
| `lipFlow(path)` | Signed mass flow through the tip section in g/s |
| `shearOffset(path)` | Displacement relative to the immediate parent in µm |
| `annulusFlow()` | Signed flow in g/s across the Y midline, summed across X and both Z halves. Positive points upward. |
| `annulusPressure(region)` | Absolute pressure in bar for `"upper"`, `"middle"` or `"lower"` |
| `refillRate()` | Source flow in g/s |

`stepsPerTick` accepts a fixed batch of 1–128 nominal ticks or `"auto"`. The default is 64. Mechanics and source integration run every 16 nominal ticks. Adaptive gas updates can retry an interval with smaller steps. Only accepted intervals advance simulated time. The live timeline can prioritize solver throughput, refresh more often or pace a run toward a target in simulated milliseconds per wall second. A rate target changes scheduling and leaves the integration clock alone. A requested rate above available throughput runs as fast as the solver allows.
