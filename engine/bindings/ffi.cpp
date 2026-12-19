#include "cad/ffi.h"
#include "cad/fea.hpp"
#include "scene_ir.hpp"
#include "slide_checkpoint.hpp"

#include <cmath>
#include <cstdio>
#include <limits>
#include <optional>
#include <stdexcept>
#include <unordered_map>
#include <utility>
#include <vector>

namespace {
constexpr int32_t success = 0, failure = -1;
constexpr std::size_t errorCapacity = 256;
constexpr auto noHandle = "Missing CAD engine handle";
constexpr auto noOutput = "Missing output pointer";
constexpr auto noBytes = "Expected nonempty CAD scene bytes";
constexpr auto noScene = "Load a CAD scene first";
constexpr auto noSlide = "Begin a slide before applying a load, stepping or reading it";
constexpr auto invalidLoad = "Slide load and gravity must be finite";
constexpr auto notResolved = "Geometric constraints did not converge";
constexpr auto notRectangular = "Bar study requires an uncut rectangular extrusion";
constexpr auto invalidBar = "Expected a valid load case, finite force and positive resolution";
constexpr auto noStudy = "Unknown bar study";
constexpr auto noResults = "Solve this bar study first";
constexpr auto invalidField = "Nodal field exceeds Float32 range";
constexpr auto invalidVertex = "World coordinate exceeds Float32 range";
constexpr auto oversizedMesh = "Mesh exceeds the CAD buffer size limit";
constexpr uint32_t components = 3;
constexpr auto unexpected = "Unexpected native CAD error";

struct BarStudy {
    cad::Vec3 dimensions;
    cad::Material material;
    double force;
    uint32_t resolution;
    cad::fea::BarLoad load;
    CadStress summary{};
    uint32_t nx{}, ny{}, nz{};
    std::vector<float> field{}, displacements{}, axialStress{};
};

float nodalValue(double value) {
    if (!std::isfinite(value) || std::abs(value) > std::numeric_limits<float>::max())
        throw std::overflow_error(invalidField);
    return static_cast<float>(value);
}

void worldVertices(std::vector<float>& out, const std::vector<cad::Vec3>& vertices,
                   const cad::resolver::Pose& pose) {
    if (vertices.size() > UINT32_MAX / components) throw std::length_error(oversizedMesh);
    out.clear();
    out.reserve(vertices.size() * components);
    for (auto local : vertices) {
        const auto [x, y, z] = pose.apply(local);
        for (double value : {x, y, z}) {
            if (!std::isfinite(value) || std::abs(value) > std::numeric_limits<float>::max())
                throw std::overflow_error(invalidVertex);
            out.push_back(static_cast<float>(value));
        }
    }
}
}

struct EngineHandle {
    // Error handling itself must not allocate or let exceptions cross the ABI.
    mutable char error[errorCapacity]{};
    cad::ir::Scene scene;
    std::optional<cad::resolver::Result> resolved;
    std::optional<cad::physics::Slide> slide;
    cad::Force axial{};
    cad::Vec3 gravity{};
    std::unordered_map<uint32_t, BarStudy> studies;
    std::vector<float> triangles, edges;

    const cad::resolver::Result& resolve() {
        if (scene.assembly.poses.empty()) throw std::logic_error(noScene);
        if (!resolved) {
            const auto result = scene.assembly.resolve();
            if (!result.converged) throw std::runtime_error(notResolved);
            resolved = result;
        }
        return *resolved;
    }

    cad::physics::Slide& active() {
        if (!slide) throw std::logic_error(noSlide);
        return *slide;
    }

    const BarStudy& results(uint32_t id) const {
        const auto it = studies.find(id);
        if (it == studies.end()) throw std::invalid_argument(noStudy);
        if (it->second.field.empty()) throw std::logic_error(noResults);
        return it->second;
    }
};

namespace {
template<class Action>
int32_t guarded(const EngineHandle* e, Action action) noexcept {
    if (!e) return failure;
    try {
        action();
        e->error[0] = '\0';
        return success;
    } catch (const std::exception& ex) {
        std::snprintf(e->error, errorCapacity, "%s", ex.what());
    } catch (...) {
        std::snprintf(e->error, errorCapacity, "%s", unexpected);
    }
    return failure;
}

CadSlide snapshot(const cad::physics::Slide& slide) {
    const auto& state = slide.state();
    return {state.position.si, state.velocity.si, state.springForce.si,
            state.stopForce.si, state.peakReactionForce.si};
}
}

