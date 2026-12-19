#pragma once
#include "Camera.hpp"
#include "PressureScale.hpp"
#include <cstring>
#include <limits>
#include <optional>
#include <span>

enum class SlicePlane { XZ, XY, YZ };

namespace viewer::slice {
// World axes for increasing column, row, and slice index, respectively.
constexpr simd_uint3 axes(SlicePlane plane) {
    switch (plane) {
        case SlicePlane::XZ: return {0,2,1};
        case SlicePlane::XY: return {0,1,2};
        case SlicePlane::YZ: return {1,2,0};
    }
    return {};
}

// sRGB ramps are shared by the unlit field and the readout legend.
constexpr pressure::Ramp pressureRamp{{
    {15,32,82},{33,112,229},{14,204,219},{255,217,89},{248,82,29}
}};
constexpr pressure::Ramp mixtureRamp{{
    {104,79,174},{71,94,182},{42,132,188},{41,180,183},{93,215,193}
}};
inline simd_float3 color(float fraction,bool mixture) {
    return pressure::color(fraction,mixture ? mixtureRamp : pressureRamp);
}

constexpr unsigned channels=2, dimensions=3;
constexpr std::size_t cellBytes=channels*sizeof(float);
constexpr float cellCentre=0.5f, edgeOnTolerance=1.e-6f;
constexpr float fractionTolerance=1.e-6f;
constexpr simd_float3 solidColour{0.58f,0.63f,0.69f};

// The live and recorded fields reserve (0,0) for solid material. Fresh
// gas also has zero reacted fraction, so always read both channels.
struct Cell {
    float p,reacted;
    bool solid() const { return p==0 && reacted==0; }
    bool valid() const {
        return std::isfinite(p) && p>=0 && reacted>=-fractionTolerance && reacted<=1+fractionTolerance;
    }
};
static_assert(sizeof(Cell)==cellBytes);
inline Cell sample(const void *data,std::size_t index) {
    Cell result;
    std::memcpy(&result,static_cast<const std::byte *>(data)+index*cellBytes,cellBytes);
    return result;
}

// Match ScalarDisplay in Viewport.metal. One quad spans the layer's
// outer edges. Its normal coordinate passes through the cell centres.
struct Display {
    simd_float3 origin,du,dv,probe;
    simd_uint2 cells;
};
struct Section {
    simd_uint3 shape,axis;
    unsigned layer;
    simd_float3 lower,upper;

    bool valid(std::size_t bytes) const {
        if (!simd_equal(axis,axes(SlicePlane::XZ)) && !simd_equal(axis,axes(SlicePlane::XY)) &&
            !simd_equal(axis,axes(SlicePlane::YZ))) return false;
        std::size_t expected=cellBytes;
        for (unsigned a=0;a<dimensions;++a) {
            const auto span=upper[a]-lower[a];
            if (!(span>0 && std::isfinite(span)) || !shape[a] ||
                shape[a]>std::numeric_limits<std::size_t>::max()/expected) return false;
            expected*=shape[a];
        }
        return bytes==expected && layer<shape[axis.z] && size()<=std::numeric_limits<unsigned>::max();
    }
    unsigned width() const { return shape[axis.x]; }
    unsigned height() const { return shape[axis.y]; }
    std::size_t size() const { return std::size_t(width())*height(); }
    simd_uint3 cell(unsigned column,unsigned row) const {
        simd_uint3 p{};
        p[axis.x]=column;
        p[axis.y]=row;
        p[axis.z]=layer;
        return p;
    }
    std::size_t index(simd_uint3 p) const {
        return p.x+std::size_t(shape.x)*(p.y+std::size_t(shape.y)*p.z);
    }
    Display display(simd_uint3 probe) const {
        const auto span=upper-lower;
        probe[axis.z]=layer;
        const auto centre=lower+span*((simd_float(simd_min(probe,shape-1u))+cellCentre)/simd_float(shape));
        Display d{lower,{},{},centre,{width(),height()}};
        d.origin[axis.z]=centre[axis.z];
        d.du[axis.x]=span[axis.x];
        d.dv[axis.y]=span[axis.y];
        return d;
    }

    // Send the selected layer's colours to Metal.
    bool paint(std::span<const std::byte> packed,bool mixture,float limit,std::span<simd_float3> out) const {
        if (!valid(packed.size()) || out.size()!=size() || !(limit>0 && std::isfinite(limit))) return false;
        for (unsigned row=0;row<height();++row) for (unsigned col=0;col<width();++col) {
            const auto q=sample(packed.data(),index(cell(col,row)));
            if (!q.valid()) return false;
            out[row*width()+col]=q.solid() ? solidColour : color(mixture ? q.reacted : q.p/limit,mixture);
        }
        return true;
    }

    // Invert the orthographic projection of the same quad used for
    // rendering. The interpolated depth lets a nearer solid win a click.
    std::optional<simd_uint3> pick(const Camera& camera,simd_float2 screen,float solidDepth) const {
        const auto d=display({});
        const auto o=camera.project(d.origin);
        const auto u=camera.project(d.origin+d.du)-o, v=camera.project(d.origin+d.dv)-o;
        const auto delta=screen-o.xy;
        const float area=u.x*v.y-v.x*u.y;
        const float expected=simd_length(d.du)*simd_length(d.dv)/std::pow(camera.unitsPerPoint(),2.f);
        if (std::abs(area)<=expected*edgeOnTolerance) return {};
        const float s=(delta.x*v.y-delta.y*v.x)/area, t=(delta.y*u.x-delta.x*u.y)/area;
        if (!(s>=0 && s<1 && t>=0 && t<1 && o.z+u.z*s+v.z*t<solidDepth)) return {};
        return cell(unsigned(s*width()),unsigned(t*height()));
    }
};
} // namespace viewer::slice
