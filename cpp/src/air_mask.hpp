#pragma once
#include "cad/air.hpp"
#include <Jolt/Jolt.h>
#include <Jolt/Physics/Body/Body.h>
#include <Jolt/Physics/Collision/CollisionCollectorImpl.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/ConvexHullShape.h>
#include <algorithm>
#include <cmath>
#include <stdexcept>

namespace cad::air {
// Sample the same convex solids used by rigid contact. Work in cell units
// with integer coordinates at cell centres, including for oblique grids.
class Mask {
    static constexpr unsigned axes=3, centre=axes;
    static constexpr float edgeTolerance=1.e-5f; // grid cells, for coincident hull edges
    static constexpr float parallelTolerance=1.e-7f;
    static constexpr auto badShape="Free air requires convex CAD hulls or boxes";

    struct Hull {
        JPH::AABox bounds;
        std::vector<JPH::Plane> planes;
    };
    struct Mark {
        unsigned index, slot; // centre or crossing in the positive axis direction
        bool operator==(const Mark&) const = default;
    };
    struct Geometry {
        JPH::AABox bounds;
        std::vector<Hull> hulls;
        std::vector<Mark> marks;
        unsigned thinAxis=centre;
        JPH::Vec3 position=JPH::Vec3::sZero();
        JPH::Quat rotation=JPH::Quat::sIdentity();
        const JPH::Shape *source=nullptr;
    };

    const std::array<unsigned,axes> count, stride;
    const float pitch;
    const JPH::Vec3 first;
    const JPH::Mat44 toGrid;
    std::vector<Geometry> geometry;
    std::vector<JPH::Plane> planes;
    std::vector<Mark> scratch;
    bool initialized=false;

    static JPH::Vec3 vector(Vec3 v) { return {float(v.x),float(v.y),float(v.z)}; }
    static JPH::Vec4 column(Vec3 axis) { return JPH::Vec4(vector(axis),0); }

    // Flatten compounds, offset centres of mass and scaled hulls once per
    // shape. The resulting planes stay relative to the body's mass centre.
    void prepare(Geometry& g,const JPH::Shape *shape) {
        g.source=shape;
        g.hulls.clear();
        g.bounds=shape->GetLocalBounds().Scaled(JPH::Vec3::sReplicate(1/pitch));
        const auto size=shape->GetLocalBounds().GetSize();
        g.thinAxis=size.ReduceMin()<pitch ? unsigned(size.GetLowestComponentIndex()) : centre;
        JPH::AllHitCollisionCollector<JPH::TransformedShapeCollector> leaves;
        shape->TransformShape(JPH::Mat44::sIdentity(),leaves);
        for (const auto& part:leaves.mHits) {
            const auto scale=part.GetShapeScale()/pitch;
            const auto local=JPH::Mat44::sRotationTranslation(part.mShapeRotation,part.mShapePositionCOM/pitch);
            auto& h=g.hulls.emplace_back();
            h.bounds=part.mShape->GetLocalBounds().Scaled(scale).Transformed(local);
            auto append=[&](JPH::Plane plane) {
                h.planes.push_back(plane.Scaled(scale).GetTransformed(local));
            };
            switch (part.mShape->GetSubType()) {
            case JPH::EShapeSubType::ConvexHull:
                for (auto p:static_cast<const JPH::ConvexHullShape&>(*part.mShape).GetPlanes()) append(p);
                break;
            case JPH::EShapeSubType::Box: {
                const auto half=static_cast<const JPH::BoxShape&>(*part.mShape).GetHalfExtent();
                for (auto n:{JPH::Vec3::sAxisX(),JPH::Vec3::sAxisY(),JPH::Vec3::sAxisZ()}) {
                    append(JPH::Plane(n,-n.Dot(half)));
                    append(JPH::Plane(-n,-n.Dot(half)));
                }
                break;
            }
            default: throw std::invalid_argument(badShape);
            }
        }
    }

