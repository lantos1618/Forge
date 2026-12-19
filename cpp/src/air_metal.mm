#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <simd/simd.h>

#include "air_step.hpp"
#include "air_lod.hpp"
#include <cstdlib>
#include <string_view>

namespace cad::air {
namespace {
constexpr auto kernelSource=
#include "air_kernels.inc"
#include "metal_valve.inc"
#include "coupled_kernels.inc"
;
constexpr auto shaderFailure="Metal air kernel failed";
constexpr auto allocationFailure="Could not allocate Metal air buffers";
constexpr auto submitFailure="Metal air command failed";
constexpr auto kernelName="transport", adaptiveName="adaptiveTransport", controllerName="couple", bodyName="integrateBodies";
constexpr auto invalidBatch="Coupled Metal step left the positive gas domain";
constexpr unsigned commandLimit=128;
constexpr int exterior=-1,firstWall=-2;
constexpr unsigned maxBatch=6,groupSize=128;
constexpr double predictionSafety=0.98;
enum Buffer : unsigned { Before, After, Neighbors, Velocities, Loads, Statistics, Parameters,
                         PortCells, BatchSettings, Finish, DensityTail, LeafMap, LeafGrid, NextTail };

// Mirrors the shader layout. The reference Valve remains in double precision.
struct Gas {
    simd_float4 q;
    float energy, p, sound, inv;
};
struct Links {
    int neighbor[6];
    unsigned fluid, inlet;
};
struct Reduction {
    simd_float4 peak;
    simd_float2 transverse;
};
struct Step {
    Gas ambient;
    float ambientEnergy, gamma, ratio, wallFloor;
    float mass, momentum, energy;
    unsigned count;
    float wallTime, lowMachSpeed, velocityCorrection;
};
struct Run {
    Step step;
    ValveState valve;
    Slide slides[2];
    float remaining, peakVent, peakExhaust, outlet, peakOutlet, speed, wave;
    float inlet, vent, transfer, exhaust, escaped;
    unsigned rigid, chambers, passes, active, pending, failed;
};
struct Coupling {
    ValveParams valve;
    float pitch, area, volume, wallSpeed, dt, cfl, minStep;
    float pressureTolerance, velocityTolerance, ambientSound, fraction, gasConstant;
    unsigned particles, ports, partials, walls, steps, supplying, bodies;
};
struct WallFace {
    simd_float4 centre;
    unsigned body,axis,pad0,pad1;
};
static_assert(sizeof(Reduction)==32);
static_assert(sizeof(Gas)==32 && sizeof(Links)==32 && sizeof(Step)==80);
static_assert(sizeof(RigidBody)==128 && sizeof(Slide)==64 && sizeof(WallFace)==32);
static_assert(sizeof(Run)==368 && sizeof(Coupling)==160);


// Stage boundaries are opt-in. Ending an encoder changes command latency, so
// these samples are for attribution only. Benchmark wall time without them.
class StageTimer {
    static constexpr auto enable="FORGE_AIR_PROFILE";
    static constexpr auto unavailable="Metal stage timestamps unavailable";
    static constexpr unsigned pair=2, stagesPerSlot=2, finalStages=2;
    static constexpr double nanos=1.e-9;
    id<MTLCounterSampleBuffer> samples=nil;
    unsigned count{};
public:
    explicit StageTimer(id<MTLDevice> device) {
        const char* flag=std::getenv(enable);
        if (!flag || std::string_view(flag)!="1") return;
        if (@available(macOS 11.0,*)) {
            if ([device supportsCounterSampling:MTLCounterSamplingPointAtStageBoundary]) {
                for (id<MTLCounterSet> set in device.counterSets) {
                    if (![set.name isEqual:MTLCommonCounterSetTimestamp]) continue;
                    auto descriptor=[MTLCounterSampleBufferDescriptor new];
                    descriptor.counterSet=set;
                    descriptor.storageMode=MTLStorageModeShared;
                    descriptor.sampleCount=pair*(commandLimit*stagesPerSlot+finalStages);
                    samples=[device newCounterSampleBufferWithDescriptor:descriptor error:nil];
                    break;
                }
            }
        }
        if (!samples) throw std::runtime_error(unavailable);
    }
    bool enabled() const { return samples!=nil; }
    id<MTLComputeCommandEncoder> start(id<MTLCommandBuffer> command) {
        if (@available(macOS 11.0,*)) {
            if (samples) {
                auto pass=[MTLComputePassDescriptor new];
                auto point=pass.sampleBufferAttachments[0];
                point.sampleBuffer=samples;
                point.startOfEncoderSampleIndex=count++;
                point.endOfEncoderSampleIndex=count++;
                return [command computeCommandEncoderWithDescriptor:pass];
            }
        }
        return [command computeCommandEncoder];
    }
    void collect(State& state) {
        if (!samples) return;
        auto data=[samples resolveCounterRange:NSMakeRange(0,count)];
        const auto* results=static_cast<const MTLCounterResultTimestamp*>(data.bytes);
        if (data.length<count*sizeof(*results)) throw std::runtime_error(unavailable);
        for (unsigned i=0;i<count;i+=pair) {
            const auto a=results[i].timestamp, b=results[i+1].timestamp;
            if (b<a || b==MTLCounterErrorValue) throw std::runtime_error(unavailable);
            auto& total=i+pair==count ? state.bodySeconds :
                ((i/pair)%stagesPerSlot ? state.transportSeconds : state.controllerSeconds);
            total+=double(b-a)*nanos;
        }
        count=0;
    }
};

struct Pipeline {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    id<MTLComputePipelineState> kernel=nil, adaptive=nil, controller=nil, body=nil;

