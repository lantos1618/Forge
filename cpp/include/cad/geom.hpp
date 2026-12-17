#pragma once

#include "cad/ir.hpp"
#include "cad/math.hpp"
#include "cad/units.hpp"
#include <cstddef>
#include <initializer_list>
#include <memory>
#include <source_location>
#include <span>
#include <vector>

namespace cad {
struct Bounds3 { Vec3 min, max; };
// Body-local metres. Each triple is an outward CCW triangle. Each pair is
// a visible feature segment (rim or sharp corner), excluding face diagonals.
struct SurfaceMesh {
    std::vector<Vec3> triangles;
    std::vector<Vec3> edges;
};
// SI units. Inertia is about the centre of mass, aligned with world axes.
// For a uniform extrusion the xz and yz entries vanish by symmetry.
struct MassProperties {
    double mass, volume;
    Vec3 center, inertia;
    double inertiaXY;
};

namespace geometry_detail { struct Profile; }
class Solid3D;
class Shape2D {
public:
    explicit Shape2D(std::shared_ptr<const geometry_detail::Profile> profile);
    Shape2D add(const Shape2D&) const;
    Shape2D cut(const Shape2D&) const;
    Shape2D intersect(const Shape2D&) const;
    Shape2D round(Length radius) const;
    Shape2D at(Length x, Length y) const;
    Shape2D flipX() const;
    Shape2D flipY() const;
    Shape2D symX() const;
    Shape2D symY() const;
    Shape2D symXY() const;
    Shape2D grid(std::size_t nx, std::size_t ny, Length spanX, Length spanY) const;
    Shape2D tagged(TagId) const;
    FeatureRef ref() const;
    Solid3D extrude(Length depth) const;
private:
    friend class Solid3D;
    std::shared_ptr<const geometry_detail::Profile> profile_;
};

namespace b {
// As in the sketch DSL, polygon coordinate pairs use millimetres.
struct PointMM { double x, y; };
Shape2D rect(Length width, Length height,
             std::source_location site = std::source_location::current());
Shape2D circle(Length radius,
               std::source_location site = std::source_location::current());
Shape2D poly(std::initializer_list<PointMM> vertices,
             std::source_location site = std::source_location::current());
Shape2D poly(std::span<const PointMM> vertices,
             std::source_location site = std::source_location::current());
}

class Solid3D {
public:
    Solid3D material(const Material&) const;
    Material material() const;
    Solid3D at(Length x, Length y, Length z = {}) const;
    Solid3D flipX() const;
    Solid3D on(Length z) const;
    Length top() const;
    Length bottom() const;
    Bounds3 bounds() const;
    SurfaceMesh mesh() const;
    // Disjoint convex collision prisms in body-local metres. Each piece
    // contains its CCW lower ring followed by the matching upper ring.
    std::vector<std::vector<Vec3>> convexPieces() const;
    MassProperties massProperties() const;
    bool has(FeatureRef) const;
private:
    friend class Shape2D;
    Solid3D(Shape2D shape, Length depth);
    Shape2D shape_;
    Length depth_, base_{};
    Material material_{};
};
} // namespace cad
