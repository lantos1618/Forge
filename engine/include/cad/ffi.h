#pragma once
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif
// All quantities crossing this interface use SI. Indices start at zero.
// A handle is single-threaded. Mutating calls return zero on success.
typedef struct EngineHandle EngineHandle;
typedef struct {
    double mass_kg, translation[3], rotation_wxyz[4];
} CadBody;
typedef struct {
    double mass_kg;
    const float *triangles, *edges;
    uint32_t triangle_floats, edge_floats;
} CadMesh;
typedef struct {
    double position, velocity, spring_force, stop_force, peak_reaction;
} CadSlide;
typedef struct {
    double safety_factor, max_von_mises, max_displacement, residual;
    uint32_t iterations, nodes, elements;
} CadStress;
typedef enum { CAD_BAR_AXIAL, CAD_BAR_CANTILEVER } CadBarLoad;
typedef struct {
    uint32_t nx, ny, nz; // Cell counts, node index = x + (nx+1)*(y + (ny+1)*z)
    const float *displacements; // Interleaved local xyz in m, three per node
    const float *axial_stress; // Signed normal stress along local X in Pa
} CadBarFields;

EngineHandle* cad_engine_create(void);
void cad_engine_destroy(EngineHandle*);
const char* cad_error(const EngineHandle*);
int32_t cad_eval_ir(EngineHandle*, const uint8_t* bytes, uint32_t len);
int32_t cad_resolve_constraints(EngineHandle*, int32_t* dof, double* residual);
int32_t cad_body(EngineHandle*, uint32_t body_id, CadBody* out);
// One child solid in the resolved assembly pose. Flat xyz in world metres,
// grouped as CCW triangles and feature line segments. Counts are floats.
// Borrowed arrays expire at the next mesh call, scene reload or destruction.
int32_t cad_mesh(EngineHandle*, uint32_t body_id, uint32_t child, CadMesh* out);
int32_t cad_slide_begin(EngineHandle*, uint32_t joint_id, CadSlide* out);
int32_t cad_slide_load(EngineHandle*, double axial_n, double gx, double gy, double gz);
int32_t cad_physics_step(EngineHandle*, double dt, int32_t substeps);
int32_t cad_slide_read(EngineHandle*, CadSlide* out);
int32_t cad_define_bar(EngineHandle*, uint32_t study_id, uint32_t body_id, uint32_t child,
                       double force_n, uint32_t resolution);
int32_t cad_define_bar_load(EngineHandle*, uint32_t study_id, uint32_t body_id, uint32_t child,
                            double force_n, uint32_t resolution, CadBarLoad);
int32_t cad_stress_solve(EngineHandle*, uint32_t study_id, double* safety, double* von_mises);
int32_t cad_stress_read(EngineHandle*, uint32_t study_id, CadStress* out);
// Borrowed nodal stress in Pa, valid until redefinition, re-solve, reload or destruction.
const float* cad_stress_field(const EngineHandle*, uint32_t study_id, uint32_t* count);
// The nodal arrays have the same lifetime as cad_stress_field.
int32_t cad_bar_fields(const EngineHandle*, uint32_t study_id, CadBarFields* out);
#ifdef __cplusplus
}
#endif