    Pipeline() {
        if (!device) return;
        if (![device supportsFamily:MTLGPUFamilyApple4] && ![device supportsFamily:MTLGPUFamilyMac2]) return;
        auto options=[MTLCompileOptions new];
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 150000
        if (@available(macOS 15.0,*)) options.mathMode=MTLMathModeSafe;
#if __MAC_OS_X_VERSION_MIN_REQUIRED < 150000
        else options.fastMathEnabled=NO;
#endif
#else
        options.fastMathEnabled=NO;
#endif
        NSError *error=nil;
        auto library=[device newLibraryWithSource:@(kernelSource) options:options error:&error];
        const auto compile=[&](const char *name) {
            auto function=[library newFunctionWithName:@(name)];
            auto state=function ? [device newComputePipelineStateWithFunction:function error:&error] : nil;
            if (!state) throw std::runtime_error(error ? error.localizedDescription.UTF8String : shaderFailure);
            return state;
        };
        kernel=compile(kernelName);
        adaptive=compile(adaptiveName);
        controller=compile(controllerName);
        body=compile(bodyName);
        if (groupSize>kernel.maxTotalThreadsPerThreadgroup || groupSize%kernel.threadExecutionWidth ||
            groupSize>adaptive.maxTotalThreadsPerThreadgroup ||
            adaptive.threadExecutionWidth!=kernel.threadExecutionWidth) kernel=nil;
    }
};

template<class T>
struct Storage {
    id<MTLBuffer> buffer=nil;
    T *ptr=nullptr;
    void reserve(id<MTLDevice> device,std::size_t count) {
        const auto size=sizeof(T)*std::max<std::size_t>(1,count);
        if (buffer.length>=size) return;
        buffer=[device newBufferWithLength:size options:MTLResourceStorageModeShared];
        if (!buffer) throw std::runtime_error(allocationFailure);
        ptr=static_cast<T*>(buffer.contents);
    }
};

struct Pass {
    double dt;
    qev::Flux flux;
};

bool sameSource(const qev::Flux& a,const qev::Flux& b) {
    return a.mass==b.mass && a.momentum==b.momentum && a.energy==b.energy;
}
} // namespace

class Metal final : public Accelerator {
    const Pipeline& pipeline;
    StageTimer timer;
    id<MTLCommandQueue> queue;
    Storage<Links> links;
    AirLod lod;
    Storage<simd_uint2> leaves;
    Storage<float> velocities;
    Storage<Run> run;
    Storage<Coupling> settings;
    Storage<WallFace> faces;
    Storage<unsigned> ports;
    Storage<RigidBody> bodies;
    // Keep the entire candidate prefix so a changed port or a steeper
    // wave never forces us to accept a stale source or an unstable step.
    struct Frame {
        Storage<Gas> gas;
        Storage<float> loads, tail;
        Storage<Reduction> stats;
    };
    std::array<Frame,maxBatch+1> frames;
    void publish(unsigned index) {
        std::swap(frames.front().gas,frames[index].gas);
        std::swap(frames.front().tail,frames[index].tail);
    }
    unsigned groups,partials;
    Step params{};

