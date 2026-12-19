#include "ScalarSlice.hpp"

#include <cassert>
#include <iostream>
#include <vector>

namespace {
using namespace viewer;
using namespace viewer::slice;

constexpr simd_uint3 shape{13,7,5};
constexpr simd_float3 lower{-160,-40,4},upper{160,40,84};
constexpr std::size_t volume=shape.x*shape.y*shape.z;
constexpr float pressureMax=2.f;
constexpr float windowWidth=1200,windowHeight=720;
constexpr float shiftX=32,shiftY=-21,zoom=1.25f;
constexpr float occluded=0,unobstructed=1;
constexpr float positionTolerance=1.e-4f;
constexpr unsigned largest=std::numeric_limits<unsigned>::max();
constexpr auto success="Scalar slice passed for XZ, XY and YZ, both fields, solids, probe placement, occlusion and bounds";
struct Orientation {
    SlicePlane plane;
    View facing,edge;
    simd_uint3 basis;
};
constexpr Orientation views[]={
    {SlicePlane::XZ,View::Front,View::Top,{0,2,1}},
    {SlicePlane::XY,View::Top,View::Right,{0,1,2}},
    {SlicePlane::YZ,View::Right,View::Front,{1,2,0}}
};

void layer(Orientation view,unsigned depth,std::span<const float> data) {
    const Section plane{shape,axes(view.plane),depth,lower,upper};
    assert(simd_equal(plane.axis,view.basis) && plane.valid(data.size_bytes()));
    assert(!plane.valid(data.size_bytes()-1));
    const auto probe=plane.cell(plane.width()/2,plane.height()/2);
    const auto display=plane.display(probe);
    const auto pitch=(upper-lower)/simd_float(shape);
    assert(simd_distance(display.probe,lower+pitch*(simd_float(probe)+cellCentre))<positionTolerance);
    assert(display.du[view.basis.x]>0 && display.dv[view.basis.y]>0);
    assert(display.origin[view.basis.z]==display.probe[view.basis.z]);
    assert(simd_equal(display.cells,simd_uint2{plane.width(),plane.height()}));
    std::vector<simd_float3> pressures(plane.size()),fractions(plane.size());
    assert(!plane.paint(std::as_bytes(data),false,pressureMax,{}));
    assert(!plane.paint(std::as_bytes(data),false,0,pressures));
    assert(plane.paint(std::as_bytes(data),false,pressureMax,pressures));
    assert(plane.paint(std::as_bytes(data),true,pressureMax,fractions));

    Camera camera;
    camera.resize(windowWidth,windowHeight);
    camera.fit(lower,upper);
    camera.orient(view.edge);
    assert(!plane.pick(camera,camera.project(display.probe).xy,unobstructed));
    for (const auto orientation:{view.facing,View::Iso}) {
        camera.orient(orientation);
        camera.pan(shiftX,shiftY);
        camera.zoom(zoom,windowWidth/2,windowHeight/2);
        assert(!plane.pick(camera,camera.project(display.probe).xy,occluded));
        assert(!plane.pick(camera,camera.project(display.origin-display.du).xy,unobstructed));
        for (unsigned j=0;j<plane.height();++j) for (unsigned i=0;i<plane.width();++i) {
            simd_uint3 p{};
            p[view.basis.x]=i;
            p[view.basis.y]=j;
            p[view.basis.z]=depth;
            const auto pixel=camera.project(lower+pitch*(simd_float(p)+cellCentre));
            const auto hit=plane.pick(camera,pixel.xy,unobstructed);
            assert(hit && simd_equal(*hit,p));
            const auto image=i+j*plane.width(), sample=channels*(p.x+shape.x*(p.y+shape.y*p.z));
            const bool solid=data[sample]==0 && data[sample+1]==0;
            assert(simd_equal(pressures[image],solid ? solidColour : color(data[sample]/pressureMax,false)));
            assert(simd_equal(fractions[image],solid ? solidColour : color(data[sample+1],true)));
        }
    }
}
}

int main() {
    std::vector<float> data(volume*channels);
    for (std::size_t i=0;i<volume;++i) {
        const float t=float(i)/volume;
        data[i*channels]=t*pressureMax;
        data[i*channels+1]=1-t;
    }
    data[(volume/2)*channels]=data[(volume/2)*channels+1]=0;
    data[(volume/2+1)*channels+1]=0; // Fresh gas next to the solid.
    assert(!simd_equal(color(0,true),solidColour) && !simd_equal(color(0,false),solidColour));
    for (auto view:views) {
        const auto depth=shape[view.basis.z];
        for (unsigned i=0;i<depth;++i) layer(view,i,data);
        Section invalid{shape,view.basis,depth,lower,upper};
        assert(!invalid.valid(volume*cellBytes));
        invalid.layer=0;
        invalid.shape={largest,largest,largest};
        assert(!invalid.valid(volume*cellBytes));
    }
    std::cout<<success<<'\n';
}
