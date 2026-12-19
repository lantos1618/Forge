# Loaded arm

Choose **File → Loaded arm** in Forge. The left end of the arm is clamped. The load acts downward across the entire right end. Switch between **Live** and **Baked** at the top of the viewport.

- **Live** opens by default. Drag the ruler or change **Load N** to solve at a specific force. The arrow keys change the load by 1 N. **Space** plays or pauses a sweep. At 1× a complete sweep targets four seconds of viewing time. The axis is force in newtons. Each result is a static equilibrium. Changing dimensions or resolution rebuilds the finite-element mesh.
- **Baked** prepares eleven load levels from zero to **Load N**. Drag the ruler or use **←** and **→** to compare them. The chart button jumps to the first sample with peak stress. Switching back to Live solves the force selected in **Load N**.

The circular **Reset** arrow immediately left of **Play** or **R** pauses the sweep at its lowest load. In Live this solves at 0 N. In Baked it returns to the first saved result and keeps the selected maximum.

The floating readout reports the actual volume mesh. At resolution 48 it uses **48 × 8 × 6 cells**, **13,824 four-node tetrahedra** and **3,087 nodes**. Render FPS counts presented frames. Solver updates/s counts new results in the last second and drops to zero between edits. The last solve time stays visible. Baked playback uses one linear solution scaled to eleven forces.

## Frequency view

Click the **waveform** button in Live or Baked for the first three unloaded bending frequencies in the load plane. The default model gives approximately **1.06, 6.66 and 18.7 kHz**. Lengthening the arm lowers these frequencies. The load sweep consists of independent equilibria, so changing its playback speed or the applied load leaves the estimates unchanged.

The [model](../examples/01-loaded-arm.ts) uses an [Euler–Bernoulli cantilever approximation](https://emweb.unl.edu/Mechanics-Pages/Scott-Whitney/325hweb/Beams.htm) based on the span, cross section, density and Young’s modulus. It assumes a rigid clamp and neglects preload, shear and rotary inertia. Expect larger errors for short, thick arms and higher modes. The panel reports natural frequencies only. The static stress solve supplies no vibration amplitudes or microphone recording.

## Controls

- **Load N** sets the applied force from 0 to 600 N. It also sets the highest load in the baked sweep. Try halving it and watching the stress and deflection halve.
- **Section** shows the entire arm, a longitudinal cut exposing its interior from the front, or a cross-section looking into the half nearest the clamp. The cuts follow grid planes nearest the centre. They leave the stiffness and loads unchanged.
- **Displacement scale** exaggerates the displayed bend. Set it to 1 to see physical displacement. The numeric tip measurement always gives the mean downward deflection of the loaded end in millimetres. Exports use the whole arm at physical scale for the selected load.
- **Length**, **width** and **thickness** change the geometry in millimetres.
- **Resolution** sets the number of mesh cells along the length. Increase it to check how much a result depends on mesh spacing.

## Reading the colours

Blue means zero von Mises stress. Cyan and yellow correspond to one third and two thirds of the illustrative yield stress. Red means the stress has reached or exceeded that reference. The surface interpolates volume-weighted nodal values. The readout reports the highest stress in an individual tetrahedron, which can exceed any visible surface value.

The default 96 × 16 × 12 mm arm at 380 N deflects about 0.622 mm at the tip. The peak element stress is about 82.55 MPa. The display magnifies displacement eight times. The 48 × 8 × 6 cells contain 13,824 tetrahedra sharing 3,087 nodes.

The aluminium uses an illustrative elastic modulus of 69 GPa, Poisson ratio of 0.33 and yield stress of 90 MPa. These values have no alloy or temper calibration. Above yield, the solver continues the linear elastic calculation. It cannot predict permanent bending or fracture. The fixture locates the clamp in CAD. Its bolts and contact compliance are outside the solid being solved. Peak stress near a sharp clamp can depend strongly on the mesh, and coarse linear tetrahedra can underestimate bending.

## Build a study

The [design](../examples/01-loaded-arm.ts) registers a linear static study on one uncut rectangular extrusion. Positive force acts along local −Z. The native [Tet4 solver](../engine/materials/fea_tet4.cpp) fixes all degrees of freedom on the minimum-X face and integrates uniform traction over the maximum-X face. For a different design, replace `parts.arm` with the solid you want to study.

```ts
const tip = b.stress(model, {
  analysis: Analysis.LinearStatic,
  loadCase: BarLoad.Cantilever,
  bar: parts => parts.arm,
  force: settings => u.N(settings.loadN),
  resolution: settings => settings.resolution,
})
const design = createEngine({ controls, model, stress: { tip } })
const result = await design.stress.tip.solve()
```

Both force and resolution also accept constants. Omitting `loadCase` selects the axial test. The [surface helpers](../sdk/StressSurface.ts) take the result, CAD mesh part, resolved rotation and yield stress. In Live, `cantileverSample` reads the nodal fields on the selected planes for a single applied load. In Baked, `cantileverSweep` uses linear superposition to generate the load levels from one full-load solution. Each frame represents a static equilibrium. The frame index carries no time or velocity information.

## Inspect internal stress

From the repository root, run the following with the native addon built. At one quarter of the span, the top surface is in axial tension and the bottom is in compression. Equivalent stress alone cannot distinguish the two.

```sh
node --input-type=module <<'JS'
import createArm from "./examples/01-loaded-arm.ts"
const design = createArm()
const { nx, ny, nz, field, axialStress, displacements } = await design.stress.tip.solve()
const x = Math.floor(nx / 4), y = Math.floor(ny / 2)
console.table(Array.from({ length: nz + 1 }, (_, z) => {
  const node = x + (nx + 1) * (y + (ny + 1) * z)
  return { z, axialMPa: axialStress[node] / 1e6, equivalentMPa: field[node] / 1e6,
    downwardMM: -displacements[3 * node + 2] * 1000 }
}))
JS
node --test tests/sdk/loaded_arm.test.ts
```

The arrays cover the full grid in local coordinates. Each displacement occupies three consecutive entries in metres. Stress arrays use pascals. The native solver performs the linear solve in double precision. The returned display buffers use 32-bit floats.