    static Gas pack(const Domain& d,const Domain::Gas& q,const Domain::Primitive& p) {
        return {{float(q.momentum.x),float(q.momentum.y),float(q.momentum.z),float(q.density)},
                float(q.energy-d.atmosphere.energy),float(p.pressure),float(p.sound),float(1/q.density)};
    }
    static void readCell(Domain& d,unsigned i,const Gas& g) {
        auto& q=d.gas[i];
        q={g.q.w,{g.q.x,g.q.y,g.q.z},d.atmosphere.energy+g.energy};
        d.primitive[i]={q.momentum/q.density,g.p,g.sound};
    }

public:
    Metal(const Pipeline& p,Domain& d):pipeline(p),timer(p.device),queue([p.device newCommandQueue]) {
        if (!queue) throw std::runtime_error(allocationFailure);
        groups=(d.count+groupSize-1)/groupSize;
        partials=groups*groupSize/p.kernel.threadExecutionWidth;
        params.ambient=pack(d,d.atmosphere,d.unpack(d.atmosphere));
        params.ambientEnergy=d.atmosphere.energy;
        params.gamma=d.gamma;
        params.wallFloor=Domain::minWallRatio;
        params.lowMachSpeed=Domain::lowMachLimit*params.ambient.sound;
        params.count=d.count;
        links.reserve(p.device,d.count);
        for (auto& f:frames) {
            f.gas.reserve(p.device,d.count);
            f.tail.reserve(p.device,d.count);
            f.stats.reserve(p.device,partials);
        }
        d.state.backend=metalBackend;
        d.state.device=p.device.name.UTF8String;
    }

    void upload(const Domain& d) override {
        lod.dirty();
        velocities.reserve(pipeline.device,d.walls.size());
        faces.reserve(pipeline.device,d.walls.size());
        ports.reserve(pipeline.device,d.ports.size());
        std::copy(d.ports.begin(),d.ports.end(),ports.ptr);
        for (auto& f:frames) f.loads.reserve(pipeline.device,d.walls.size());
        auto grid=links.ptr;
        std::fill_n(grid,d.count,Links{});
        for (auto i:d.cells) {
            grid[i].fluid=1;
            frames.front().gas.ptr[i]=pack(d,d.gas[i],d.primitive[i]);
            frames.front().tail.ptr[i]=float(d.gas[i].density-frames.front().gas.ptr[i].q.w);
        }
        for (auto i:d.ports) grid[i].inlet=1;
        for (unsigned a=0;a<Domain::dimensions;++a) {
            for (auto i:d.faces[a]) {
                const auto j=i+d.stride[a];
                grid[i].neighbor[2*a+1]=int(j);
                grid[j].neighbor[2*a]=int(i);
            }
            for (const auto& f:d.outside[a]) grid[f.cell].neighbor[2*a+(f.sign>0)]=exterior;
        }
        for (unsigned j=0;j<d.walls.size();++j) {
            const auto& w=d.walls[j];
            grid[w.cell].neighbor[2*w.axis+(w.sign>0)]=firstWall-int(j);
            const float pitch=d.grid.spacing;
            const auto i=w.cell;
            faces.ptr[j]={{pitch*(i%d.grid.width),pitch*((i%d.plane)/d.grid.width),pitch*(i/d.plane),0},
                          unsigned(w.id),w.axis,0,0};
        }
    }

