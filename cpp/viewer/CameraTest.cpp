#include "AirDisplay.hpp"
#include "Camera.hpp"
#include "PressureScale.hpp"
#include "StudyVectors.hpp"

#include <iostream>
#include <stdexcept>

namespace {
using viewer::Camera;
using viewer::View;
constexpr auto failure = "Camera projection check failed";
constexpr auto success = "Camera passed: presets, fit, orbit, pan, cursor zoom, Metal depth and free-air projection";
constexpr float tolerance = 0.001f;
constexpr float width = 1000, height = 600;
constexpr simd_float3 origin{0, 0, 0};
constexpr simd_float3 box{40, 25, 5};
constexpr simd_float3 offset{30, -12, 14};

void check(bool ok) {
    if (!ok) throw std::runtime_error(failure);
}

void near(float actual, float expected) {
    check(std::abs(actual - expected) < tolerance);
}

void presets() {
    Camera c;
    c.resize(width, height);
    const auto x = c.project({1, 0, 0});
    const auto y = c.project({0, 1, 0});
    const auto z = c.project({0, 0, 1});
    check(x.x > y.x && y.x > width / 2 && x.y > height / 2 && y.y < height / 2);
    check(z.y < height / 2 && z.z < c.project(origin).z);

    c.orient(View::Top);
    c.fit(offset - box, offset + box);
    const float scale = c.unitsPerPoint();
    near(scale, 1.25f * 2 * box.y / height);
    for (const auto view : {View::Top, View::Front, View::Right, View::Iso}) {
        c.orient(view);
        const auto center = c.project(offset);
        near(center.x, width / 2);
        near(center.y, height / 2);
        near(center.z, 0.5f);
        near(c.unitsPerPoint(), scale);
        if (view == View::Iso) continue;
        const auto right = view == View::Right ? simd_float3{0, 1, 0} : simd_float3{1, 0, 0};
        const auto up = view == View::Top ? simd_float3{0, 1, 0} : simd_float3{0, 0, 1};
        near(c.project(offset + right).x, center.x + 1 / scale);
        near(c.project(offset + up).y, center.y - 1 / scale);
        check(c.project(offset + simd_cross(right, up)).z < center.z);
    }
}

void navigation() {
    Camera c;
    c.resize(width, height);
    c.fit(offset - box, offset + box);
    const auto before = c.project(box);
    c.pan(-89, 27);
    const auto cursor = c.project(box);
    near(cursor.x, before.x - 89);
    near(cursor.y, before.y + 27);
    const float scale = c.unitsPerPoint();
    c.zoom(3, cursor.x, cursor.y);
    near(c.unitsPerPoint(), scale / 3);
    near(c.project(box).x, cursor.x);
    near(c.project(box).y, cursor.y);
    c.zoom(0, cursor.x, cursor.y);
    near(c.unitsPerPoint(), scale / 3);
    c.resize(0, 0);
    c.fit(origin, origin);
    check(std::isfinite(c.project(box).x) && c.unitsPerPoint() > 0);
}

void chamberPlacement() {
    using namespace viewer::pressure;
    constexpr float radius=12, length=28, travel=16;
    constexpr simd_float3 axis{0,0,1}, normal{0,-1,0};
    const Cylinder bore{0,0,offset,axis,normal,radius};
    const double area=std::numbers::pi*std::pow(radius/mmPerMetre,2);
    near(bore.length(area*length/mmPerMetre),length);
    near(bore.length(area*(length+travel)/mmPerMetre),length+travel);
    auto pose=simd_matrix4x4(simd_quaternion(float(std::numbers::pi/2),axis));
    pose.columns[3]=simd_make_float4(box,1);
    const simd_float3 rotated{-offset.y,offset.x,offset.z}, alongX{1,0,0};
    near(simd_distance(bore.origin(pose),rotated+box),0);
    near(simd_distance(bore.direction(pose,bore.axis),axis),0);
    near(simd_distance(bore.direction(pose,bore.normal),alongX),0);
    for (std::size_t i=0;i<palette.size();++i)
        near(simd_distance(color(double(i)/(palette.size()-1)),palette[i]/channelMax),0);
}

void airPlacement() {
    using namespace viewer::air;
    constexpr cad::air::Grid grid{7,13,0.0015,{0.008,-0.004,0.005},
                                  {{{0,0,-1},{0,1,0},{1,0,0}}}};
    constexpr simd_float4 firstCentre{0.5f,0.5f,0.5f,1}, section{2,1,-1,3};
    Camera c;
    c.resize(width,height);
    c.fit(-box,box);
    for (const auto view : {View::Top, View::Front, View::Right, View::Iso}) {
        c.orient(view);
        const auto inverse=simd_inverse(c.matrix());
        const auto volume=display(grid,rangePa,rangePa,inverse,{});
        near(simd_distance(simd_mul(volume.world,firstCentre).xyz,vector(grid.first)*millimetres),0);
        check(volume.shape.w==(view==View::Right ? grid.depth : grid.width) || view==View::Iso);
        const auto farLayer=simd_mul(volume.world,simd_make_float4(volume.corner,1)).xyz;
        const auto nextLayer=simd_mul(volume.world,simd_make_float4(volume.corner+volume.layer,1)).xyz;
        check(c.project(farLayer).z>c.project(nextLayer).z);

        const auto slice=display(grid,rangePa,rangePa,inverse,section);
        check(slice.shape.w==1);
        for (auto p:{slice.corner,slice.corner+slice.du,slice.corner+slice.dv})
            near(simd_dot(section,simd_mul(slice.world,simd_make_float4(p,1))),0);
    }
}

void fitAroundControls() {
    constexpr float top=56, bottom=152;
    const simd_float3 rod={5,5,80};
    Camera c;
    c.resize(width,height);
    c.orient(View::Front);
    c.fit(offset-rod,offset+rod,top,bottom);
    near(c.project(offset).y,(height+top-bottom)/2);
    check(c.project(offset+rod).y>top && c.project(offset-rod).y<height-bottom);
}

void studyProjection() {
    using namespace viewer::study;
    Camera c;
    c.resize(width,height);
    c.orient(View::Front);
    c.fit(-box,box);
    constexpr float peak=12;
    const Sample into{{0,1,0},{0,peak,0}}, toward{{0,-1,0},{0,-peak,0}};
    const Sample awayFromView{{4*width,0,0},{peak,0,0}}, still{{},{0,0,lowSpeed}};
    check(project(c,width,height,{still,awayFromView},peak).empty());
    auto one=project(c,width,height,{into,toward},peak);
    check(one.size()==1 && one.front().delta.z<0);
    near(one.front().delta.w,1);
    near(simd_length(one.front().delta.xy),0);
    near(simd_distance(one.front().tint,speedRamp.back()/channelMax),0);
    check(project(c,width,height,{into},peak).front().delta.z>0);
    const Sample right{origin,{peak/2,0,0}};
    auto glyph=project(c,width,height,{right},peak).front();
    near(glyph.delta.x,1);
    near(glyph.delta.y,0);
    check(glyph.delta.w>0.5f && glyph.delta.w<1.f);
    c.orient(View::Right);
    glyph=project(c,width,height,{right},peak).front();
    near(simd_length(glyph.delta.xy),0);
    check(glyph.delta.z<0);
    c.orient(View::Top);
    c.zoom(2,width/2,height/2);
    glyph=project(c,width,height,{toward},peak).front();
    near(glyph.delta.y,-1);
}

void fitAndOrbit() {
    Camera c;
    c.resize(height, width);
    const auto half = box * 125.f;
    c.fit(offset - half, offset + half);
    for (int i = 0; i < 60; ++i) {
        for (float x : {-half.x, half.x})
            for (float y : {-half.y, half.y})
                for (float z : {-half.z, half.z}) {
                    const auto p = c.project(offset + simd_float3{x, y, z});
                    check(p.z > 0 && p.z < 1);
                    if (!i) {
                        check(p.x >= height * 0.1f - tolerance && p.x <= height * 0.9f + tolerance);
                        check(p.y >= width * 0.1f - tolerance && p.y <= width * 0.9f + tolerance);
                    }
                }
        c.orbit(31, 21);
        c.zoom(2, height / 4, width / 3);
    }
}
} // namespace

int main() {
    presets();
    navigation();
    fitAroundControls();
    chamberPlacement();
    airPlacement();
    studyProjection();
    fitAndOrbit();
    std::cout << success << '\n';
}
