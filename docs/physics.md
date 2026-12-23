# What Forge simulates

**All ten examples solve equations, but each predicts different things.** The engines compute shaft speed from gas work and load while a prescribed curve supplies the heat. The enclosure predicts an impact impulse more consistently than it predicts a peak force.

Use this page when changing a solver or interpreting a result. The [numerical checks](#two-checks-you-can-repeat) vary resolution while holding the design fixed. The [Lean proofs](#checked-algebra) establish identities in exact arithmetic. Neither kind of check establishes agreement with a particular machine. The examples provide no validated hardware ratings, burst limits or calibrated sound levels.

## What changes the answer

**Solved** means the program computes a state from equations and inputs. A **reduced model** solves fewer degrees of freedom, such as a single temperature for a whole cylinder. **Prescribed** quantities are inputs, control laws or assumed histories. **Display** quantities can change what you see or hear without changing the underlying physics.

| Example | Solved state | Assumption or display choice most likely to mislead |
| --- | --- | --- |
| [01 Loaded arm](#01-loaded-arm) | 3D elastic displacement and stress in the arm | One static solution scales to eleven loads. The default view exaggerates motion 8×. |
| [02 Enclosure](#02-enclosure) | One sliding coordinate, guide and stop reactions, then a separate static test | The cover never compresses a deformable stop. The step duration sets the force scale. |
| [03 Flexure](#03-flexure) | Rigid sections coupled by elastic hinges | Stress comes from hinge rotation. Each coloured section has one bending estimate. |
| [04 Lever](#04-lever) | 3D pin contact, guide travel and coil force | A helix on screen represents an axial spring. Individual turns have no contact or vibration. |
| [05 Air piston](#05-air-piston) | Pressure, temperature and piston motion against a coil | One sealed ideal-gas volume. The cutaway creates no leak and the heater follows a prescribed pulse. |
| [06 Burst disk](#06-burst-disk) | Sheet motion, yielding, seam splits, support release and gas discharge | The sheet failure law is illustrative. A spark applies heat to one volume. |
| [07 Quick exhaust valve](#07-quick-exhaust-valve) | Two chambers, moving solids and a local 3D air field with feedback | The lip opens according to a spring law. Only the outlet neighbourhood has spatial flow. |
| [08 Four-stroke](#08-four-stroke) | Trapped charge, shaft energy, speed and optional 3D exhaust | Linkage geometry prescribes poses at each angle. Valve timing and heat release are inputs. |
| [09 V8](#09-v8) | Eight charges, one shaft and, in either 3D mode, two coupled exhaust banks | The 1D preview fixes valve backpressure at ambient and synthesizes the pipe response separately. |
| [10 Wave](#10-wave) | A dimensionless 3D reacting flow and optional two-way beam motion | The wave already exists at startup. One bending shape and illustrative units set the beam readout. |

The equations below use metres, kilograms, seconds, newtons, joules, kelvin and absolute pascals unless stated otherwise. The builder accepts many dimensions in millimetres. Gauge pressure is `p − p_ambient`. A dot denotes a time derivative and Δ a change over a step. See [units](https://github.com/lantos1618/Forge/blob/cpp/sdk/Units.ts) and [state ownership and replay](https://github.com/lantos1618/Forge/blob/cpp/docs/runtime.md).

Use the active study and its reported backend to identify what ran. A CAD model needs an explicit study to become a simulation. A live step advances state, a scripted run can calculate many samples ahead of time and replay reads saved samples. A WebGPU viewport alone tells you how the scene was drawn. It says nothing about which processor advanced the physics.

### Reproduce a result in Forge Web

Open the [loaded arm in the browser editor](https://lantos1618.github.io/Forge/#example=01-loaded-arm.ts&edit=1). At the default resolution of 13,824 tetrahedra, change `loadN:b.count(380,0,600)` to `loadN:b.count(190,0,600)`. Press **Run**. The predicted tip deflection falls from 0.622 to 0.311 mm and peak stress from 82.5 to 41.3 MPa. A linear static model should halve both when the force halves. This checks the path from source to solver and display. It leaves the material and fixture assumptions untested.

The full browser workspace runs the C++ bindings in WebAssembly and study code in a worker. The unmodified V8 can use its specialized WebGPU solver. Editing that file switches to the CPU path when you press **Run**. Record the backend along with the mesh when comparing results. Press **⌘K** or **Ctrl+K** and search for **physics** to download this guide and its Lean file.

## Two checks you can repeat

These results use the default designs, the native CPU calculations and Node 24. The runs change just one numerical control per model. Values are rounded.

| Arm cells along length | Mean tip displacement (mm) | Highest element stress (MPa) |
| ---: | ---: | ---: |
| 28 | 0.538 | 71.29 |
| 36 | 0.588 | 77.33 |
| 48 | 0.622 | 82.55 |
| 56 | 0.642 | 87.19 |

At 380 N, adding eight cells along the arm from the default 48 changes the tip by about 3% and the peak stress by about 6%. The ideal clamp makes a peak near the support especially sensitive to the mesh. A small linear-system residual can coexist with that sensitivity.

| Cover substeps per 1 ms | Step h (µs) | Peak reaction (N) | Largest substep impulse magnitude (N·s) |
| ---: | ---: | ---: | ---: |
| 2 | 500 | 375 | 0.188 |
| 4 | 250 | 807 | 0.202 |
| 8 | 125 | 1,562 | 0.195 |
| 16 | 62.5 | 3,181 | 0.199 |
| 32 | 31.25 | 6,364 | 0.199 |

With a 45 N drive, release occurs at the 4 ms decision in all five runs. Only axial loads act here, so `h × peakReactionForce` gives the largest absolute stop impulse in one substep. It excludes the rest of the contact history. **Changing the substep can change which thickness wins the optimization** because the static specimen receives the peak in newtons.

Run from the repository root after [building the SDK](https://github.com/lantos1618/Forge/blob/cpp/README.md#run-the-example).

```sh
node --input-type=module - <<'JS'
import { b, createEngine } from "./sdk/index.ts"
import { Controls, enclosure, SlideSim } from "./examples/02-enclosure.ts"
import arm from "./examples/01-loaded-arm.ts"

for (const resolution of [28, 36, 48, 56]) {
  const model = arm()
  model.set({resolution})
  const frame = (await model.live()).frames.next().value
  console.log(resolution, frame.mm, frame.peakStress / 1e6)
}
for (const substeps of [2, 4, 8, 16, 32]) {
  const physics = b.physics(enclosure, {...SlideSim, substeps})
  const slide = createEngine({controls: Controls, model: enclosure, physics})
  const run = await slide.physics.run()
  const h = physics.step / substeps
  console.log(substeps, 1e6 * h, run.peakReactionForce, h * run.peakReactionForce, run.releasedAt)
}
JS
```

## 01 Loaded arm

[Model](https://lantos1618.github.io/Forge/#example=01-loaded-arm.ts&edit=1) · [Tet4 solver](https://github.com/lantos1618/Forge/blob/cpp/engine/materials/fea_tet4.cpp) · [Display](https://github.com/lantos1618/Forge/blob/cpp/sdk/StressSurface.ts) · [FEA tests](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/fea_test.cpp) · [Arm tests](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/loaded_arm.test.ts)

The solver clamps the entire minimum-X end of the arm and applies a uniform downward traction to the other end. Six linear tetrahedra fill each cell. With displacement u, Young’s modulus E, Poisson ratio ν, strain-displacement matrix B and elastic tensor C, the small-strain system is

```text
ε = (∇u + ∇uᵀ)/2
μ = E/[2(1+ν)]             λ = Eν/[(1+ν)(1−2ν)]
σ = λ tr(ε) I + 2με
Kₑ = Vₑ Bₑᵀ C Bₑ            K u = f
σ_vm² = [(σxx−σyy)² + (σyy−σzz)² + (σzz−σxx)²]/2
        + 3(σxy² + σyz² + σzx²)
```

The [linear solver](https://github.com/lantos1618/Forge/blob/cpp/docs/fea.md) checks the residual of the restrained system with preconditioned conjugate gradients. It compares the largest **element** stress to yield. Volume-weighted **nodal** averages drive colour. Crossing yield leaves the elastic law unchanged. The fixture locates the clamp and contributes no compliance.

The [cantilever regression](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/fea_test.cpp) uses a different bar, 48 × 8 × 8 mm under 150 N. At 36 × 6 × 6 cells the mean tip displacement was 0.209 mm against a beam estimate of 0.235 mm, about 11% lower. This passes the test’s 15% tolerance and improves on its coarser mesh. The analytical beam is itself an approximation.

The [frequency panel](https://github.com/lantos1618/Forge/blob/cpp/docs/loaded-arm.md#frequency-view) uses a separate unloaded beam estimate. For a rectangular section of width b and thickness t, `I_b = bt³/12` and `fₙ = βₙ² √(EI_b/(ρbt)) / (2πL²)`, where `cos βₙ cosh βₙ = −1`. There is no transient vibration solve in the sweep.

**Next check.** Compare measured tip compliance and strain at a fixed distance from the clamp over several loads. Refine the mesh at those same locations. Add fixture motion or contact if the clamp contributes appreciably to displacement.

## 02 Enclosure

[Model](https://lantos1618.github.io/Forge/#example=02-enclosure.ts&edit=1) · [Assembly](https://github.com/lantos1618/Forge/blob/cpp/engine/geometry/assembly.cpp) · [Slide update](https://github.com/lantos1618/Forge/blob/cpp/engine/physics/physics_xpbd.cpp) · [Drive and release](https://github.com/lantos1618/Forge/blob/cpp/sdk/Simulation.ts) · [Slide tests](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/physics_test.cpp) · [Restore tests](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/slide_restore.test.ts)

The scalar slide eliminates five rigid degrees of freedom. With unit guide axis a, world load P including gravity, travel x, speed v, mass m, spring rate k, rest coordinate r, viscous damping c and friction coefficient μ, each substep h computes

```text
F = a·P                        R = Fa − P                    N = |R|
D = m + h(c + hk)              p = mv + h[F + k(r−x)]
Jf = −clamp(p, −hμN, hμN)      u = (p + Jf)/D
x_free = x + hu
```

On a free step the final speed is u. Dry friction can cancel the predicted momentum exactly. At a crossed bound B, the position becomes B, the correction speed is `w = (B−x)/h` and the final speed b is `−e u` on impact or zero under sustained preload. The damper uses w. The stopping impulse and reported support are

```text
Jstop = D(w−u) + m(b−w)
stopForce = Jstop/h
peakReactionForce = max(previous peak, √(N² + stopForce²))
```

The [example](https://github.com/lantos1618/Forge/blob/cpp/docs/motion.md#guided-slide) checks the release condition on the outer clock. It transfers the peak once to a separate axial coupon of area A. For an ideal bar, `σ = F/A` and `ΔL = FL/(EA)`. The [specimen calculation](https://github.com/lantos1618/Forge/blob/cpp/docs/fea.md) cannot feed deformation back into the impact.

**Next check.** Compare impulse integrated across the whole impact and rebound speed under time refinement. Fit a force–deflection and damping law to independent contact data before using a peak load to size a part.

### From an assembly to a slide

1. Use `AssemblyBuilder` to add solids or rigid groups. Each solid contributes density times volume. Overlaps count twice.
2. Ground a body with `Mate::fix`. Flush and coplanar mates use local bounding-box support planes. Left, back and bottom face negative X, Y and Z. Group mates default to child zero. The resolver chooses the nearest normal orientation.
3. Check `Assembly::resolve().converged`. Its freedom count describes geometric mates. A single coplanar mate can still leave two translations and one rotation.
4. Create an independent state with `Assembly::slide(jointId)`. The resolved guide rotates the axis. Each fixed payload contributes once to the moving mass. The first moving solid supplies friction and restitution. The slide begins at its lower stop. Use `reset(position, velocity)` to override it.

### Loads and units

The [C++ API](https://github.com/lantos1618/Forge/blob/cpp/engine/include/cad/physics.hpp) accepts axial force in N, optional world gravity in m/s² or a world force via `stepWorld`. The caller applies displacement to the rendered pose. This path has no inter-slide collision solve. The C++ spring rest coordinate is signed. A rest value of −0.5 mm, travel of 150 mm and rate of 10 N/m give −1.505 N. The [TypeScript slide builder](https://github.com/lantos1618/Forge/blob/cpp/sdk/ModelBuilders.ts) requires nonnegative `freeLength`.

### Replaying the archived ram

Make and CTest supply the [archived trace](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/data/light-ram-0.19.0.csv) to the physics test. It initializes a 4,429 mg mass once at the first logged gas force, uses 10 N/m stiffness and 0.35 N·s/m damping, and linearly interpolates force at the midpoint of intervals of 16 × 112 ns.

The 44 samples span 5.964–25.690 ms. The test checks the first negative-velocity sample and allows 10 µm position error and 0.01 m/s speed error. One local run gave maxima of 1.29 µm and 0.00148 m/s. Logging began after extension, so the comparison covers hold and release under **supplied** force. It cannot validate gas flow or predict extension timing.

## 03 Flexure

[Model](https://lantos1618.github.io/Forge/#example=03-flexure.ts&edit=1) · [Section law](https://github.com/lantos1618/Forge/blob/cpp/engine/include/cad/mechanism.hpp) · [Jolt integration](https://github.com/lantos1618/Forge/blob/cpp/engine/physics/mechanism.cpp) · [Bending tests](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/flexure.test.ts)

The solver advances rigid segments joined by hinges about Z. For section width b, bending thickness t, hinge angle θ, viscosity η and represented length ℓ, the approximation is

```text
I = bt³/12                     κ ≈ θ/ℓ
M_elastic = −EIθ/ℓ             M_damping = −ηIθ̇/ℓ
|σ_surface| = E t |θ|/(2ℓ)
```

Each interior hinge represents the distance between adjacent segment centres. The root represents half that distance. The pad contributes inertia. The estimate misses local stress around the clamp and relief cuts, out-of-plane bending and permanent deformation.

**Next check.** The small-pull test compares displacement with `M_root L²/(3EI)` and checks that eight links improve on five. Compare the released tip history with measured frequency and decay before accepting the illustrative damping. A shell model could resolve strain around the actual cuts.

## 04 Lever

[Model](https://lantos1618.github.io/Forge/#example=04-lever.ts&edit=1) · [Contact](https://github.com/lantos1618/Forge/blob/cpp/engine/physics/mechanism.cpp) · [Coil models](https://github.com/lantos1618/Forge/blob/cpp/engine/include/cad/coil.hpp) · [Contact tests](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/mechanism.test.ts) · [Coil tests](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/coil_test.cpp)

Jolt advances rigid poses and velocities with contact impulses, friction, restitution, hinges and slides. A bounded, damped force pulls the picked point. Contact drives the carriage. Lifting the pin clear in Z removes that driving contact even when the top view overlaps. Curves in the collision geometry are faceted.

For wire diameter d, mean coil diameter D, turn count n and seat spacing s, the compression-only reduction uses

```text
s_solid = (n+1)d                δ = max(0, s_free − max(s, s_solid))
F = kδ                           G = E/[2(1+ν)]
k_quick = Gd⁴/(8D³n)             C = D/d
τ_inner,quick = [8FD/(πd³)] [(4C−1)/(4C−4) + 0.615/C]
```

**Beam** integrates a six-component compliance matrix along the helix including axial, shear, bending and torsional terms. A unit axial compression with the other end displacements and rotations restrained yields k and sampled fibre stresses. Both models apply equal and opposite seat forces, assign half the wire mass to each seat and use a separate solid-height constraint. The wire stress excludes the bind reaction. Yield is a comparison only.

**Next check.** Measure force versus seat spacing and return hysteresis. Compare first contact time and impulse under smaller timesteps and finer pin geometry. Use distributed wire dynamics and turn contact if spring vibration or binding loads matter.

## 05 Air piston

[Model](https://lantos1618.github.io/Forge/#example=05-pneumatic.ts&edit=1) · [Closed gas](https://github.com/lantos1618/Forge/blob/cpp/engine/include/cad/chamber.hpp) · [Body coupling](https://github.com/lantos1618/Forge/blob/cpp/engine/physics/mechanism.cpp) · [Piston tests](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/pneumatic.test.ts)

The piston moves against a coil, guide damping and external pressure. The solver uses the **full** circular bore. With bore area A, gas length L₀ + x, constant heat-capacity ratio γ and prescribed cumulative heat Q, the chamber update is

```text
V = A(L₀+x)                     r = V/V₀
U = pV/(γ−1)                    dU = dQ − p dV
W = Σ ΔQ · r_mid^(γ−1)          U = (U₀+W) r^(1−γ)
p = (γ−1)U/V                    T = T₀ U/U₀
F = (p−p_back)A                 k_gas = γp A²/V
```

The heater uses `Q = Q_total s²(3−2s)` with s the elapsed fraction clamped to [0,1]. Heat increments follow the exact pulse endpoints. Their volume weights use the midpoint of the heated part of each linear piston sweep. With zero heating this reduces to `pV^γ = constant`. The coloured volume has one pressure and one temperature throughout.

**Next check.** Compare pressure against travel and time, including a return stroke. Separate seal friction from gas losses with independent data. Include leakage or wall heat transfer if repeated strokes drift from the closed adiabatic prediction.

## 06 Burst disk

[Model](https://lantos1618.github.io/Forge/#example=06-burst-disk.ts&edit=1) · [Sheet](https://github.com/lantos1618/Forge/blob/cpp/sdk/Diaphragm.ts) · [Gas](https://github.com/lantos1618/Forge/blob/cpp/sdk/BurstStudy.ts) · [Sheet tests](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/diaphragm.test.ts) · [Balance tests](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/burst.test.ts)

Pressure moves the vertices of a triangular sheet with lumped masses. The solver forms membrane strain from the deformation gradient F and stored plastic strain, computes a plane-stress trial and approximates plastic flow with a radial correction. For equivalent trial stress S, hardening modulus H, accumulated plastic strain a and trial strain measure e,

```text
ε_e = (FᵀF − I)/2 − ε_p
S² = σx² − σxσy + σy² + 3τxy²
Y = Y₀ + Ha
α = (S−Y)/(S+He)  when S > Y, otherwise 0
S_new = S(1−α)                 a_new = a + αe
```

The solver caps a small-slope bending moment, splits seams after sufficient accumulated tensile strain and releases rim support at a shear threshold. Detached fragments retain inertia but lose the chamber load. There is no self-contact or fragment drag. A gap-area estimate can overcount overlaps. The sheet colours represent membrane stress. The temperature belongs to the gas.

```text
Δm = m_in − m_out
ΔU = ΔQ − p ΔV + H_in − H_out
W_sheet = (p − p_ambient) ΔV
```

Here H_in and H_out are transferred enthalpies. Heat and port exchanges bracket the mechanical step. The [reported residuals](https://github.com/lantos1618/Forge/blob/cpp/docs/burst-disk.md#inspect-the-samples) check the gas ledger. They cannot establish a correct crack path, an exterior pressure field or a physical burst threshold.

**Next check.** Compare elastic response, support reactions and residual strain with independent material and fixture data. Quantify sensitivity to mesh orientation and spacing before interpreting failure. A calibrated damage model needs independent evidence for its fracture energy and rate dependence.

## 07 Quick exhaust valve

[Model](https://lantos1618.github.io/Forge/#example=07-qev.ts&edit=1) · [Valve](https://github.com/lantos1618/Forge/blob/cpp/engine/include/cad/qev.hpp) · [Air mask](https://github.com/lantos1618/Forge/blob/cpp/engine/fluids/air_mask.hpp) · [CPU air](https://github.com/lantos1618/Forge/blob/cpp/engine/include/cad/air_solver.hpp) · [Metal coupling](https://github.com/lantos1618/Forge/blob/cpp/engine/metal/coupled_kernels.inc) · [Valve tests](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/qev_test.cpp) · [Air tests](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/air_test.cpp) · [Obstruction tests](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/air.test.ts)

The pilot and cylinder each have one mass, energy and pressure. The annulus and passage share the cylinder state. For pilot area A_p, outlet seat A_s, annulus A_a = A_p − A_s, ram area A_r and lift ℓ, the chamber volumes and shuttle load are

```text
ℓ = max(0, −x_p)
V_p = A_p(L_p−ℓ)                V_c = A_r(L_c+x_r) + V_dead + A_a ℓ
F_p = (p_p−p₀) A_p − (p_c−p₀) A_a − (p_port−p₀) A_s
gap = clamp((p_p−p_c) A_a / k_lip, 0, gap_max)
```

The shuttle travels as a rigid body. The gap approximates a one-way compliant lip. Between volume sweeps the ports exchange mass and enthalpy. The exhaust can reverse when the outlet pressure rises. The pilot vent goes to a separate reservoir.

### Ports and finite volumes

Examples 06–09 use variants of a quasi-steady ideal-gas orifice law. Subscripts u and d denote the current high- and low-pressure sides. The discharge coefficient may already be included in effective area.

```text
r = max(p_d/p_u, [2/(γ+1)]^(γ/(γ−1)))
ρ_throat = p_u r^(1/γ)/(R T_u)
v_throat = √[2 c_p T_u (1−r^((γ−1)/γ))]
ṁ = C_d A ρ_throat v_throat
```

In a fixed-volume valve exchange the pressure sensitivity is `a = (γ−1)/V`, zero for an ideal reservoir. Limiting transferred energy to `(p_u−p_d)/(a_u+a_d)` keeps the pressure ordering from reversing **within that exchange**. Later work or transport can still reverse the flow.

The outlet, the [four-stroke exhaust](https://github.com/lantos1618/Forge/blob/cpp/engine/include/cad/exhaust.hpp) and the [V8 manifold](https://github.com/lantos1618/Forge/blob/cpp/engine/include/cad/manifold.hpp) use finite volumes. For velocity v, outward normal n and total energy per volume E, their basic inviscid update is

```text
U = (ρ, ρv, E)                    p = (γ−1)(E − ρ|v|²/2)
v_n = v·n                         c = √(γp/ρ)
F_n(U) = (ρv_n, ρv v_n + (p−p₀)n, (E+p)v_n)
s = max(left |v_n|+c, right |v_n|+c)
F_face = [F_n(U_L) + F_n(U_R) − s(U_R−U_L)]/2
Δ(V_i U_i) = −Δt Σ_faces A_face F_face + integrated sources
```

An interior face contributes opposite signs to its neighbours. The CPU outlet can reduce the Rusanov velocity diffusion near slowly moving walls with a matching energy correction. Open faces exchange gas with ambient. The moving mask approximates the solids, so wall position and narrow openings depend on grid pitch. Pressure acts back on the bodies, including the loose rigid sheet. The mask can remain fixed during a batch of gas updates. Viscous layers, paper flutter and turbulent mixing are unresolved.

**Next check.** Compare integrated mass, wall impulse and port pressure under grid and contact-step refinement, including a closed [receiver](https://github.com/lantos1618/Forge/blob/cpp/docs/exhaust.md). Validate the lip response and discharge law separately against measured traces before interpreting timing.

## 08 Four-stroke

[Model](https://lantos1618.github.io/Forge/#example=08-engine.ts&edit=1) · [Cycle and crank](https://github.com/lantos1618/Forge/blob/cpp/sdk/EngineCycle.ts) · [3D port](https://github.com/lantos1618/Forge/blob/cpp/engine/include/cad/exhaust.hpp) · [Cycle tests](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/engine_cycle.test.ts) · [Exhaust tests](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/exhaust.test.ts)

A single angle θ sets a zero-offset slider crank with radius r, rod length L, bore area A and clearance length d. With θ in radians and positive descent toward the crank,

```text
x(θ) = r + L − r cos θ − √(L² − r² sin² θ)
V(θ) = A(d + x)                 τ_gas = (p − p₀) dV/dθ
K = I_eff(θ) ω²/2               τ_load = C ω |ω|
```

The effective inertia includes rotating inertia, piston translation and a slender rod approximation. The normal running step spans one crank degree. Two adiabatic volume changes surround an exchange or heat update at the midpoint volume. With H the net inward enthalpy,

```text
U_a = U_start (V_start/V_mid)^(γ−1)
U_b = U_a + ΔQ + H
U_end = U_b (V_mid/V_end)^(γ−1)
W_gas = (U_start−U_a) + (U_b−U_end)
W_shaft = W_gas − p₀ ΔV
ΔK = W_shaft − W_brake                  (free running, fixed geometry)
```

At a prescribed hand speed the grip supplies or absorbs the remaining work. Bore edits and stops have separate energy terms. The solver carries residual gas across cycles. A cam uses `lift = lift_max sin²(πu)` over its opening fraction u. Cams and poppets follow the geometry without a valve-train force solve.

The spark starts a prescribed curve `Q(s) = Q_available (1−cos(πs))/2` over 46 crank degrees, limited by retained fresh charge. No chemical kinetics or flame propagation sets this curve. **3D air** solves a local 9 × 9 × 8 exhaust field with symmetry and pressure feedback. **Estimated** and **Pulse** use an atmospheric exhaust boundary with different sound processing.

**Next check.** Compare pressure against crank angle during an unheated cycle, then compare indicated work and brake torque over independent operating points. Separate port losses, friction and the heat-release assumption. A matching average speed alone cannot identify all three.

## 09 V8

[Model](https://lantos1618.github.io/Forge/#example=09-v8.ts&edit=1) · [Cycle](https://github.com/lantos1618/Forge/blob/cpp/sdk/V8Cycle.ts) · [Manifold](https://github.com/lantos1618/Forge/blob/cpp/engine/include/cad/manifold.hpp) · [Adaptive mesh](https://github.com/lantos1618/Forge/blob/cpp/engine/include/cad/manifold_adaptive.inc) · [Metal](https://github.com/lantos1618/Forge/blob/cpp/engine/metal/v8_kernels.inc) · [WebGPU](https://github.com/lantos1618/Forge/blob/cpp/engine/webgpu/V8.wgsl) · [Shaft tests](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/v8_solver.test.ts) · [Manifold tests](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/manifold_test.cpp) · [GPU comparisons](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/v8_webgpu.test.ts)

Each cylinder uses the four-stroke charge model. The order 1–8–4–3–6–5–7–2 fixes the phase offsets, with one opportunity to fire per 90° of rotation. The crank couples the eight loads. For free running at fixed geometry,

```text
I_total(θ) = I_shaft + Σᵢ [I_eff(θ−φᵢ) − I_shaft]
ΔK = Σᵢ W_shaft,i − W_brake
|ω_new| = √(2K_new/I_total(θ_new))
```

**3D coupled** exchanges gas in both directions with the valve cells on each bank. **3D coarse** groups connected cells into larger volumes, preserving exterior face areas but losing internal gradients. Adaptive calculations can merge or split smaller regions. In the two-rate scheme, a slow volume waits for two transfers and applies both at synchronization. The [1D preview](https://github.com/lantos1618/Forge/blob/cpp/sdk/V8Sound.ts) runs a separate pipe audio model with fixed dimensions. Its reflected waves never affect the cylinder pressure.

A [recorded comparison](https://github.com/lantos1618/Forge/blob/cpp/docs/v8.md) found a 24 rpm final speed difference but a 43.6% relative RMS outlet audio difference between coarse and full CPU calculations over about 32 ms. Phase and measurement window matter. Backend agreement at one pitch tests implementation consistency. It leaves spatial error and experimental fit open.

**Next check.** Compare crank-angle-aligned pressure, integrated work, outlet phase and mass balance across pitches and backends. Measure port pressure and torque against a common shaft encoder. Fit on one set of speeds and evaluate on others. Account for heat transfer, friction and pipe losses where the data support them.

## 10 Wave

[Model](https://lantos1618.github.io/Forge/#example=10-detonation-wave.ts&edit=1) · [1D reference](https://github.com/lantos1618/Forge/blob/cpp/engine/include/cad/wave.hpp) · [3D solver](https://github.com/lantos1618/Forge/blob/cpp/engine/include/cad/wave_volume.hpp) · [Metal](https://github.com/lantos1618/Forge/blob/cpp/engine/metal/wave_kernels.inc) · [Beam update](https://github.com/lantos1618/Forge/blob/cpp/engine/include/cad/wave_beam.hpp) · [Beam scaling](https://github.com/lantos1618/Forge/blob/cpp/sdk/WaveBeam.ts) · [Volume tests](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/wave_volume_test.cpp) · [Beam tests](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/wave_beam.test.ts)

The [benchmark](https://github.com/lantos1618/Forge/blob/cpp/docs/motion.md#detonation-wave) starts with an established wave in a dimensionless 4 × 1 × 1 domain. Side walls reflect and the two axial ends transmit. The rails mark the display bounds. The front may start corrugated. Subsequent pressure and mixture fields evolve via limited MUSCL–Hancock reconstruction, HLLC fluxes and split source steps.

With unreacted mass fraction z and model energy scale Q, the solver stores

```text
U = (ρ, ρv, E, ρz)
E = p/(γ−1) + ρ|v|²/2 + Qρz
p = (γ−1)(E − ρ|v|²/2 − Qρz)
```

The thresholded source decays unreacted mass exponentially while holding total energy fixed. Disabling reaction still transports the mixture. This is a numerical benchmark with no material-specific chemistry or prediction of initiation.

For the flexible beam, s is the normalized height, q is tip displacement and φ is an assumed shape. In consistent units before nondimensionalization,

```text
φ(s) = s²(3−s)/2                 x_wall = x_rest + φq
m = (33/140) ρ_s A L             k = 3EI/L³
c = 2ζ√(mk)                      f = Σ_faces φ(p_left−p_right) ΔA
m q̈ + c q̇ + kq = f
```

**Net load** omits φ. The modal equation uses the weighted load f. At each gas substep the modal update and moving walls use the same midpoint velocity for displacement and work. The solver merges small fluid strips near the wall. The reported force and stress depend on illustrative reference scales of 100 kPa and 100 kg/m³. The beam can bend in one plane and cannot fracture. The rigid option holds q at zero while retaining the obstruction.

**Next check.** Reproduce the planar, unobstructed 1D comparison and check mass and total energy including open-end flux, beam storage and damping. Refine the beam’s wetted area independently of its bending model. Compare a second mode against independent structural data before interpreting tip or stress histories.

## What you hear

[Source processing](https://github.com/lantos1618/Forge/blob/cpp/sdk/ExhaustSound.ts) · [Shell model](https://github.com/lantos1618/Forge/blob/cpp/engine/acoustics/HousingRadiation.hpp) · [Camera](https://github.com/lantos1618/Forge/blob/cpp/engine/acoustics/CameraWave.hpp) · Browser audio (`web/audioDsp.ts`) · Room (`web/audioRoom.ts`) · Audio tests (`tests/web/audio.test.ts`)

| Signal | What the signal represents |
| --- | --- |
| Pressure probe | A local pressure history. In a jet it includes flow pressure as well as sound. |
| Housing | Chamber pressure drives two damped modes for barrel expansion and end-plate bending. Their motion does not feed back into the gas. |
| Filtered flow | A derivative of mass flow. The four-stroke Estimated option adds seeded noise scaled by estimated jet power. Pulse omits the noise. |
| Coupled V8 camera | Each outlet contributes a compact source from changing volume flow. Direct exhaust monitoring instead uses outlet gauge pressure. |
| Camera and room | A normalized free-air impulse response and optional illustrative room reflections. The CAD assembly supplies no acoustic obstacles here. |

The shell estimate uses `p_ref ≈ ρ_air (d²V_swept/dt²)/(4πr_ref)`. Camera propagation uses the linear equation `∂²p/∂t² = c²∇²p` for a normalized source. Gain, filtering, compression and live smoothing affect playback. A dBFS plot measures a digital signal. For physical sound levels, compare unsmoothed pressure and calibrated microphone traces at known positions with matched bandwidth. The [mower recording](https://github.com/lantos1618/Forge/blob/cpp/docs/engine.md#compare-with-a-recording) compares spectra from different sources.

## Checked algebra

[Physics.lean](../proofs/Physics.lean) imports only Lean’s bundled `Std`. Run from the repository root with Lean 4.24.0 on the path. No Lake project or Mathlib checkout is needed.

```sh
lean --version
lean -DwarningAsError=true proofs/Physics.lean
```

The file has eight proofs over exact rational numbers. Lean checks the equations written there. It does not read the solver source, establish floating-point bounds, prove convergence or validate the models against measurements. The slide and beam results assume the indicated implicit equation after clearing its denominator. The physical mass and nonnegative stiffness and damping make that denominator positive for positive steps.

| Theorem | Exact claim and boundary | Numerical counterpart |
| --- | --- | --- |
| `hydrostaticShift` | Adding the same stress to all three diagonal components preserves squared von Mises stress. Axial stress can change. | [Shear and hydrostatic loads](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/fea_test.cpp) |
| `slideWork` | A free step balances work, stored energy, dashpot loss and numerical loss for the supplied net impulse. | [Spring and friction](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/physics_test.cpp) |
| `stopMomentum` | The two-part stop impulse closes axial momentum with the correction speed in the spring and damper. | [Impact and preload](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/physics_test.cpp) |
| `valveNoOvershoot` | With a positive sum of sensitivities the capped energy transfer cannot invert the two pressures in that exchange. | [Valve flow and reversal](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/qev_test.cpp) |
| `membraneReturn` | With nonzero denominator the yielding correction lands on the updated hardening surface. The tearing criterion is separate. | [Plastic history](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/diaphragm.test.ts) |
| `chargeBalance` | One split cylinder step accounts for gas energy, heat, enthalpy, shaft work and ambient displacement work. | [Cycle energy](https://github.com/lantos1618/Forge/blob/cpp/tests/sdk/engine_cycle.test.ts) |
| `deferredFlux` | For a nonzero slot count the two signed interface transfers cancel across the fast and slow sides at synchronization. | [Adaptive conservation](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/manifold_test.cpp) |
| `beamWork` | The midpoint update converts load work to mechanical energy and viscous loss in the single mode. | [Coupled energy](https://github.com/lantos1618/Forge/blob/cpp/tests/engine/wave_volume_test.cpp) |

The contrast between two integrators is useful. Let `E(x,v) = (mv² + kx²)/2` with x measured from rest. On a free slide substep of duration h, `j = hF + Jf` and u is the new speed. The beam uses u as its midpoint speed, f as projected load and Δt as the full step. In the Lean beam theorem h denotes half that step.

```text
slide    ΔE + hcu² + m(u−v)²/2 + k(hu)²/2 = ju
beam     ΔE + Δt cu² = Δt fu
```

The slide can lose energy even with zero damping and no load. The extra squares quantify why. The beam identity covers the mode alone. The coupled test must also account for gas work and end fluxes.

## Keeping this page current

When a model changes, update its row, equations, units and limitations in the same change. Link the implementing function and the smallest relevant test. If an identity changes, update its Lean statement and proof. Recheck the numerical examples before carrying their values forward.

Run the implementation suites separately from Lean after installing the [build dependencies](https://github.com/lantos1618/Forge/blob/cpp/README.md#run-the-example).

```sh
make -j4 test
npm test
npm run test:workspace
# After building the browser engine with npm run build:web
npm run test:portable-web
```

Keep three kinds of evidence distinct when recording a change.

1. **Algebra.** Record the identity and assumptions that Lean checked.
2. **Numerics.** Record the model settings, backend, precision, timestep, mesh, observable and error under refinement. Include boundary transfers in conservation tests. Record hardware skips explicitly.
3. **Physical validation.** Identify an independent dataset, measurement conditions, uncertainty and an acceptance criterion for the specific observable. Keep calibration and evaluation cases separate. Until that evidence exists, describe the result as a model comparison.