    void download(Domain& d) const override {
        if (!d.state.transportSteps) return;
        for (auto i:d.cells) {
            readCell(d,i,frames.front().gas.ptr[i]);
            d.gas[i].density+=frames.front().tail.ptr[i];
        }
    }

    double exteriorPressurePa(const Domain& d) const override {
        // The last accepted dispatch already completed. Read only the
        // open faces from its shared buffer, including adaptive leaf copies.
        const auto* field=frames.front().gas.ptr;
        return d.exteriorPressurePa([&](unsigned i) { return field[i].p; });
    }

private:
    Step parameters(const Domain& d,const Pass& pass) const {
        auto s=params;
        s.ratio=pass.dt/d.grid.spacing;
        s.velocityCorrection=d.velocityCorrection();
        const auto& src=pass.flux;
        if (!src.mass && !src.energy) return s;
        if (d.ports.empty()) throw std::runtime_error(Domain::invalidMask);
        if (src.mass>=0) {
            const double inverse=1/(d.ports.size()*d.volume);
            s.mass=src.mass*inverse;
            s.momentum=src.momentum*inverse;
            s.energy=src.energy*inverse;
        } else {
            double density=0,energy=0;
            for (auto i:d.ports) {
                density+=d.gas[i].density;
                energy+=d.gas[i].energy;
            }
            s.mass=src.mass/(d.volume*density);
            s.energy=src.energy/(d.volume*energy);
        }
        return s;
    }

    void submit(Domain& d,const Pass *passes,unsigned count) {
        @autoreleasepool {
            auto command=[queue commandBuffer];
            auto encoder=[command computeCommandEncoder];
            if (!encoder) throw std::runtime_error(submitFailure);
            [encoder setComputePipelineState:pipeline.kernel];
            [encoder setBuffer:links.buffer offset:0 atIndex:Neighbors];
            [encoder setBuffer:velocities.buffer offset:0 atIndex:Velocities];
            for (unsigned k=0;k<count;++k) {
                auto& next=frames[k+1];
                const Step s=parameters(d,passes[k]);
                [encoder setBuffer:frames[k].gas.buffer offset:0 atIndex:Before];
                [encoder setBuffer:next.gas.buffer offset:0 atIndex:After];
                [encoder setBuffer:frames[k].tail.buffer offset:0 atIndex:DensityTail];
                [encoder setBuffer:next.tail.buffer offset:0 atIndex:NextTail];
                [encoder setBuffer:next.loads.buffer offset:0 atIndex:Loads];
                [encoder setBuffer:next.stats.buffer offset:0 atIndex:Statistics];
                [encoder setBytes:&s length:sizeof(s) atIndex:Parameters];
                [encoder dispatchThreadgroups:MTLSizeMake(groups,1,1)
                        threadsPerThreadgroup:MTLSizeMake(groupSize,1,1)];
            }
            complete(d,encoder,command);
        }
    }

    static void complete(Domain& d,id<MTLComputeCommandEncoder> encoder,id<MTLCommandBuffer> command) {
        [encoder endEncoding];
        [command commit];
        [command waitUntilCompleted];
        if (command.status!=MTLCommandBufferStatusCompleted)
            throw std::runtime_error(command.error ? command.error.localizedDescription.UTF8String : submitFailure);
        d.state.gpuSeconds+=command.GPUEndTime-command.GPUStartTime;
        ++d.state.submissions;
    }

