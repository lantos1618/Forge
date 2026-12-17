#include "cad/geom.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <iostream>
#include <limits>
#include <map>
#include <numbers>
#include <stdexcept>

using namespace cad;
using namespace cad::literals;

namespace {
constexpr Material aluminum{.density=2700_kg_m3, .youngsModulus=68.9_GPa};
constexpr double pi = std::numbers::pi;
constexpr TagId mountsKey = tagId("frameMounts");
constexpr Length slotLength = 16_mm, slotWidth = 4_mm, slotRadius = slotWidth/2;
constexpr Length oversizedRadius = 2.01_mm;
constexpr double slotArea = 12*4 + 4*pi;
constexpr double curvedVolumeTolerance = 0.001;
constexpr double planarVolumeTolerance = 1e-11;
constexpr Length displayDepth = 3_mm;
constexpr std::size_t cornersInRectangle = 4;
void near(double got, double want, double rel = 1e-10) {
    const double tolerance = rel * std::abs(want) + 1e-17;
    if (!std::isfinite(got) || std::abs(got-want) > tolerance) {
        std::cerr << "Expected " << want << " but got " << got << '\n';
        throw std::runtime_error("Geometry mismatch");
    }
}
void require(bool condition) {
    if (!condition) throw std::runtime_error("Geometry invariant failed");
}
template<typename Function>
void rejects(Function fn) {
    try { fn(); } catch (const std::logic_error&) { return; }
    throw std::runtime_error("Invalid geometry accepted");
}
Shape2D mounts(Length radius) {
    return b::circle(radius).grid(2,2,70_mm,40_mm).tagged(mountsKey);
}
double areaMM2(const Shape2D& shape) {
    return shape.extrude(1_mm).material(aluminum).massProperties().volume*1e9;
}

void roundedRectangles() {
    const auto source = b::rect(slotLength,slotWidth);
    const auto slot = source.round(slotRadius);
    near(areaMM2(slot),slotArea);
    near(areaMM2(b::rect(slotWidth,slotLength).round(slotRadius)),slotArea);
    near(areaMM2(b::rect(slotWidth,slotWidth).round(slotRadius)),4*pi);
    near(areaMM2(b::rect(10_mm,8_mm).round(1_mm)),80-(4-pi));
    // Four overlapping corner circles, still with a straight length on each side.
    near(areaMM2(b::rect(5_mm,5_mm).round(slotRadius)),25-4*(4-pi));
    const auto cut = b::rect(60_mm,30_mm).cut(slot.at(0_mm,-8_mm)).extrude(3_mm).material(aluminum);
    near(cut.massProperties().volume,(60*30-slotArea)*3e-9);
    require(cut.has(source.ref()));
    near(areaMM2(source),16*4);
    rejects([&]{ source.round(0_mm); });
    rejects([&]{ source.round(-slotRadius); });
    rejects([&]{ source.round(oversizedRadius); });
    rejects([&]{ source.round(Length{std::numeric_limits<double>::quiet_NaN()}); });
    rejects([&]{ source.at(1_mm,0_mm).round(slotRadius); });
    rejects([&]{ source.cut(slot).round(slotRadius); });
    rejects([&]{ b::circle(slotRadius).round(slotRadius); });
}

// Each directed triangle edge must occur once and have exactly one opposite.
// This catches T-junctions, missing cut walls and duplicate interior faces.
void checkMesh(const Solid3D& solid, std::size_t corners, double tolerance = curvedVolumeTolerance) {
    const auto mesh = solid.mesh();
    const auto& v = mesh.triangles;
    require(!v.empty() && v.size()%3==0 && mesh.edges.size()%2==0);
    using Segment = std::array<double,6>;
    const auto key = [](Vec3 a, Vec3 b) { return Segment{a.x,a.y,a.z,b.x,b.y,b.z}; };
    std::map<Segment,std::size_t> segments;
    double volume = 0;
    for (std::size_t i=0; i<v.size(); i+=3) {
        const auto a = v[i], b = v[i+1], c = v[i+2];
        const auto normal = cross(b-a,c-a);
        require(norm(normal)>0);
        if (a.z==b.z && a.z==c.z) require(a.z == (normal.z > 0 ? solid.top().si : solid.bottom().si));
        volume += dot(a,normal)/6;
        ++segments[key(a,b)];
        ++segments[key(b,c)];
        ++segments[key(c,a)];
    }
    near(volume,solid.material(aluminum).massProperties().volume,tolerance);
    for (const auto& [ab,count] : segments) {
        const auto [ax,ay,az,bx,by,bz] = ab;
        require(count==1 && segments.contains({bx,by,bz,ax,ay,az}));
    }
    std::size_t creases = 0;
    for (std::size_t i=0; i<mesh.edges.size(); i+=2) {
        const auto a = mesh.edges[i], b = mesh.edges[i+1];
        require(segments.contains(key(a,b)));
        if (a.z != b.z) {
            require(a.x == b.x && a.y == b.y);
            ++creases;
        }
    }
    require(creases == corners);
}

void surfaceMeshes() {
    const auto base = b::rect(80_mm,50_mm);
    const auto ring = base.cut(b::rect(60_mm,30_mm));
    const auto frame = ring.cut(mounts(2_mm)).extrude(displayDepth);
    const auto disk = b::circle(10_mm);
    const auto offset = disk.at(10_mm,0_mm);
    const auto slot = b::rect(slotLength,slotWidth).round(slotRadius);
    const auto wedge = b::poly({{0,0},{10,0},{0,10}});
    checkMesh(base.extrude(displayDepth),cornersInRectangle,planarVolumeTolerance);
    checkMesh(ring.extrude(displayDepth),2*cornersInRectangle,planarVolumeTolerance);
    checkMesh(frame,2*cornersInRectangle);
    checkMesh(frame.at(10_mm,15_mm,5_mm).flipX(),2*cornersInRectangle);
    checkMesh(base.cut(slot.at(0_mm,-8_mm)).extrude(displayDepth),cornersInRectangle);
    checkMesh(base.round(2_mm).extrude(displayDepth),0);
    checkMesh(disk.extrude(displayDepth),0);
    checkMesh(disk.add(offset).extrude(displayDepth),2);
    checkMesh(disk.cut(offset).extrude(displayDepth),2);
    checkMesh(disk.intersect(offset).extrude(displayDepth),2);
    checkMesh(disk.at(12_mm,0_mm).symX().extrude(displayDepth),0);
    checkMesh(wedge.intersect(wedge.flipX().at(10_mm,0_mm)).extrude(displayDepth),3,planarVolumeTolerance);
    rejects([&]{ base.cut(base).extrude(displayDepth).mesh(); });
}
}

