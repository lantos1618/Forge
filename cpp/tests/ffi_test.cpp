#include "cad/ffi.h"

#include <bit>
#include <cmath>
#include <iostream>
#include <limits>
#include <memory>
#include <numbers>
#include <stdexcept>
#include <vector>

namespace {
constexpr uint32_t signature = 0x01444143;
constexpr uint32_t guide = 0, slider = 1, block = 0, cylinder = 1, joint = 0, study = 11;
constexpr uint8_t rectangle = 0, circle = 1, fixed = 0, flush = 1, slide = 1;
constexpr uint8_t alongX = 0, bottom = 4, top = 5;
constexpr double length = 0.024, width = 0.008, thickness = 0.008, radius = 0.002;
constexpr double density = 2700, young = 68.9e9, poisson = 0.33, yield = 276e6;
constexpr double travel = 0.02, dt = 0.001, drive = 5, gravity = 9.81, tension = 150;
constexpr double area = width * thickness;
constexpr double totalMass = density * thickness * (length * width + std::numbers::pi * radius * radius);
constexpr double badNumber = std::numeric_limits<double>::quiet_NaN();
constexpr uint32_t resolution = 12;
constexpr uint32_t xyz = 3, floatsPerTriangle = 3 * xyz, floatsPerLine = 2 * xyz;
constexpr double meshTolerance = 1e-6;

struct SceneBytes {
    std::vector<uint8_t> bytes;
    void byte(uint8_t x) { bytes.push_back(x); }
    template<class T> void integer(T n) {
        for (std::size_t i = 0; i < sizeof(T); ++i) byte(static_cast<uint8_t>(n >> (i*8)));
    }
    void count(uint32_t n) { integer(n); }
    void scalar(double d) { integer(std::bit_cast<uint64_t>(d)); }
    void solid(uint8_t shape, uint64_t tag) {
        byte(shape); integer(tag);
        if (shape == rectangle) { scalar(length); scalar(width); }
        else scalar(radius);
        scalar(thickness); scalar(0);
        scalar(density); scalar(young); scalar(poisson); scalar(yield);
        scalar(0); scalar(0); scalar(0); count(0xa8b5c2);
    }
    explicit SceneBytes(bool impossible = false) {
        count(signature); count(2);
        count(1); solid(rectangle,1);
        count(2); solid(rectangle,2); solid(circle,3);
        count(impossible ? 3 : 2);
        byte(fixed); count(guide);
        if (impossible) { byte(fixed); count(slider); }
        byte(flush);
        count(slider); count(block); byte(bottom);
        count(guide); count(block); byte(top);
        count(1); byte(slide); count(guide); count(slider); byte(alongX);
        scalar(0); scalar(travel); scalar(0); scalar(0); scalar(0);
    }
    int32_t load(EngineHandle* e) const { return cad_eval_ir(e,bytes.data(),bytes.size()); }
};

void check(bool condition, const char* reason) {
    if (!condition) throw std::runtime_error(reason);
}
bool near(double a, double b, double tolerance = 1e-8) {
    return std::abs(a-b) <= tolerance * std::abs(b);
}
}