namespace cad::physics {
SlideCheckpoint saveSlide(EngineHandle& engine) {
    return {engine.active(), engine.axial, engine.gravity};
}

CadSlide restoreSlide(EngineHandle& engine, const SlideCheckpoint& saved) {
    engine.slide = saved.slide;
    engine.axial = saved.axial;
    engine.gravity = saved.gravity;
    return snapshot(saved.slide);
}
}

extern "C" {
EngineHandle* cad_engine_create(void) {
    try { return new EngineHandle{}; }
    catch (...) { return nullptr; }
}

void cad_engine_destroy(EngineHandle* e) { delete e; }

const char* cad_error(const EngineHandle* e) { return e ? e->error : noHandle; }

int32_t cad_eval_ir(EngineHandle* e, const uint8_t* bytes, uint32_t len) {
    return guarded(e, [&] {
        if (!bytes || !len) throw std::invalid_argument(noBytes);
        // Finish decoding before replacing the last usable scene and its results.
        auto scene = cad::ir::decode({bytes, len});
        e->scene = std::move(scene);
        e->resolved.reset();
        e->slide.reset();
        e->studies.clear();
        e->triangles.clear();
        e->edges.clear();
    });
}

int32_t cad_resolve_constraints(EngineHandle* e, int32_t* dof, double* residual) {
    return guarded(e, [&] {
        if (!dof || !residual) throw std::invalid_argument(noOutput);
        const auto& result = e->resolve();
        *dof = result.degreesOfFreedom;
        *residual = result.residualNorm;
    });
}

int32_t cad_body(EngineHandle* e, uint32_t body_id, CadBody* out) {
    return guarded(e, [&] {
        if (!out) throw std::invalid_argument(noOutput);
        const auto& assembly = e->scene.assembly;
        const auto& pose = assembly.poses.at(body_id);
        const auto& t = pose.translation;
        const auto& q = pose.rotation;
        *out = {assembly.mass(body_id), {t.x,t.y,t.z}, {q.w,q.x,q.y,q.z}};
    });
}

int32_t cad_mesh(EngineHandle* e, uint32_t body_id, uint32_t child, CadMesh* out) {
    return guarded(e, [&] {
        if (!out) throw std::invalid_argument(noOutput);
        e->resolve();
        const auto& assembly = e->scene.assembly;
        const auto& pose = assembly.poses.at(body_id);
        const auto& solid = assembly.solids(body_id).at(child);
        const auto mesh = solid.mesh();
        worldVertices(e->triangles, mesh.triangles, pose);
        worldVertices(e->edges, mesh.edges, pose);
        *out = {solid.massProperties().mass, e->triangles.data(), e->edges.data(),
                static_cast<uint32_t>(e->triangles.size()), static_cast<uint32_t>(e->edges.size())};
    });
}

int32_t cad_slide_begin(EngineHandle* e, uint32_t joint_id, CadSlide* out) {
    return guarded(e, [&] {
        if (!out) throw std::invalid_argument(noOutput);
        e->resolve();
        e->slide = e->scene.assembly.slide(joint_id);
        e->axial = {};
        e->gravity = {};
        *out = snapshot(*e->slide);
    });
}

int32_t cad_slide_load(EngineHandle* e, double axial_n, double gx, double gy, double gz) {
    return guarded(e, [&] {
        e->active();
        if (!std::isfinite(axial_n) || !std::isfinite(gx) ||
            !std::isfinite(gy) || !std::isfinite(gz)) throw std::invalid_argument(invalidLoad);
        e->axial = cad::Force{axial_n};
        e->gravity = {gx,gy,gz};
    });
}

int32_t cad_physics_step(EngineHandle* e, double dt, int32_t substeps) {
    return guarded(e, [&] {
        e->active().step(cad::Time{dt}, e->axial, e->gravity, substeps);
    });
}

int32_t cad_slide_read(EngineHandle* e, CadSlide* out) {
    return guarded(e, [&] {
        if (!out) throw std::invalid_argument(noOutput);
        *out = snapshot(e->active());
    });
}

int32_t cad_define_bar(EngineHandle* e, uint32_t study_id, uint32_t body_id, uint32_t child,
                       double force_n, uint32_t resolution) {
    return cad_define_bar_load(e,study_id,body_id,child,force_n,resolution,CAD_BAR_AXIAL);
}

int32_t cad_define_bar_load(EngineHandle* e, uint32_t study_id, uint32_t body_id, uint32_t child,
                            double force_n, uint32_t resolution, CadBarLoad load) {
    return guarded(e, [&] {
        if (!std::isfinite(force_n) || !resolution || (load!=CAD_BAR_AXIAL && load!=CAD_BAR_CANTILEVER))
            throw std::invalid_argument(invalidBar);
        if (!e->scene.rectangular.at(body_id).at(child)) throw std::invalid_argument(notRectangular);
        const auto& solid = e->scene.assembly.solids(body_id).at(child);
        const auto bounds = solid.bounds();
        // Boundary conditions use the local solid axes, independent of assembly pose.
        const auto mode = load==CAD_BAR_AXIAL ? cad::fea::BarLoad::Axial : cad::fea::BarLoad::Cantilever;
        e->studies.insert_or_assign(study_id, BarStudy{
            bounds.max - bounds.min, solid.material(), force_n, resolution, mode});
    });
}

int32_t cad_stress_solve(EngineHandle* e, uint32_t study_id, double* safety, double* von_mises) {
    return guarded(e, [&] {
        if (!safety || !von_mises) throw std::invalid_argument(noOutput);
        auto it = e->studies.find(study_id);
        if (it == e->studies.end()) throw std::invalid_argument(noStudy);
        auto& bar = it->second;
        const auto [x,y,z] = bar.dimensions;
        const auto r = cad::fea::solveBar(x,y,z,bar.material,bar.force,bar.resolution,bar.load);
        std::vector<float> field, axialStress, displacements;
        field.reserve(r.nodeCount);
        axialStress.reserve(r.nodeCount);
        displacements.reserve(r.nodeCount*components);
        for (std::size_t i = 0; i < r.nodeCount; ++i) {
            field.push_back(nodalValue(r.nodalVonMises[i]));
            axialStress.push_back(nodalValue(r.nodalAxialStress[i]));
            for (uint32_t axis=0; axis<components; ++axis)
                displacements.push_back(nodalValue(r.displacement[i][axis]));
        }
        bar.nx = r.nx;
        bar.ny = r.ny;
        bar.nz = r.nz;
        bar.field = std::move(field);
        bar.displacements = std::move(displacements);
        bar.axialStress = std::move(axialStress);
        bar.summary = {r.safetyFactor, r.maxVonMises, r.maxDisplacement, r.relativeResidual,
                       static_cast<uint32_t>(r.iterations), static_cast<uint32_t>(r.nodeCount),
                       static_cast<uint32_t>(r.elementCount)};
        *safety = r.safetyFactor;
        *von_mises = r.maxVonMises;
    });
}

int32_t cad_stress_read(EngineHandle* e, uint32_t study_id, CadStress* out) {
    return guarded(e, [&] {
        if (!out) throw std::invalid_argument(noOutput);
        *out = e->results(study_id).summary;
    });
}

const float* cad_stress_field(const EngineHandle* e, uint32_t study_id, uint32_t* count) {
    if (count) *count = 0;
    const float* data = nullptr;
    guarded(e, [&] {
        if (!count) throw std::invalid_argument(noOutput);
        const auto& field = e->results(study_id).field;
        *count = static_cast<uint32_t>(field.size());
        data = field.data();
    });
    return data;
}

int32_t cad_bar_fields(const EngineHandle* e, uint32_t study_id, CadBarFields* out) {
    return guarded(e,[&] {
        if (!out) throw std::invalid_argument(noOutput);
        const auto& bar = e->results(study_id);
        *out = {bar.nx,bar.ny,bar.nz,bar.displacements.data(),bar.axialStress.data()};
    });
}
}
