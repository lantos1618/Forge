#define NODE_ADDON_API_CPP_EXCEPTIONS_ALL
#include <napi.h>
#include "cad/ffi.h"
#include "cad/exhaust.hpp"
#include "cad/manifold.hpp"
#include "cad/optimize.hpp"
#include "cad/wave.hpp"
#include "cad/wave_volume.hpp"
#include "cad/air.hpp"
#if defined(__APPLE__) && !defined(FORGE_PORTABLE_CPU)
#include "cad/wave_metal.hpp"
#endif
#include "mechanism_config.hpp"
#include "slide_checkpoint.hpp"

#include <algorithm>
#include <cmath>
#include <limits>
#include <memory>
#include <span>
#include <stdexcept>

namespace {
using namespace Napi;
namespace key {
constexpr auto exhaust="Exhaust",jetJ="jetJ",probe="probePa",outletPa="outletPa";
constexpr auto manifold="Manifold", cells="cells";
constexpr auto checkpoint="checkpoint",restore="restore";
constexpr auto scene = "Scene", optimize = "optimize", resolve = "resolve", body = "body";
constexpr auto mesh = "mesh", triangles = "triangles", edges = "edges";
constexpr auto begin = "begin", step = "step", stress = "stress";
constexpr auto bytes = "bytes";
constexpr auto dof = "degreesOfFreedom", residual = "residual", mass = "mass";
constexpr auto translation = "translation", rotation = "rotation";
constexpr auto position = "position", velocity = "velocity", spring = "springForce";
constexpr auto stop = "stopForce", peak = "peakReactionForce";
constexpr auto safety = "safetyFactor", vm = "maxVonMises", displacement = "maxDisplacement";
constexpr auto nodes = "nodes", elements = "elements", iterations = "iterations", field = "field";
constexpr auto nx = "nx", ny = "ny", nz = "nz", displacements = "displacements", axialStress = "axialStress";
constexpr auto mechanism = "Mechanism", grab = "grab", drag = "drag", release = "release";
constexpr auto reset = "reset", state = "state", omega = "angularVelocity", speed = "speed";
constexpr auto bodies = "bodies", joints = "joints", contacts = "contacts";
constexpr auto coils = "coils", properties = "coilProperties", rate = "rate", solidHeight = "solidHeight";
constexpr auto peakPerLength = "peakStressPerMetre", inner = "inner", outer = "outer";
constexpr auto span = "span", compression = "compression", force = "force", bound = "bound", peakStress = "peakStress";
constexpr auto springTorque = "springTorque";
constexpr auto pressure = "pressure", temperature = "temperature", volume = "volume";
constexpr auto gasForce = "gasForce", heatAdded = "heatAdded";
constexpr auto quickExhaust = "quickExhaust", setSupply = "setSupply", supplying = "supplying";
constexpr auto setSupplyPressure = "setSupplyPressure";
constexpr auto inletFlow = "inletFlow", ventFlow = "ventFlow", transferFlow = "transferFlow";
constexpr auto exhaustFlow = "exhaustFlow", lipGap = "lipGap";
constexpr auto pilotMass = "pilotMass", cylinderMass = "cylinderMass";
constexpr auto peakVentFlow = "peakVentFlow", peakExhaustFlow = "peakExhaustFlow";
constexpr auto air = "air", grid = "grid", width = "width", spacing = "spacing", first = "first", axes = "axes";
constexpr auto ambient = "ambient", outletPressure = "outletPressure", peakPressure = "peakPressure";
constexpr auto portMass = "portMass", boundaryMass = "boundaryMass", initialMass = "initialMass";
constexpr auto backend="backend", device="device", transportSteps="transportSteps", submissions="submissions";
constexpr auto adaptive="adaptive", leafCells="leafCells", coarseCells="coarseCells", remeshes="remeshes";
constexpr auto cellUpdates="cellUpdates", uniformUpdates="uniformUpdates";
constexpr auto controllerSeconds="controllerSeconds", transportSeconds="transportSeconds", bodySeconds="bodySeconds";
constexpr auto gpuSeconds="gpuSeconds";
constexpr auto rigidSteps="rigidSteps", chamberSteps="chamberSteps", contactSteps="contactSteps";
constexpr auto peakSpeed = "peakSpeed", active = "active";
constexpr auto wave = "waveBenchmark", time = "time", front = "front", reacted = "reacted";
constexpr auto waveVolume="WaveVolume", fields="fields";
constexpr auto snapshot="snapshot", lastGpuMs="lastGpuMs";
constexpr auto beamState="beamState";
constexpr auto xMin = "xMin", xMax = "xMax", frames = "frames";
constexpr auto energy = "energy", initial = "initial", finalValue = "final", inflow = "netInflow";
constexpr auto a = "a", b = "b", childA = "childA", childB = "childB";
constexpr auto depth = "depth", point = "point", normal = "normal";
}
constexpr auto invalidIR = "Expected a CAD scene encoded as Uint8Array";
constexpr auto invalidField = "Missing native stress field";
constexpr auto axialCase = "axial", cantileverCase = "cantilever";
constexpr auto invalidBarLoad = "Expected an axial or cantilever bar load";
constexpr uint32_t displacementComponents = 3;
constexpr auto invalidNumber = "Expected a finite number";
constexpr auto invalidIndex = "Expected a nonnegative integer within native range";
constexpr auto invalidVector = "Expected a Float64Array";
constexpr auto invalidManifold = "Invalid pipe, port or exhaust charge record";
enum PipeField : size_t { startX,startY,startZ, endX,endY,endZ, tubeRadius, pipeWidth };
enum ChargeField : size_t { massKg,internalJ,volumeM3,areaM2,chargeWidth };
constexpr auto invalidBatch = "A batch must contain at least one step";
constexpr auto invalidSlide = "Expected a saved native slide";
constexpr napi_type_tag slideTag{0xfed65d3ca33e4d2a,0x8695941349ce3bb0};
constexpr auto invalidWave = "Expected a boolean reaction switch";
constexpr auto invalidWaveOptions="Expected boolean reaction and corrugation switches";
constexpr auto autoBackend="auto", invalidBackend="Choose auto, cpu or metal for the wave solver";
constexpr auto noWaveDevice="Metal wave solver requested but no compatible device is available";
constexpr auto invalidSupply = "Expected a boolean supply switch";
constexpr auto invalidAirField = "Expected a boolean air field option";
constexpr uint32_t activeStudy = 0; // TS owns a copy of each completed study.

double scalar(Value v) {
    if (!v.IsNumber()) throw std::invalid_argument(invalidNumber);
    const double x = v.As<Number>().DoubleValue();
    if (!std::isfinite(x)) throw std::invalid_argument(invalidNumber);
    return x;
}
int indexOf(Value v) {
    const double x = scalar(v);
    if (x < 0 || x > std::numeric_limits<int>::max() || std::trunc(x) != x)
        throw std::invalid_argument(invalidIndex);
    return static_cast<int>(x);
}
std::span<const double> doubles(Value v) {
    if (!v.IsTypedArray() || v.As<TypedArray>().TypedArrayType() != napi_float64_array)
        throw std::invalid_argument(invalidVector);
    const auto array = v.As<Float64Array>();
    if (!array.ElementLength()) throw std::invalid_argument(invalidVector);
    return {array.Data(),array.ElementLength()};
}
std::vector<double> vectorOf(Value v) {
    const auto values=doubles(v);
    return {values.begin(),values.end()};
}
template<typename ArrayType=Float64Array,typename Container>
ArrayType numbers(Env env, const Container& values) {
    auto array = ArrayType::New(env,std::size(values));
    std::copy(std::begin(values),std::end(values),array.Data());
    return array;
}
Float32Array coordinates(Env env, const float* data, std::size_t count) {
    auto array = Float32Array::New(env, count);
    if (count) std::copy_n(data, count, array.Data());
    return array;
}
Object motion(Env env, const CadSlide& s) {
    auto out = Object::New(env);
    out.Set(key::position,s.position);
    out.Set(key::velocity,s.velocity);
    out.Set(key::spring,s.spring_force);
    out.Set(key::stop,s.stop_force);
    out.Set(key::peak,s.peak_reaction);
    return out;
}

class Exhaust : public ObjectWrap<Exhaust> {
    cad::air::Exhaust gas;
public:
    explicit Exhaust(const CallbackInfo &info) : ObjectWrap<Exhaust>(info),
        gas(scalar(info[0]),scalar(info[1]),scalar(info[2])) {}
    Napi::Value step(const CallbackInfo& info) {
        const auto result=gas.step(scalar(info[0]),scalar(info[1]),scalar(info[2]),scalar(info[3]),scalar(info[4]));
        auto out=Object::New(info.Env());
        out.Set(key::mass,result.mass);
        out.Set(key::energy,result.energy);
        out.Set(key::jetJ,result.jetJ);
        out.Set(key::outletPa,result.outletPa);
        if (!result.probe.empty()) out.Set(key::probe,numbers(info.Env(),result.probe));
        return out;
    }
    Napi::Value checkpoint(const CallbackInfo& info) {
        return numbers(info.Env(),gas.checkpoint());
    }
    void restore(const CallbackInfo& info) { gas.restore(vectorOf(info[0])); }
    static Function create(Napi::Env env) {
        return DefineClass(env,key::exhaust,{InstanceMethod(key::step,&Exhaust::step),
            InstanceMethod(key::checkpoint,&Exhaust::checkpoint),InstanceMethod(key::restore,&Exhaust::restore)});
    }
};

// One call advances the entire connected air domain. Stepping one port
// per call would advance shared collector time once for every cylinder.
class Manifold : public ObjectWrap<Manifold> {
    using Solver=cad::air::Manifold;
    Solver gas;
    static bool meshFlag(Napi::Value v) {
        if (v.IsUndefined()) return false;
        if (!v.IsBoolean()) throw std::invalid_argument("Expected a boolean mesh or local stepping option");
        return v.As<Boolean>().Value();
    }
    static unsigned groupWidth(Napi::Value v) {
        if (v.IsUndefined()) return 1;
        const auto width=scalar(v);
        if (width!=1 && width!=4) throw std::invalid_argument("Expected exhaust group width 1 or 4");
        return unsigned(width);
    }
    static Solver::Backend requested(Napi::Value v) {
        if (v.IsUndefined()) return Solver::Backend::cpu;
        if (v.IsString()) {
            const auto name=v.As<String>().Utf8Value();
            if (name=="cpu") return Solver::Backend::cpu;
            if (name=="metal") return Solver::Backend::metal;
            if (name=="auto") return Solver::Backend::automatic;
            if (name=="v8-auto") return Solver::Backend::v8Automatic;
        }
        throw std::invalid_argument("Expected manifold backend auto, metal or cpu");
    }
    template<class Record>
    static std::vector<Record> geometry(Napi::Value input) {
        const auto data=vectorOf(input);
        if (data.size()%pipeWidth) throw std::invalid_argument(invalidManifold);
        std::vector<Record> result;
        for (size_t i=0;i<data.size();i+=pipeWidth) {
            result.push_back({{data[i+startX],data[i+startY],data[i+startZ]},
                              {data[i+endX],data[i+endY],data[i+endZ]},data[i+tubeRadius]});
        }
        return result;
    }
public:
    explicit Manifold(const CallbackInfo& info) : ObjectWrap<Manifold>(info),
        gas(scalar(info[0]),geometry<Solver::Tube>(info[1]),geometry<Solver::Port>(info[2]),
            geometry<Solver::Port>(info[3]),requested(info[4]),groupWidth(info[5]),
            info[6].IsUndefined() ? 0 : indexOf(info[6]),meshFlag(info[7]),meshFlag(info[8])) {}
    Napi::Value backend(const CallbackInfo& info) {
        return String::New(info.Env(),gas.backend()==Solver::Backend::metal ? "metal" : "cpu");
    }
    Napi::Value profile(const CallbackInfo& info) {
        const auto p=gas.profile();
        auto out=Object::New(info.Env());
        out.Set("submissions",double(p.submissions));
        out.Set("substeps",double(p.substeps));
        out.Set("v8Groups",p.v8Groups);
        out.Set("v8Dispatches",double(p.v8Dispatches));
        out.Set("v8ParallelSubmissions",double(p.v8ParallelSubmissions));
        out.Set("baseCells",p.baseCells);
        out.Set("fineCells",p.fineCells);
        out.Set("maxVolumeCells",p.maxVolumeCells);
        out.Set("minCells",p.minCells);
        out.Set("maxCells",p.maxCells);
        out.Set("meshChanges",double(p.meshChanges));
        out.Set("activeCellSteps",double(p.activeCellSteps));
        out.Set("coarseCellSteps",double(p.coarseCellSteps));
        out.Set("skippedCoarseSteps",double(p.skippedCoarseSteps));
        out.Set("pairedSteps",double(p.pairedSteps));
        out.Set("gpuMs",p.gpuMs);
        out.Set("waitMs",p.waitMs);
        out.Set("wallMs",p.wallMs);
        return out;
    }
    Napi::Value stepPacked(const CallbackInfo& info) {
        const auto data=doubles(info[1]);
        if (data.size()%chargeWidth) throw std::invalid_argument(invalidManifold);
        std::vector<Solver::Charge> charges;
        charges.reserve(data.size()/chargeWidth);
        for (size_t i=0;i<data.size();i+=chargeWidth)
            charges.push_back({data[i+massKg],data[i+internalJ],data[i+volumeM3],data[i+areaM2]});
        const auto result=gas.step(scalar(info[0]),charges);
        // One owned buffer per crank step. Manifold.ts splits it into
        // views so a recorded frame remains valid after the next step.
        size_t count=result.mass.size()+result.energy.size()+result.jetJ.size()+result.outletPa.size();
        for (size_t k=0;k<result.probes.size();++k)
            count+=result.probes[k].size()+result.volumeRates[k].size();
        auto out=Float64Array::New(info.Env(),count);
        auto p=out.Data();
        auto append=[&](const auto& field){ p=std::copy(field.begin(),field.end(),p); };
        append(result.mass);
        append(result.energy);
        append(result.jetJ);
        append(result.outletPa);
        for (const auto& signal:result.probes) append(signal);
        for (const auto& signal:result.volumeRates) append(signal);
        return out;
    }
    Napi::Value cells(const CallbackInfo& info) { return Number::New(info.Env(),gas.cells()); }
    Napi::Value webgpuGrid(const CallbackInfo& info) {
        const auto grid=gas.webgpuGrid();
        const auto env=info.Env();
        auto out=Object::New(env);
        out.Set("links",numbers<Int32Array>(env,grid.links));
        out.Set("ports",numbers<Float32Array>(env,grid.ports));
        out.Set("indices",numbers<Uint32Array>(env,grid.indices));
        out.Set(key::cells,numbers<Float32Array>(env,grid.cells));
        out.Set("dx",grid.dx);
        out.Set(key::volume,grid.volume);
        out.Set("density",grid.density);
        return out;
    }
    void loadWebgpu(const CallbackInfo& info) {
        if (!info[0].IsTypedArray() || info[0].As<TypedArray>().TypedArrayType()!=napi_float32_array)
            throw std::invalid_argument("Expected a Float32Array of WebGPU manifold cells");
        const auto cells=info[0].As<Float32Array>();
        gas.loadWebgpu({cells.Data(),cells.ElementLength()},scalar(info[1]),scalar(info[2]));
    }
    Napi::Value adaptiveField(const CallbackInfo& info) { return numbers(info.Env(),gas.adaptiveField()); }
    Napi::Value stepV8(const CallbackInfo& info) {
        return numbers(info.Env(),gas.stepV8(doubles(info[0]),doubles(info[1]),scalar(info[2]),indexOf(info[3])));
    }
    Napi::Value checkpoint(const CallbackInfo& info) { return numbers(info.Env(),gas.checkpoint()); }
    void restore(const CallbackInfo& info) { gas.restore(vectorOf(info[0])); }
    static Function create(Napi::Env env) {
        return DefineClass(env,key::manifold,{InstanceMethod("stepPacked",&Manifold::stepPacked),
            InstanceMethod("webgpuGrid",&Manifold::webgpuGrid),InstanceMethod("loadWebgpu",&Manifold::loadWebgpu),
            InstanceMethod("adaptiveField",&Manifold::adaptiveField),
            InstanceMethod("stepV8",&Manifold::stepV8),
            InstanceMethod("backend",&Manifold::backend),InstanceMethod("profile",&Manifold::profile),
            InstanceMethod(key::cells,&Manifold::cells),InstanceMethod(key::checkpoint,&Manifold::checkpoint),
            InstanceMethod(key::restore,&Manifold::restore)});
    }
};

class Scene : public ObjectWrap<Scene> {
    std::unique_ptr<EngineHandle,decltype(&cad_engine_destroy)> owner{cad_engine_create(),cad_engine_destroy};
    EngineHandle* handle = owner.get();