    void sweep(unsigned a,const JPH::AABox& box,const JPH::Plane *sheet) {
        const unsigned b=(a+1)%axes, c=(a+2)%axes;
        const float last=float(count[a]-1);
        if (sheet && std::abs(sheet->GetNormal()[a])<parallelTolerance) return;
        const auto lower=[&](unsigned d) { return unsigned(std::ceil(std::max(0.f,box.mMin[d]-edgeTolerance))); };
        const auto upper=[&](unsigned d) { return unsigned(std::floor(std::min(float(count[d]-1),box.mMax[d]+edgeTolerance))); };
        const unsigned j0=lower(b), j1=upper(b), k0=lower(c), k1=upper(c);
        for (unsigned k=k0;k<=k1;++k) for (unsigned j=j0;j<=j1;++j) {
            float lo=0, hi=last;
            if (sheet) {
                // A sub-cell plate blocks just one link normal to each
                // crossing. Crossing a cell centre must not consume a
                // whole layer of gas. Break ties toward one physical side.
                const auto n=sheet->GetNormal();
                const float t=(edgeTolerance-sheet->GetConstant()-n[b]*j-n[c]*k)/n[a];
                if (t<0 || t>=last) continue;
                lo=hi=t;
            }
            // Clip the whole centre line to this hull. Marking the union
            // of the resulting intervals preserves holes in compound parts.
            for (const auto& plane:planes) {
                const auto n=plane.GetNormal();
                const float d=edgeTolerance-plane.GetConstant()-n[b]*j-n[c]*k;
                if (n[a]>parallelTolerance) hi=std::min(hi,d/n[a]);
                else if (n[a]<-parallelTolerance) lo=std::max(lo,d/n[a]);
                else if (d<0) hi=-1;
                if (lo>hi) break;
            }
            if (lo>hi) continue;
            const auto base=stride[b]*j+stride[c]*k;
            const unsigned begin=unsigned(std::ceil(lo)), end=unsigned(std::floor(hi));
            if (sheet || begin>end) {
                // A wall fits entirely between two unoccupied cell centres.
                scratch.push_back({base+stride[a]*end,a});
            } else if (a==0) {
                // One sweep suffices for centres, all three for thin links.
                for (auto i=begin;i<=end;++i) scratch.push_back({base+i,centre});
            }
        }
    }

    void raster(const Geometry& g) {
        const auto rotation=toGrid*JPH::Mat44::sRotation(g.rotation);
        auto pose=rotation;
        pose.SetTranslation(toGrid.Multiply3x3(g.position-first)/pitch);
        const JPH::AABox domain{JPH::Vec3::sReplicate(-edgeTolerance),
            JPH::Vec3(float(count[0]-1),float(count[1]-1),float(count[2]-1))+JPH::Vec3::sReplicate(edgeTolerance)};
        scratch.clear();
        // Reject a whole compound before testing its constituent hulls.
        if (!domain.Overlaps(g.bounds.Transformed(pose))) return;
        for (const auto& h:g.hulls) {
            const auto box=h.bounds.Transformed(pose);
            if (!domain.Overlaps(box)) continue;
            planes.clear();
            for (const auto& p:h.planes) planes.push_back(p.GetTransformed(pose));
            const bool thin=g.thinAxis!=centre;
            JPH::Plane sheet;
            if (thin) sheet=JPH::Plane::sFromPointAndNormal(pose*h.bounds.GetCenter(),rotation.GetColumn3(g.thinAxis));
            for (unsigned a=0;a<axes;++a) sweep(a,box,thin ? &sheet : nullptr);
        }
    }

    void paint(const Geometry& g,BodyId id) {
        for (auto [index,slot]:g.marks) {
            if (slot==centre) solid[index]=id;
            else walls[index][slot]=id;
        }
    }

public:
    std::vector<BodyId> solid;
    std::vector<std::array<BodyId,axes>> walls;

    Mask(const Grid& grid,double scale)
        : count{grid.width,grid.width,grid.depth},stride{1,grid.width,grid.width*grid.width},
          pitch(float(grid.spacing*scale)),first(vector(grid.first*scale)),
          toGrid(JPH::Mat44(column(grid.axes[0]),column(grid.axes[1]),column(grid.axes[2]),
                            JPH::Vec3::sZero()).Transposed3x3()),
          solid(stride.back()*grid.depth,fluid),walls(solid.size(),{fluid,fluid,fluid}) {}

    // Rigid poses can change much more frequently than the discrete mask.
    // Retain unchanged bodies and only rebuild topology when marks change.
    bool update(const std::vector<JPH::Body*>& bodies) {
        bool changed=!initialized || geometry.size()!=bodies.size();
        for (auto i=bodies.size();i<geometry.size();++i) paint(geometry[i],fluid);
        geometry.resize(bodies.size());
        for (BodyId i=0;i<bodies.size();++i) {
            auto& g=geometry[i];
            const auto& body=*bodies[i];
            const auto p=body.GetCenterOfMassPosition();
            const auto q=body.GetRotation();
            if (g.source==body.GetShape() && g.position==p && g.rotation==q) continue;
            if (g.source!=body.GetShape()) prepare(g,body.GetShape());
            g.position=p;
            g.rotation=q;
            raster(g);
            if (scratch==g.marks) continue;
            paint(g,fluid);
            g.marks.swap(scratch);
            changed=true;
        }
        if (changed) for (BodyId i=0;i<geometry.size();++i) paint(geometry[i],i);
        initialized=true;
        return changed;
    }
};
} // namespace cad::air