int main() {
    roundedRectangles();
    surfaceMeshes();
    const auto base = b::rect(80_mm,50_mm);
    const auto frame = base.cut(b::rect(60_mm,30_mm)).cut(mounts(2_mm)).extrude(3_mm).material(aluminum);
    const double area = 80*50-60*30-4*pi*4;
    const auto props = frame.massProperties();
    near(props.volume,area*3e-9);
    near(props.mass,props.volume*2700);
    near(props.center.x,0);
    near(props.center.y,0);
    near(props.center.z,0.0015);
    // Rectangular annulus minus displaced circular holes, parallel axis theorem.
    const double ixx = (80.*50*50*50-60.*30*30*30)/12 - 16*pi*(1+20*20);
    const double iyy = (50.*80*80*80-30.*60*60*60)/12 - 16*pi*(1+35*35);
    near(props.inertia.x,props.mass*1e-6*(ixx/area+9./12));
    near(props.inertia.y,props.mass*1e-6*(iyy/area+9./12));
    near(props.inertia.z,props.mass*1e-6*(ixx+iyy)/area);
    near(props.inertiaXY,0);
    require(frame.has(mounts(3_mm).ref()));
    require(!frame.has(FeatureRef{tagId("other")}));
    const auto shifted = frame.at(10_mm,15_mm,5_mm).flipX();
    require(shifted.material().youngsModulus == aluminum.youngsModulus);
    near(shifted.massProperties().center.x,-0.010);
    near(shifted.massProperties().inertia.x,props.inertia.x);
    near(shifted.bounds().min.x,-0.050);
    near(shifted.bounds().max.y,0.040);
    near(shifted.on(frame.top()).bottom().si,0.003);

    const auto disk = b::circle(10_mm);
    const auto other = disk.at(10_mm,0_mm);
    const double lens = 100.*(2*pi/3-std::sqrt(3.)/2);
    near(areaMM2(disk.intersect(other)),lens);
    near(areaMM2(disk.add(other)),200*pi-lens);
    near(areaMM2(disk.cut(other)),100*pi-lens);
    near(areaMM2(disk.symXY()),100*pi);
    near(areaMM2(disk.at(12_mm,0_mm).symX()),200*pi);
    const auto half = disk.intersect(b::rect(20_mm,20_mm).at(0_mm,10_mm));
    near(areaMM2(half),50*pi);
    near(half.extrude(3_mm).material(aluminum).massProperties().center.y,4*0.01/(3*pi));
    const auto triangle = b::poly({{0,0},{10,0},{0,10}});
    near(areaMM2(triangle.intersect(triangle.flipX().at(10_mm,0_mm))),25);
    const auto t = triangle.extrude(1_mm).material(aluminum).massProperties();
    near(t.inertiaXY,t.mass*1e-4/36);
    const auto bracket = b::poly({{0,0},{30,0},{30,5},{5,5},{5,30},{0,30}});
    near(areaMM2(bracket.cut(b::circle(1.5_mm).at(2.5_mm,15_mm))),275-2.25*pi);
    rejects([&] { areaMM2(disk.cut(disk)); });
    rejects([&] { areaMM2(disk.intersect(disk.at(20_mm,0_mm))); });
    rejects([&] { disk.grid(0,2,5_mm,5_mm); });
    rejects([&] { disk.extrude(0_mm); });
    rejects([&] { disk.extrude(1_mm).massProperties(); });
    rejects([] { b::circle(-1_mm); });
    rejects([] { b::rect(1_mm,0_mm); });
    std::cout << "Geometry passed, frame mass " << props.mass*1000 << " g\n";
}