    void check(int32_t code) const {
        if (code) throw std::runtime_error(cad_error(handle));
    }
    Napi::Value resolve(const CallbackInfo& info) {
        int32_t dof{};
        double residual{};
        check(cad_resolve_constraints(handle,&dof,&residual));
        auto out = Object::New(info.Env());
        out.Set(key::dof,dof);
        out.Set(key::residual,residual);
        return out;
    }
    Napi::Value body(const CallbackInfo& info) {
        CadBody data{};
        check(cad_body(handle,indexOf(info[0]),&data));
        auto out = Object::New(info.Env());
        out.Set(key::mass,data.mass_kg);
        out.Set(key::translation,numbers(info.Env(),data.translation));
        out.Set(key::rotation,numbers(info.Env(),data.rotation_wxyz));
        return out;
    }
    Napi::Value mesh(const CallbackInfo& info) {
        CadMesh data{};
        check(cad_mesh(handle, indexOf(info[0]), indexOf(info[1]), &data));
        auto out = Object::New(info.Env());
        out.Set(key::mass, data.mass_kg);
        out.Set(key::triangles, coordinates(info.Env(), data.triangles, data.triangle_floats));
        out.Set(key::edges, coordinates(info.Env(), data.edges, data.edge_floats));
        return out;
    }
    Napi::Value begin(const CallbackInfo& info) {
        CadSlide state{};
        check(cad_slide_begin(handle,indexOf(info[0]),&state));
        return motion(info.Env(),state);
    }
    Napi::Value checkpoint(const CallbackInfo& info) {
        using State = cad::physics::SlideCheckpoint;
        auto snapshot = std::make_unique<State>(cad::physics::saveSlide(*handle));
        const auto saved = External<State>::New(info.Env(),snapshot.get(),
            [](Napi::Env, State* state) { delete state; });
        snapshot.release();
        saved.TypeTag(&slideTag);
        auto out = Object::New(info.Env());
        out.Set(key::state,saved);
        out.Set(key::bytes,sizeof(State));
        return out;
    }
    Napi::Value restore(const CallbackInfo& info) {
        if (!info[0].IsExternal()) throw std::invalid_argument(invalidSlide);
        const auto saved = info[0].As<External<cad::physics::SlideCheckpoint>>();
        if (!saved.CheckTypeTag(&slideTag)) throw std::invalid_argument(invalidSlide);
        return motion(info.Env(),cad::physics::restoreSlide(*handle,*saved.Data()));
    }
    Napi::Value step(const CallbackInfo& info) {
        const double dt = scalar(info[0]);
        const int substeps = indexOf(info[1]);
        const int ticks = indexOf(info[2]);
        if (!ticks) throw std::invalid_argument(invalidBatch);
        check(cad_slide_load(handle,scalar(info[3]),scalar(info[4]),scalar(info[5]),scalar(info[6])));
        for (int i=0; i<ticks; ++i) check(cad_physics_step(handle,dt,substeps));
        CadSlide state{};
        check(cad_slide_read(handle,&state));
        return motion(info.Env(),state);
    }
    Napi::Value stress(const CallbackInfo& info) {
        CadBarLoad load = CAD_BAR_AXIAL;
        if (!info[4].IsUndefined()) {
            if (!info[4].IsString()) throw std::invalid_argument(invalidBarLoad);
            const auto mode = info[4].As<String>().Utf8Value();
            if (mode == cantileverCase) load = CAD_BAR_CANTILEVER;
            else if (mode != axialCase) throw std::invalid_argument(invalidBarLoad);
        }
        check(cad_define_bar_load(handle,activeStudy,indexOf(info[0]),indexOf(info[1]),
                                  scalar(info[2]),indexOf(info[3]),load));
        double factor{}, stress{};
        check(cad_stress_solve(handle,activeStudy,&factor,&stress));
        CadStress s{};
        check(cad_stress_read(handle,activeStudy,&s));
        uint32_t count{};
        const auto data = cad_stress_field(handle,activeStudy,&count);
        if (!data || count != s.nodes) throw std::runtime_error(invalidField);
        CadBarFields fields{};
        check(cad_bar_fields(handle,activeStudy,&fields));
        auto out = Object::New(info.Env());
        out.Set(key::safety,factor);
        out.Set(key::vm,stress);
        out.Set(key::displacement,s.max_displacement);
        out.Set(key::residual,s.residual);
        out.Set(key::iterations,s.iterations);
        out.Set(key::nodes,s.nodes);
        out.Set(key::elements,s.elements);
        out.Set(key::nx,fields.nx);
        out.Set(key::ny,fields.ny);
        out.Set(key::nz,fields.nz);
        out.Set(key::field,coordinates(info.Env(),data,count));
        out.Set(key::axialStress,coordinates(info.Env(),fields.axial_stress,count));
        out.Set(key::displacements,coordinates(info.Env(),fields.displacements,count*displacementComponents));
        return out;
    }
public:
    explicit Scene(const CallbackInfo& info) : ObjectWrap<Scene>(info) {
        if (!handle) throw std::bad_alloc{};
        if (!info[0].IsTypedArray() || info[0].As<TypedArray>().TypedArrayType()!=napi_uint8_array)
            throw std::invalid_argument(invalidIR);
        const auto data = info[0].As<Uint8Array>();
        if (data.ElementLength() > UINT32_MAX) throw std::length_error(invalidIR);
        check(cad_eval_ir(handle,data.Data(),static_cast<uint32_t>(data.ElementLength())));
    }
    static Function create(Napi::Env env) {
        return DefineClass(env,key::scene,{
            InstanceMethod(key::resolve,&Scene::resolve), InstanceMethod(key::body,&Scene::body),
            InstanceMethod(key::mesh,&Scene::mesh),
            InstanceMethod(key::begin,&Scene::begin), InstanceMethod(key::step,&Scene::step),
            InstanceMethod(key::checkpoint,&Scene::checkpoint), InstanceMethod(key::restore,&Scene::restore),
            InstanceMethod(key::stress,&Scene::stress),
        });
    }
};

class Mechanism : public ObjectWrap<Mechanism> {
    cad::mechanism::System system;
    static cad::Assembly load(const CallbackInfo& info) {
        if (!info[0].IsTypedArray() || info[0].As<TypedArray>().TypedArrayType()!=napi_uint8_array)
            throw std::invalid_argument(invalidIR);
        const auto data=info[0].As<Uint8Array>();
        return cad::ir::decode({data.Data(),data.ElementLength()}).assembly;
    }
    static Array triple(Napi::Env env,cad::Vec3 v) {
        auto out=Array::New(env,3);
        for (unsigned i=0;i<3;++i) out.Set(i,v[i]);
        return out;
    }
    void grab(const CallbackInfo& info) {
        system.grab(indexOf(info[0]),{scalar(info[1]),scalar(info[2]),scalar(info[3])});
    }
    void drag(const CallbackInfo& info) { system.drag({scalar(info[0]),scalar(info[1]),scalar(info[2])}); }
    void setSupply(const CallbackInfo& info) {
        if (!info[0].IsBoolean()) throw std::invalid_argument(invalidSupply);
        system.setSupply(info[0].As<Boolean>().Value());
    }
    void setSupplyPressure(const CallbackInfo& info) {
        system.setSupplyPressure(scalar(info[0]));
    }
    void release(const CallbackInfo&) { system.release(); }
    void reset(const CallbackInfo&) { system.reset(); }
    Napi::Value coilProperties(const CallbackInfo& info) {
        auto env=info.Env();
        auto row=Object::New(env);
        const auto& c=system.coilProperties(indexOf(info[0]));
        row.Set(key::rate,c.rate);
        row.Set(key::mass,c.mass);
        row.Set(key::solidHeight,c.solidHeight);
        row.Set(key::peakPerLength,c.peakStressPerMetre);
        row.Set(key::inner,numbers(env,c.inner));
        row.Set(key::outer,numbers(env,c.outer));
        return row;
    }
    static bool withField(Napi::Value option) {
        if (option.IsUndefined()) return true;
        if (!option.IsBoolean()) throw std::invalid_argument(invalidAirField);
        return option.As<Boolean>().Value();
    }
    static Object airSample(Napi::Env env, const cad::air::State& air, bool includeField) {
        const auto& grid=air.grid;
        auto axes=Array::New(env,grid.axes.size());
        for (unsigned i=0;i<grid.axes.size();++i) axes.Set(i,triple(env,grid.axes[i]));
        auto layout=Object::New(env);
        layout.Set(key::width,grid.width);
        layout.Set(key::depth,grid.depth);
        layout.Set(key::spacing,grid.spacing);
        layout.Set(key::first,triple(env,grid.first));
        layout.Set(key::axes,axes);
        auto row=Object::New(env);
        row.Set(key::grid,layout);
        row.Set(key::backend,air.backend);
        row.Set(key::device,air.device);
        row.Set(key::transportSteps,double(air.transportSteps));
        row.Set(key::submissions,double(air.submissions));
        row.Set(key::gpuSeconds,air.gpuSeconds);
        row.Set(key::adaptive,air.adaptive);
        row.Set(key::leafCells,double(air.leafCells));
        row.Set(key::coarseCells,double(air.coarseCells));
        row.Set(key::remeshes,double(air.remeshes));
        row.Set(key::cellUpdates,double(air.cellUpdates));
        row.Set(key::uniformUpdates,double(air.uniformUpdates));
        row.Set(key::controllerSeconds,double(air.controllerSeconds));
        row.Set(key::transportSeconds,double(air.transportSeconds));
        row.Set(key::bodySeconds,double(air.bodySeconds));
        row.Set(key::rigidSteps,double(air.rigidSteps));
        row.Set(key::chamberSteps,double(air.chamberSteps));
        row.Set(key::contactSteps,double(air.contactSteps));
        row.Set(key::ambient,air.ambient);
        row.Set(key::outletPressure,air.outletPressure);
        row.Set(key::peakPressure,air.peakPressure);
        row.Set(key::portMass,air.portMass);
        row.Set(key::boundaryMass,air.boundaryMass);
        row.Set(key::mass,air.mass);
        row.Set(key::initialMass,air.initialMass);
        row.Set(key::peakSpeed,air.peakSpeed);
        row.Set(key::active,air.active);
        // A full snapshot owns its buffer, so the next native step cannot
        // invalidate it. Compact agent samples skip the allocation entirely.
        if (includeField)
            row.Set(key::field,coordinates(env,air.field.data(),air.field.size()));
        return row;
    }
    Napi::Value step(const CallbackInfo& info) {
        const bool includeField=withField(info[1]);
        system.step(scalar(info[0]));
        return snapshot(info.Env(),includeField);
    }
    Napi::Value state(const CallbackInfo& info) {
        return snapshot(info.Env(),withField(info[0]));
    }
    Napi::Value snapshot(Napi::Env env, bool includeField) {
        const auto& s=system.state();
        auto result=Object::New(env);
        auto bodies=Array::New(env,s.bodies.size());
        auto joints=Array::New(env,s.joints.size());
        auto coils=Array::New(env,s.coils.size());
        auto contacts=Array::New(env,s.contacts.size());
        for (unsigned i=0;i<s.bodies.size();++i) {
            const auto& body=s.bodies[i];
            auto row=Object::New(env);
            auto q=Array::New(env,4);
            q.Set(0u,body.rotation.w); q.Set(1u,body.rotation.x);
            q.Set(2u,body.rotation.y); q.Set(3u,body.rotation.z);
            row.Set(key::rotation,q);
            row.Set(key::translation,triple(env,body.translation));
            row.Set(key::velocity,triple(env,body.velocity));
            row.Set(key::omega,triple(env,body.angularVelocity));
            bodies.Set(i,row);
        }
        for (unsigned i=0;i<s.joints.size();++i) {
            const auto& joint=s.joints[i];
            auto row=Object::New(env);
            row.Set(key::position,joint.position);
            row.Set(key::speed,joint.speed);
            row.Set(key::spring,joint.springForce);
            row.Set(key::springTorque,joint.springTorque);
            row.Set(key::stress,joint.stress);
            row.Set(key::peakStress,joint.peakStress);
            row.Set(key::pressure,joint.pressure);
            row.Set(key::temperature,joint.temperature);
            row.Set(key::volume,joint.volume);
            row.Set(key::gasForce,joint.gasForce);
            row.Set(key::heatAdded,joint.heatAdded);
            joints.Set(i,row);
        }
        for (unsigned i=0;i<s.coils.size();++i) {
            const auto& spring=s.coils[i];
            auto row=Object::New(env);
            row.Set(key::span,spring.span);
            row.Set(key::compression,spring.compression);
            row.Set(key::force,spring.force);
            row.Set(key::stress,spring.stress);
            row.Set(key::peakStress,spring.peakStress);
            row.Set(key::bound,spring.bound);
            coils.Set(i,row);
        }
        for (unsigned i=0;i<s.contacts.size();++i) {
            const auto& c=s.contacts[i];
            auto row=Object::New(env);
            row.Set(key::a,c.a); row.Set(key::b,c.b);
            row.Set(key::childA,double(c.childA)); row.Set(key::childB,double(c.childB));
            row.Set(key::point,triple(env,c.point)); row.Set(key::normal,triple(env,c.normal));
            row.Set(key::depth,c.depth);
            contacts.Set(i,row);
        }
        result.Set(key::bodies,bodies);
        result.Set(key::joints,joints);
        result.Set(key::coils,coils);
        result.Set(key::contacts,contacts);
        if (s.quickExhaust) {
            const auto& valve=*s.quickExhaust;
            auto row=Object::New(env);
            row.Set(key::supplying,valve.supplying);
            row.Set(key::inletFlow,valve.inletFlow);
            row.Set(key::ventFlow,valve.ventFlow);
            row.Set(key::transferFlow,valve.transferFlow);
            row.Set(key::exhaustFlow,valve.exhaustFlow);
            row.Set(key::lipGap,valve.lipGap);
            row.Set(key::pilotMass,valve.pilotMass);
            row.Set(key::cylinderMass,valve.cylinderMass);
            row.Set(key::peakVentFlow,valve.peakVentFlow);
            row.Set(key::peakExhaustFlow,valve.peakExhaustFlow);
            result.Set(key::quickExhaust,row);
        }
        if (s.air) result.Set(key::air,airSample(env,*s.air,includeField));
        return result;
    }
public:
    explicit Mechanism(const CallbackInfo& info) : ObjectWrap<Mechanism>(info),
        system(load(info),cad::mechanism::readConfig(vectorOf(info[1]))) {}
    static Function create(Napi::Env env) {
        return DefineClass(env,key::mechanism,{
            InstanceMethod(key::properties,&Mechanism::coilProperties),
            InstanceMethod(key::setSupply,&Mechanism::setSupply),
            InstanceMethod(key::setSupplyPressure,&Mechanism::setSupplyPressure),
            InstanceMethod(key::grab,&Mechanism::grab), InstanceMethod(key::drag,&Mechanism::drag),
            InstanceMethod(key::release,&Mechanism::release), InstanceMethod(key::reset,&Mechanism::reset),
            InstanceMethod(key::step,&Mechanism::step), InstanceMethod(key::state,&Mechanism::state),
        });
    }
};

Value optimize(const CallbackInfo& info) {
    const auto objective = info[4].As<Function>();
    const cad::opt::OptimizationSpec search{
        vectorOf(info[0]),vectorOf(info[1]),vectorOf(info[2]),
        [&](const std::vector<double>& point) {
            HandleScope scope(info.Env());
            return scalar(objective.Call({numbers(info.Env(),point)}));
        }
    };
    return numbers(info.Env(),cad::opt::optimizeNelderMead(search,indexOf(info[3])));
}
class WaveVolume : public ObjectWrap<WaveVolume> {
    std::unique_ptr<cad::wave::WaveVolume> cpu;
#if defined(__APPLE__) && !defined(FORGE_PORTABLE_CPU)
    std::unique_ptr<cad::wave::MetalVolume> gpu;
#endif
    template<class Operation> decltype(auto) withSolver(Operation op) {
#if defined(__APPLE__) && !defined(FORGE_PORTABLE_CPU)
        if (gpu) return op(*gpu);
#endif
        return op(*cpu);
    }
    static bool flag(Napi::Value value) {
        if (!value.IsBoolean()) throw std::invalid_argument(invalidWaveOptions);
        return value.As<Boolean>().Value();
    }
public:
    explicit WaveVolume(const CallbackInfo& info):ObjectWrap<WaveVolume>(info) {
        const unsigned nx=indexOf(info[0]);
        const bool reactive=flag(info[1]), corrugated=flag(info[2]);
        cad::wave::BeamSpec beam;
        if (!info[4].IsUndefined()) {
            beam=cad::wave::BeamSpec::read(doubles(info[4]));
            if (!beam) throw std::invalid_argument(cad::wave::BeamSpec::invalid);
        }
        if (!info[3].IsUndefined() && !info[3].IsString()) throw std::invalid_argument(invalidBackend);
        const std::string mode=info[3].IsUndefined() ? autoBackend : info[3].As<String>().Utf8Value();
        if (mode!=autoBackend && mode!=cad::air::metalBackend && mode!=cad::air::cpuBackend)
            throw std::invalid_argument(invalidBackend);
#if defined(__APPLE__) && !defined(FORGE_PORTABLE_CPU)
        if (mode!=cad::air::cpuBackend && cad::wave::MetalVolume::available()) {
            gpu=std::make_unique<cad::wave::MetalVolume>(nx,reactive,corrugated,beam);
            return;
        }
#endif
        if (mode==cad::air::metalBackend) throw std::runtime_error(noWaveDevice);
        cpu=std::make_unique<cad::wave::WaveVolume>(nx,reactive,corrugated,beam);
    }
    Napi::Value backend(const CallbackInfo& info) {
        return String::New(info.Env(),cpu ? cad::air::cpuBackend : cad::air::metalBackend);
    }
    Napi::Value lastGpuMs(const CallbackInfo& info) {
        double elapsed=0;
#if defined(__APPLE__) && !defined(FORGE_PORTABLE_CPU)
        if (gpu) elapsed=gpu->lastGpuMs();
#endif
        return Number::New(info.Env(),elapsed);
    }
    void step(const CallbackInfo&) { withSolver([](auto& gas){ gas.step(); }); }
    Napi::Value beamState(const CallbackInfo& info) {
        return withSolver([&](auto& gas){ return numbers(info.Env(),gas.beamState().values()); });
    }
    Napi::Value fields(const CallbackInfo& info) {
        return withSolver([&](auto& gas) {
            auto result=Float32Array::New(info.Env(),gas.fieldSize());
            gas.fields({result.Data(),result.ElementLength()});
            return result;
        });
    }
    Napi::Value checkpoint(const CallbackInfo& info) {
        return withSolver([&](auto& gas) {
            auto result=Float64Array::New(info.Env(),gas.checkpointSize());
            gas.checkpoint({result.Data(),result.ElementLength()});
            return result;
        });
    }
    Napi::Value snapshot(const CallbackInfo& info) {
#if defined(__APPLE__) && !defined(FORGE_PORTABLE_CPU)
        if (gpu) {
            auto result=Float32Array::New(info.Env(),gpu->checkpointSize());
            gpu->checkpoint({result.Data(),result.ElementLength()});
            return result;
        }
#endif
        return checkpoint(info);
    }
    void restore(const CallbackInfo& info) {
#if defined(__APPLE__) && !defined(FORGE_PORTABLE_CPU)
        if (gpu && info[0].IsTypedArray() && info[0].As<TypedArray>().TypedArrayType()==napi_float32_array) {
            const auto saved=info[0].As<Float32Array>();
            gpu->restore({saved.Data(),saved.ElementLength()});
            return;
        }
#endif
        const auto saved=doubles(info[0]);
        withSolver([&](auto& gas){ gas.restore(saved); });
    }
    static Function create(Napi::Env env) {
        return DefineClass(env,key::waveVolume,{InstanceMethod(key::step,&WaveVolume::step),
            InstanceMethod(key::beamState,&WaveVolume::beamState),
            InstanceMethod(key::snapshot,&WaveVolume::snapshot),InstanceMethod(key::backend,&WaveVolume::backend),
            InstanceMethod(key::lastGpuMs,&WaveVolume::lastGpuMs),
            InstanceMethod(key::fields,&WaveVolume::fields),InstanceMethod(key::checkpoint,&WaveVolume::checkpoint),
            InstanceMethod(key::restore,&WaveVolume::restore)});
    }
};

Value waveBenchmark(const CallbackInfo& info) {
    if (!info[1].IsBoolean()) throw std::invalid_argument(invalidWave);
    auto env=info.Env();
    const auto solution=cad::wave::solve(indexOf(info[0]),info[1].As<Boolean>().Value());
    auto result=Object::New(env);
    result.Set(key::xMin,cad::wave::xMin);
    result.Set(key::xMax,cad::wave::xMax);
    const auto budget=[&](cad::wave::Budget b) {
        auto values=Object::New(env);
        values.Set(key::initial,b.initial);
        values.Set(key::finalValue,b.final);
        values.Set(key::inflow,b.netInflow);
        return values;
    };
    result.Set(key::mass,budget(solution.mass));
    result.Set(key::energy,budget(solution.energy));
    auto frames=Array::New(env,solution.frames.size());
    unsigned i=0;
    for (const auto& frame:solution.frames) {
        HandleScope scope(env);
        auto sample=Object::New(env);
        sample.Set(key::time,frame.time);
        sample.Set(key::front,frame.front);
        sample.Set(key::pressure,numbers(env,frame.pressure));
        sample.Set(key::reacted,numbers(env,frame.reacted));
        frames.Set(i++,sample);
    }
    result.Set(key::frames,frames);
    return result;
}
Object init(Env env, Object exports) {
#if defined(__APPLE__) && !defined(FORGE_PORTABLE_CPU)
    exports.Set("builtWithMetal",true);
#else
    exports.Set("builtWithMetal",false);
#endif
    exports.Set(key::exhaust,Exhaust::create(env));
    exports.Set(key::manifold,Manifold::create(env));
    exports.Set(key::scene,Scene::create(env));
    exports.Set(key::mechanism,Mechanism::create(env));
    exports.Set(key::optimize,Function::New(env,optimize));
    exports.Set(key::wave,Function::New(env,waveBenchmark));
    exports.Set(key::waveVolume,WaveVolume::create(env));
    return exports;
}
}
NODE_API_MODULE(cad,init)
