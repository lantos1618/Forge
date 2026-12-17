#pragma once
#include "cad/air.hpp"
#include <simd/simd.h>
#include <array>
#include <cmath>

namespace viewer::air {
// The unlit colour represents gauge pressure in the outer domain. A
// symmetric asinh scale preserves small pressure disturbances near ambient.
constexpr float kneePa=500.f, rangePa=1.e5f, millimetres=1000;
constexpr std::array<simd_float3,3> palette{{
    {0.11f,0.30f,0.83f},{0.83f,0.89f,0.92f},{0.95f,0.25f,0.07f}
}};
constexpr unsigned fieldsPerCell=5;
inline simd_float3 vector(cad::Vec3 p) { return {float(p.x),float(p.y),float(p.z)}; }

// Matches AirDisplay in Viewport.metal. Each draw instance is one plane.
// Coordinates in the slice basis are cell boundary units, so cell centres
// have half-integer coordinates and floor() locates the exact solver cell.
struct Display {
    simd_float4x4 world;
    simd_float3 corner,du,dv,layer;
    simd_uint4 shape;
    simd_float4 scale;
    simd_float3 right,up,normal;
    std::array<simd_float3,3> colours;
};
inline Display display(const cad::air::Grid& grid,float ambient,float range,
                       simd_float4x4 camera,simd_float4 plane) {
    Display d{};
    d.shape={grid.width,grid.width,grid.depth,1};
    const float pitch=float(grid.spacing*millimetres);
    auto corner=vector(grid.first)*millimetres;
    d.colours=palette;
    d.scale={ambient,pitch,kneePa,std::asinh(range/kneePa)};
    d.right=simd_normalize(camera.columns[0].xyz);
    d.up=simd_normalize(camera.columns[1].xyz);
    d.normal=plane.xyz;
    const bool sliced=simd_length_squared(d.normal)>0;
    const auto normal=sliced?d.normal:simd_normalize(camera.columns[2].xyz);
    simd_float3 n{};
    unsigned k=0;
    for (unsigned i=0;i<grid.axes.size();++i) {
        const auto axis=vector(grid.axes[i]);
        d.world.columns[i]=simd_make_float4(pitch*axis,0);
        corner-=axis*(pitch/2);
        n[i]=simd_dot(normal,axis);
        if (std::abs(n[i])>std::abs(n[k])) k=i;
    }
    d.world.columns[3]=simd_make_float4(corner,1);
    const auto u=(k+1)%grid.axes.size(), v=(k+2)%grid.axes.size();
    d.du[u]=d.shape[u];
    d.dv[v]=d.shape[v];
    if (sliced) {
        // Intersect an arbitrary world plane with the box. The two largest
        // projected spans bound the section. The shader clips its perimeter.
        d.corner[k]=-(simd_dot(corner,normal)+plane.w)/(n[k]*pitch);
        d.du[k]=-n[u]*d.du[u]/n[k];
        d.dv[k]=-n[v]*d.dv[v]/n[k];
    } else {
        // Back-to-front layers along the dominant view axis. This keeps
        // samples ordered for both signs and all camera orientations.
        d.shape.w=d.shape[k];
        d.corner[k]=n[k]>0 ? d.shape[k]-0.5f : 0.5f;
        d.layer[k]=n[k]>0 ? -1.f : 1.f;
    }
    return d;
}
} // namespace viewer::air
