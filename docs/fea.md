# Linear static elasticity

`cad/fea.hpp` exposes a 3D, small-strain solver for one homogeneous, isotropic solid. The bar helper generates a tetrahedral mesh and exercises the same assembly and solver as a caller-supplied mesh.

```cpp
#include "cad/fea.hpp"
using namespace cad::literals;

constexpr cad::Material aluminium{
    .density = 2700_kg_m3, .youngsModulus = 68.9_GPa,
    .poissonsRatio = 0.33, .yieldStrength = 276_MPa
};
auto result = cad::fea::solveBar(24_mm, 8_mm, 8_mm, aluminium, 150_N, 12);
```

The last argument gives the number of cells along the length. The cross-section uses approximately the same spacing. Each cell contains six tetrahedra. Each minimum-coordinate plane restrains its normal displacement, allowing Poisson contraction. A uniform traction on the far end applies the total axial force.

For a bar of area `A`, length `L` and Young’s modulus `E`, the expected axial stress is `F/A` and the signed extension is `FL/(EA)`. The example gives 2.34375 MPa and 0.8164 µm. `tests/engine/fea_test.cpp` checks extension, contraction, stress and yield margin. It also tests pure shear, hydrostatic pressure, gravity and failure cases.

## Custom meshes

Call `solveLinearStatic(mesh, material, conditions, options)` with coordinates in metres and zero-based node indices. Supply a connected, conforming mesh with shared triangular faces. The solver checks element degeneracy, node connectivity and the six global rigid modes. The caller is responsible for face membership, winding and local mechanisms such as two volumes joined at only a point.

| Condition | Target and load |
| --- | --- |
| `FixXYZ`, `FixX`, `FixY`, `FixZ` | Set the selected displacement components to zero on a node tag. |
| `Force` | Distribute total newtons along the normalized direction, by triangle area on a face tag or equally across a node tag. Face tags take precedence. |
| `Pressure` | Apply pascals on outward-wound triangles. Positive pressure acts inward. |
| `Gravity` | Apply acceleration in m/s² along the normalized direction to the whole mesh using density in kg/m³. |

The solver assembles 3 × 3 sparse stiffness blocks and runs Jacobi-preconditioned conjugate gradients. It verifies `‖f − Ku‖/‖f‖` on the constrained system before returning. A zero right-hand side returns zero displacement. Invalid inputs raise `std::invalid_argument` and solver breakdown or nonconvergence raises `std::runtime_error`.

Displacements are in metres. The bar helper also reports the average signed axial displacement at the loaded end. Von Mises stresses are in pascals. Nodal values are volume-weighted averages for display. The safety factor uses yield strength divided by peak element stress, with infinity for zero stress. `passed` compares this ratio with `targetSafetyFactor`.

This stage has no automatic CAD tetrahedralization, contact, dynamics, large deformation, or plasticity. The residual checks the algebraic solve. Assess discretization error separately by refining the mesh, especially near corners and concentrated loads. Linear tetrahedra can be overly stiff for nearly incompressible materials.