int main() {
    const std::unique_ptr<EngineHandle,decltype(&cad_engine_destroy)> owner(cad_engine_create(),cad_engine_destroy);
    auto* e = owner.get();
    try {
        check(e, "create failed");
        cad_engine_destroy(nullptr);
        int32_t dof = 0;
        double residual = 0;
        CadSlide state{};
        CadBody body{};
        CadMesh mesh{};
        CadStress stress{};
        CadBarFields fields{};
        uint32_t count = 1;
        double safety = 0, vm = 0;
        check(cad_body(nullptr,guide,&body) < 0 && *cad_error(nullptr), "null handle");
        check(cad_eval_ir(e,nullptr,1) < 0 && *cad_error(e), "null bytes");
        check(cad_resolve_constraints(e,&dof,&residual) < 0, "unloaded scene");
        check(cad_mesh(e,guide,block,&mesh) < 0, "unloaded mesh");
        check(cad_slide_read(e,&state) < 0 && cad_physics_step(e,dt,1) < 0, "missing slide");
        check(cad_stress_field(e,study,&count) == nullptr && count == 0, "missing field");
        check(cad_bar_fields(e,study,&fields)<0,"missing bar fields");
        const SceneBytes scene;
        check(scene.load(e) == 0 && !*cad_error(e), "load");
        check(cad_body(e,slider,&body) == 0 && near(body.mass_kg,totalMass), "compound mass");
        check(cad_body(e,slider,nullptr) < 0 && cad_body(e,2,&body) < 0, "bad body read");
        check(cad_mesh(e,slider,cylinder,nullptr) < 0 && cad_mesh(e,guide,cylinder,&mesh) < 0,
              "bad mesh read");
        check(cad_mesh(e,slider,cylinder,&mesh) == 0 && mesh.triangles && mesh.edges &&
              mesh.triangle_floats && mesh.triangle_floats % floatsPerTriangle == 0 &&
              mesh.edge_floats && mesh.edge_floats % floatsPerLine == 0 &&
              near(mesh.mass_kg,density * thickness * std::numbers::pi * radius * radius),
              "mesh child mass and layout");
        // Calling cad_mesh directly must solve the mates before emitting points.
        for (uint32_t i = xyz-1; i < mesh.triangle_floats; i += xyz)
            check(near(mesh.triangles[i],thickness,meshTolerance) ||
                  near(mesh.triangles[i],2*thickness,meshTolerance), "resolved mesh elevation");
        check(cad_resolve_constraints(e,&dof,nullptr) < 0, "null residual");
        check(cad_resolve_constraints(e,&dof,&residual) == 0 && dof == 3 && residual < 1e-9,
              "constraint solve");
        check(cad_body(e,slider,&body) == 0 && near(body.translation[2],thickness,1e-6)
              && near(body.rotation_wxyz[0],1), "resolved pose");
        check(cad_slide_begin(e,joint,&state) == 0 && state.position == 0, "slide begin");
        check(cad_slide_load(e,drive,0,0,-gravity) == 0 && cad_physics_step(e,dt,1) == 0,
              "slide step");
        check(cad_slide_read(e,&state) == 0 && near(state.velocity,drive * dt / totalMass)
              && near(state.position,state.velocity * dt)
              && near(state.peak_reaction,totalMass * gravity), "gravity and drive");
        const double before = state.position;
        check(cad_slide_load(e,badNumber,0,0,0) < 0 && cad_physics_step(e,dt,0) < 0
              && cad_slide_begin(e,joint+1,&state) < 0, "bad slide arguments");
        check(cad_slide_read(e,&state) == 0 && state.position == before, "unchanged slide");
        check(cad_define_bar(e,study,slider,cylinder,tension,resolution) < 0, "non-bar geometry");
        check(cad_define_bar(e,study,slider,block,tension,0) < 0, "zero resolution");
        check(cad_define_bar(e,study,guide,block,tension,resolution) == 0, "define bar");
        check(cad_stress_read(e,study,&stress) < 0, "unsolved study");
        check(cad_stress_solve(e,study,&safety,&vm) == 0 && near(vm,tension/area)
              && near(safety,yield/vm), "uniaxial stress");
        check(cad_stress_read(e,study,&stress) == 0 && stress.max_von_mises == vm
              && stress.nodes == 325 && stress.elements == 1152 && stress.residual < 1e-8,
              "stress diagnostics");
        const auto* field = cad_stress_field(e,study,&count);
        check(field && count == stress.nodes, "field storage");
        for (uint32_t i = 0; i < count; ++i) check(near(field[i],vm,1e-6), "nodal stress");
        check(cad_stress_field(e,study,nullptr) == nullptr && *cad_error(e), "null count");

        // All truncations must fail without damaging the solved scene.
        for (uint32_t len = 0; len < scene.bytes.size(); ++len)
            check(cad_eval_ir(e,scene.bytes.data(),len) < 0, "truncated scene accepted");
        auto broken = scene;
        broken.byte(0);
        check(broken.load(e) < 0, "trailing bytes");
        broken.bytes.front() = 0;
        check(broken.load(e) < 0, "bad signature");
        check(cad_stress_field(e,study,&count) == field && cad_slide_read(e,&state) == 0
              && state.position == before, "failed reload should preserve state");
        check(cad_define_bar(e,study,guide,block,0,resolution) == 0
              && !cad_stress_field(e,study,&count), "study redefinition");
        check(cad_stress_solve(e,study,&safety,&vm) == 0 && vm == 0 && std::isinf(safety), "zero load");
        check(cad_define_bar_load(e,study,guide,block,tension,resolution,CAD_BAR_CANTILEVER)==0 &&
              cad_bar_fields(e,study,&fields)<0,"redefining the bar invalidates its fields");
        check(cad_stress_solve(e,study,&safety,&vm)==0 && cad_stress_read(e,study,&stress)==0 &&
              cad_bar_fields(e,study,&fields)==0,"cantilever solution");
        check(fields.nx==resolution && (fields.nx+1)*(fields.ny+1)*(fields.nz+1)==stress.nodes,
              "bar grid counts");
        check(fields.displacements[xyz*fields.nx+xyz-1]<0,
              "cantilever downward motion");
        check(fields.axial_stress[0]<0 && fields.axial_stress[stress.nodes-1-fields.nx]>0,
              "cantilever signed bending stress");
        check(SceneBytes(true).load(e) == 0 && cad_slide_read(e,&state) < 0
              && !cad_stress_field(e,study,&count) && cad_bar_fields(e,study,&fields)<0,
              "successful reload invalidation");
        check(cad_mesh(e,slider,block,&mesh) < 0 &&
              cad_resolve_constraints(e,&dof,&residual) < 0 && *cad_error(e)
              && cad_slide_begin(e,joint,&state) < 0, "conflicting locked mates");
        std::cout << "PASS C ABI, scene reload, pose, mesh, slide and bar stress\n";
        return 0;
    } catch (const std::exception& ex) {
        std::cerr << ex.what() << " " << cad_error(e) << '\n';
        return 1;
    }
}