    bool accept(Domain& d,const Frame& frame,const Pass& pass) const {
        double exchange=0;
        simd_float4 peak{};
        for (unsigned i=0;i<partials;++i) {
            auto v=frame.stats.ptr[i].peak;
            v.x=std::max(v.x,simd_reduce_max(frame.stats.ptr[i].transverse));
            peak=simd_max(peak,v);
            exchange+=v.w;
        }
        if (!std::isfinite(peak.x) || !std::isfinite(exchange)) return false;
        for (unsigned j=0;j<d.walls.size();++j)
            d.walls[j].impulse+=frame.loads.ptr[j]*d.area*pass.dt;
        for (auto i:d.ports) readCell(d,i,frame.gas.ptr[i]);
        d.speedBound=std::max(double(peak.x),d.unpack(d.atmosphere).sound);
        auto& state=d.state;
        state.peakSpeed=std::sqrt(double(peak.y));
        state.active=peak.z>Domain::pressureTolerance || state.peakSpeed>Domain::velocityTolerance;
        state.outletPressure=d.port().pressure;
        state.peakPressure=std::max(state.peakPressure,state.outletPressure);
        state.boundaryMass+=exchange*d.area*pass.dt;
        state.portMass+=pass.flux.mass;
        ++state.transportSteps;
        state.cellUpdates+=d.cells.size();
        state.uniformUpdates+=d.cells.size();
        return true;
    }

