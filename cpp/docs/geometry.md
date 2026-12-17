# Extruded profiles

The geometry API accepts typed lengths for rectangles, circles, translations, patterns and extrusions. Sketch polygons use pairs of millimetre coordinates. Rectangles and circles start at the origin. Extrusions grow in positive Z. A grid spans the first and last centres on each axis and a one-element axis stays centred.

```cpp
#include "cad/geom.hpp"
using namespace cad;
using namespace cad::literals;

constexpr TagId mountKey = tagId("mounts");
const auto mounts = b::circle(2_mm).grid(2, 2, 70_mm, 40_mm).tagged(mountKey);
const auto frame = b::rect(80_mm, 50_mm)
    .cut(b::rect(60_mm, 30_mm)).cut(mounts)
    .extrude(3_mm).material(Material{.density = 2700_kg_m3});
const auto properties = frame.massProperties();
```

For this profile the analytic volume is `(80 × 50 − 60 × 30 − 4π × 2²) × 3` mm³. The expected mass is approximately 17.4128 g. The test also checks the offset holes' contributions to inertia.

## Rounded sketches

Call `.round(radius)` directly after `rect`, before moving or combining the sketch. The radius must be positive and at most half the shorter side. Both APIs build the profile from straight strips and circular corners. At the maximum radius a rectangle becomes a capsule and a square becomes a disk.

```cpp
const auto slot = b::rect(16_mm, 4_mm).round(2_mm).at(0_mm, -8_mm);
const auto plate = b::rect(60_mm, 30_mm).cut(slot).extrude(3_mm);
```

```ts
const slot = b.rect(16, 4).round(2).at(0, -8)
const plate = b.rect(60, 30).cut(slot).extrude(3)
```

This slot removes an area of `12 × 4 + 4π` mm². Extrusion preserves the same cross-section through the plate depth.

## What the kernel computes

The kernel splits the X axis at segment ends, circle extrema and intersections. It combines ordered vertical crossings within each interval using union, difference or intersection. Polygon interiors follow the even–odd rule. The sweep integrates the remaining area and its first and second moments. Lines use two-point Gauss integration. Circular arcs use 16-point angular quadrature to avoid a singular derivative at the ends. The extrusion has uniform density.

- `bounds()` gives the minimum and maximum in metres before an assembly applies its body pose.
- `massProperties()` gives kilograms, cubic metres, the centre in metres and inertia about that centre in kg·m². `inertia` holds the three diagonal entries and `inertiaXY` holds the signed off-diagonal entry. XZ and YZ are zero for these extrusions.
- `flipX()` reflects the X coordinate. `symX()` unions a profile with its reflection. Translations accumulate. `on(z)` sets the base height directly.
- `has(ref)` checks membership in the source expression tree. The default tag derives from the primitive type, source filename, line and column. Use explicit unique keys for identifiers that must survive code movement or repeat calls from the same site. A source tag can remain present after another cut removes the corresponding boundary.

## Drawing a solid

```cpp
const cad::SurfaceMesh surface = frame.mesh();
const auto triangles = surface.triangles.size() / 3;
const auto outlineSegments = surface.edges.size() / 2;
```

`mesh()` returns body-local positions in metres, including the solid's own placement and base height. Each consecutive triple in `triangles` winds counterclockwise when seen from outside. Each pair in `edges` describes one outline segment. Apply the body's resolved pose once when drawing an assembly. The C interface's `cad_mesh` already applies this transform.

The mesh and mass calculations share the same boolean sweep. Adjacent strips use the same vertices where a hole or a new region starts. The tessellator adds walls only on exposed boundaries. It uses the original curve tangents to identify sharp corners, so triangulation diagonals and smooth arc joins stay out of the outline. Circular arcs use a maximum chord angle of 1/128 turn. Mass, bounds and inertia use the original profile independently of display resolution.

## Scope

The kernel processes uniform straight extrusions. General solid booleans, persistent face identifiers, solid fillets and automatic conversion to a finite element volume mesh remain separate work. Intersection tests use floating point and the sweep compares near-coincident crossings at a scale relative to the profile width. Very thin features and widely separated coordinate scales need independent checks. Empty profiles raise a domain error on evaluation.
