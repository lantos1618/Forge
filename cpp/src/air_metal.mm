#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <simd/simd.h>

#include "air_step.hpp"

namespace cad::air {
namespace {
constexpr auto kernelSource=
#include "air_kernels.inc"
;
constexpr auto shaderFailure="Metal air kernel failed";
constexpr auto allocationFailure="Could not allocate Metal air buffers";
constexpr auto submitFailure="Metal air command failed";
constexpr auto kernelName="transport";
constexpr int exterior=-1,firstWall=-2;
constexpr unsigned maxBatch=6,groupSize=128;
constexpr double predictionSafety=0.98;
enum Buffer : unsigned { Before, After, Neighbors, Velocities, Loads, Statistics, Parameters };

// Mirrors the shader layout. Only the field and the face data live in
// single precision. The valve, rigid bodies and integral ledgers use doubles.
struct Gas {
    simd_float4 q;
    float energy, p, sound, inv;
};
struct Links {
    int neighbor[6];
    unsigned fluid, inlet;
};
struct Step {
    Gas ambient;
    float ambientEnergy, gamma, ratio, wallFloor;
    float mass, momentum, energy;
    unsigned count;
};
static_assert(sizeof(Gas)==32 && sizeof(Links)==32 && sizeof(Step)==64);

struct Pipeline {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    id<MTLComputePipelineState> kernel=nil;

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
        if (library) {
            auto function=[library newFunctionWithName:@(kernelName)];
            if (function) kernel=[device newComputePipelineStateWithFunction:function error:&error];
        }
        if (!kernel) throw std::runtime_error(error ? error.localizedDescription.UTF8String : shaderFailure);
        if (groupSize>kernel.maxTotalThreadsPerThreadgroup || groupSize%kernel.threadExecutionWidth) kernel=nil;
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
    id<MTLCommandQueue> queue;
    Storage<Links> links;
    Storage<float> velocities;
    // Keep the entire candidate prefix so a changed port or a steeper
    // wave never forces us to accept a stale source or an unstable step.
    struct Frame {
        Storage<Gas> gas;
        Storage<float> loads;
        Storage<simd_float4> stats;
    };
    std::array<Frame,maxBatch+1> frames;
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
    Metal(const Pipeline& p,Domain& d):pipeline(p),queue([p.device newCommandQueue]) {
        if (!queue) throw std::runtime_error(allocationFailure);
        groups=(d.count+groupSize-1)/groupSize;
        partials=groups*groupSize/p.kernel.threadExecutionWidth;
        params.ambient=pack(d,d.atmosphere,d.unpack(d.atmosphere));
        params.ambientEnergy=d.atmosphere.energy;
        params.gamma=d.gamma;
        params.wallFloor=Domain::minWallRatio;
        params.count=d.count;
        links.reserve(p.device,d.count);
        for (auto& f:frames) {
            f.gas.reserve(p.device,d.count);
            f.stats.reserve(p.device,partials);
        }
        d.state.backend=metalBackend;
        d.state.device=p.device.name.UTF8String;
    }

    void upload(const Domain& d) override {
        velocities.reserve(pipeline.device,d.walls.size());
        for (auto& f:frames) f.loads.reserve(pipeline.device,d.walls.size());
        auto grid=links.ptr;
        std::fill_n(grid,d.count,Links{});
        for (auto i:d.cells) {
            grid[i].fluid=1;
            frames.front().gas.ptr[i]=pack(d,d.gas[i],d.primitive[i]);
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
        }
    }

    void download(Domain& d) const override {
        if (!d.state.transportSteps) return;
        for (auto i:d.cells) readCell(d,i,frames.front().gas.ptr[i]);
    }

private:
    Step parameters(const Domain& d,const Pass& pass) const {
        auto s=params;
        s.ratio=pass.dt/d.grid.spacing;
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
                [encoder setBuffer:next.loads.buffer offset:0 atIndex:Loads];
                [encoder setBuffer:next.stats.buffer offset:0 atIndex:Statistics];
                [encoder setBytes:&s length:sizeof(s) atIndex:Parameters];
                [encoder dispatchThreadgroups:MTLSizeMake(groups,1,1)
                        threadsPerThreadgroup:MTLSizeMake(groupSize,1,1)];
            }
            [encoder endEncoding];
            [command commit];
            [command waitUntilCompleted];
            if (command.status!=MTLCommandBufferStatusCompleted)
                throw std::runtime_error(command.error ? command.error.localizedDescription.UTF8String : submitFailure);
            d.state.gpuSeconds+=command.GPUEndTime-command.GPUStartTime;
            ++d.state.submissions;
        }
    }

    bool accept(Domain& d,const Frame& frame,const Pass& pass) const {
        double exchange=0;
        simd_float4 peak{};
        for (unsigned i=0;i<partials;++i) {
            const auto v=frame.stats.ptr[i];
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
        return true;
    }

public:
    void advance(Domain& d,qev::Valve& valve,Interval& step) override {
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
            if (batch && candidate.flux.mass>=0 && next.remaining()>0) {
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
                if (pass.dt>d.stableStep() || !d.needsTransport(pass.flux)) break;
                auto trial=valve;
                auto clock=step;
                clock.tick(trial,d.port(),pass.dt);
                if (!sameSource(trial.flux,pass.flux)) break;
                if (!accept(d,frames[valid+1],pass)) break;
                valve=trial;
                step=clock;
            }
            batch=valid==n;
            std::swap(frames.front().gas,frames[valid].gas);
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