    // Each dispatch pair consumes the previous port state and writes one
    // conservative acoustic step. Only the last pass of a contact interval
    // needs to send body velocities back to Jolt.
    void submitBatch(Domain& d,unsigned slots) {
        @autoreleasepool {
            auto command=[queue commandBuffer];
            auto encoder=timer.start(command);
            if (!encoder) throw std::runtime_error(submitFailure);
            const auto lanes=pipeline.controller.threadExecutionWidth;
            auto& stats=frames[0].stats;
            auto& loads=frames[0].loads;
            // Keep the controller and transport bindings identical. Only the
            // ping-pong buffers change between successive acoustic passes.
            const simd_uint3 grid{unsigned(d.state.coarseCells),d.grid.width,d.plane};
            const auto transport=d.state.adaptive ? pipeline.adaptive : pipeline.kernel;
            const auto bind=[&] {
                if (d.state.adaptive) {
                    [encoder setBuffer:leaves.buffer offset:0 atIndex:LeafMap];
                    [encoder setBytes:&grid length:sizeof(grid) atIndex:LeafGrid];
                }
                [encoder setBuffer:links.buffer offset:0 atIndex:Neighbors];
                [encoder setBuffer:velocities.buffer offset:0 atIndex:Velocities];
                [encoder setBuffer:loads.buffer offset:0 atIndex:Loads];
                [encoder setBuffer:stats.buffer offset:0 atIndex:Statistics];
                [encoder setBuffer:run.buffer offset:0 atIndex:Parameters];
                [encoder setBuffer:ports.buffer offset:0 atIndex:PortCells];
                [encoder setBuffer:settings.buffer offset:0 atIndex:BatchSettings];
            };
            const auto newStage=[&] {
                [encoder endEncoding];
                encoder=timer.start(command);
                if (!encoder) throw std::runtime_error(submitFailure);
            };
            bind();
            for (unsigned k=0;k<=slots;++k) {
                const unsigned last=k==slots;
                if (k && timer.enabled()) { newStage(); bind(); }
                [encoder setComputePipelineState:pipeline.controller];
                [encoder setBuffer:frames[k%2].gas.buffer offset:0 atIndex:Before];
                if (!k || last || timer.enabled()) [encoder setBytes:&last length:sizeof(last) atIndex:Finish];
                [encoder dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(lanes,1,1)];
                if (last) break;
                if (timer.enabled()) {
                    newStage(); bind();
                    [encoder setBuffer:frames[k%2].gas.buffer offset:0 atIndex:Before];
                }
                [encoder setComputePipelineState:transport];
                [encoder setBuffer:frames[1-k%2].gas.buffer offset:0 atIndex:After];
                [encoder setBuffer:frames[k%2].tail.buffer offset:0 atIndex:DensityTail];
                [encoder setBuffer:frames[1-k%2].tail.buffer offset:0 atIndex:NextTail];
                [encoder dispatchThreadgroups:MTLSizeMake(groups,1,1) threadsPerThreadgroup:MTLSizeMake(groupSize,1,1)];
            }
            if (timer.enabled()) newStage();
            [encoder setComputePipelineState:pipeline.body];
            [encoder setBuffer:bodies.buffer offset:0 atIndex:0];
            [encoder setBuffer:faces.buffer offset:0 atIndex:1];
            [encoder setBuffer:loads.buffer offset:0 atIndex:2];
            [encoder setBuffer:settings.buffer offset:0 atIndex:3];
            [encoder setBuffer:run.buffer offset:0 atIndex:4];
            [encoder dispatchThreadgroups:MTLSizeMake(settings.ptr->bodies,1,1)
                    threadsPerThreadgroup:MTLSizeMake(pipeline.body.threadExecutionWidth,1,1)];
            complete(d,encoder,command);
            timer.collect(d.state);
        }
    }

public:
    void integrate(Domain& d,Batch& batch) override {
        unsigned particles=d.count;
        if (d.state.adaptive) {
            leaves.reserve(pipeline.device,d.count);
            lod.update(d.state,d.cells,links.ptr,frames.front().gas.ptr,frames.front().tail.ptr,
                       leaves.ptr,params.gamma,d.speedBound);
            particles=unsigned(d.state.leafCells);
            groups=std::max(1u,(particles+groupSize-1)/groupSize);
            partials=groups*groupSize/pipeline.adaptive.threadExecutionWidth;
        }
        run.reserve(pipeline.device,1);
        settings.reserve(pipeline.device,1);
        bodies.reserve(pipeline.device,batch.bodies.size());
        std::copy(batch.bodies.begin(),batch.bodies.end(),bodies.ptr);
        for (unsigned i=0;i<d.walls.size();++i) velocities.ptr[i]=d.walls[i].velocity;
        std::fill_n(frames[0].loads.ptr,d.walls.size(),0.f);
        *settings.ptr={batch.params,float(d.grid.spacing),float(d.area),float(d.volume),
            float(d.wallSpeed),batch.dt,float(Domain::cfl/Domain::dimensions),float(Domain::minStep),
            float(Domain::pressureTolerance),float(Domain::velocityTolerance),params.ambient.sound,
            float(d.port().fraction),float(Domain::airR),particles,unsigned(d.ports.size()),partials,
            unsigned(d.walls.size()),batch.steps,unsigned(batch.supplying),unsigned(batch.bodies.size())};
        auto& r=*run.ptr;
        r={};
        r.step=params;
        r.valve=batch.valve;
        std::copy_n(batch.slides,2,r.slides);
        r.outlet=d.state.outletPressure;
        r.peakOutlet=d.state.peakPressure;
        r.speed=d.state.peakSpeed;
        r.wave=d.speedBound;
        r.active=d.state.active;
        // This estimate only sizes the command buffer. The GPU checks the
        // instantaneous wave speed every pass and requests more work if needed.
        do {
            const unsigned previous=r.passes;
            // Include the low-Mach CFL on the first submission too. Otherwise
            // every slow moving wall would need an extra command buffer.
            const double cflStep=!r.passes ? d.stableStep()
                                           : settings.ptr->cfl*d.grid.spacing/(r.wave+d.wallSpeed);
            const auto stepsLeft=batch.steps-r.rigid;
            const double predicted=stepsLeft*std::ceil(batch.dt/cflStep)+std::ceil(r.remaining/cflStep);
            const bool quiet=!r.active && d.wallSpeed<Domain::velocityTolerance && batch.supplying && !r.passes;
            const auto slots=quiet ? 1u : unsigned(std::clamp(predicted,1.,double(commandLimit)));
            submitBatch(d,slots);
            if (r.failed || (r.passes==previous && (r.rigid!=batch.steps || r.remaining>0)))
                throw std::runtime_error(invalidBatch);
            if ((r.passes-previous)%2) publish(1);
        } while (r.rigid<batch.steps || r.remaining>0);

        auto& state=d.state;
        d.speedBound=r.wave;
        state.active=r.active;
        state.peakSpeed=r.speed;
        if (r.passes) for (auto i:d.ports) readCell(d,i,frames.front().gas.ptr[i]);
        state.outletPressure=d.port().pressure;
        state.peakPressure=std::max(state.peakPressure,double(r.peakOutlet));
        state.portMass+=r.exhaust;
        state.boundaryMass+=r.escaped;
        state.transportSteps+=r.passes;
        state.cellUpdates+=state.leafCells*r.passes;
        state.uniformUpdates+=d.cells.size()*r.passes;
        state.chamberSteps+=r.chambers;
        state.rigidSteps+=r.rigid;
        std::copy_n(bodies.ptr,batch.bodies.size(),batch.bodies.begin());
        std::copy_n(r.slides,2,batch.slides);
        batch.valve=r.valve;
        batch.inlet=r.inlet;
        batch.vent=r.vent;
        batch.transfer=r.transfer;
        batch.exhaust=r.exhaust;
        batch.peakExhaust=r.peakExhaust;
        batch.peakVent=r.peakVent;
    }

    void advance(Domain& d,qev::Valve& valve,Interval& step) override {
        // Grabbing a body switches to the host contact path. Its speculative
        // passes address the entire lattice and can split every coarse cell.
        if (d.state.adaptive) {
            lod.dirty();
            groups=(d.count+groupSize-1)/groupSize;
            partials=groups*groupSize/pipeline.kernel.threadExecutionWidth;
            d.state.leafCells=d.cells.size();
            d.state.coarseCells=0;
        }
        for (unsigned j=0;j<d.walls.size();++j) velocities.ptr[j]=d.walls[j].velocity;
        bool batch=true;
        double limit=step.duration;
        while (step.remaining()>0) {
            const double dt=std::min({step.remaining(),d.stableStep(),limit});
            const auto port=d.port();
            auto candidate=valve;
            auto next=step;
            next.tick(candidate,port,dt);
            if (!d.needsTransport(candidate.flux)) {
                step=next;
                valve=candidate;
                continue;
            }
            Pass passes[maxBatch]={{dt,candidate.flux}};
            unsigned n=1;
            // Choked forward discharge is independent of downstream pressure.
            // Predict a short batch. Never predict reverse flow, whose source
            // distribution needs the actual inlet cell masses and energies.
            // A corrected pass needs the actual gas speed from the previous
            // pass. Only speculate while the unmodified flux still applies.
            if (batch && !d.velocityCorrection() && candidate.flux.mass>=0 && next.remaining()>0) {
                auto trial=candidate;
                auto clock=next;
                while (n<maxBatch && clock.remaining()>0) {
                    const auto h=std::min(clock.remaining(),dt*predictionSafety);
                    clock.tick(trial,port,h);
                    if (trial.flux.mass<0) break;
                    passes[n++]={h,trial.flux};
                }
            }
            submit(d,passes,n);
            // Validate before publishing either half of the coupled step.
            // A large wall-work or withdrawal term can require a shorter
            // interval than the wave-speed bound alone would predict.
            if (!accept(d,frames[1],passes[0])) {
                limit=dt/2;
                if (limit<Domain::minStep) throw std::runtime_error(Domain::invalidGas);
                batch=false;
                continue;
            }
            valve=candidate;
            step=next;
            limit=step.duration;
            unsigned valid=1;
            for (;valid<n;++valid) {
                const auto& pass=passes[valid];
                if (d.velocityCorrection() || pass.dt>d.stableStep() || !d.needsTransport(pass.flux)) break;
                auto trial=valve;
                auto clock=step;
                clock.tick(trial,d.port(),pass.dt);
                if (!sameSource(trial.flux,pass.flux)) break;
                if (!accept(d,frames[valid+1],pass)) break;
                valve=trial;
                step=clock;
            }
            batch=valid==n;
            publish(valid);
        }
    }
};

std::unique_ptr<Accelerator> createMetal(Domain& d) {
    @autoreleasepool {
        static const Pipeline pipeline;
        if (!pipeline.kernel) return {};
        return std::make_unique<Metal>(pipeline,d);
    }
}
} // namespace cad::air
