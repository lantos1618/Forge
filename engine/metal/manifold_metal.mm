#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <simd/simd.h>
#include "cad/manifold.hpp"
#include <charconv>
#include <cstdlib>
#include <cstring>

namespace cad::air {
namespace {
constexpr auto source=
#include "manifold_kernels.inc"
#include "v8_kernels.inc"
;
struct Cell { simd_float4 q; float energy,pressure,sound,inverse; };
struct Links { int face[6]={-2,-2,-2,-2,-2,-2},valve=-1; };
struct PortMap { simd_float4 axisArea; unsigned start,count; };
struct Config {
    unsigned cells,inlets,mouths,intervals;
    float dx,volume,period,density;
};
struct Totals { float mass,energy; unsigned steps,error; };
static_assert(sizeof(Cell)==32 && sizeof(Links)==28 && sizeof(PortMap)==32 && sizeof(Config)==32);
constexpr unsigned maxSamples=96;
struct V8Request {
    float params[28],state[132],durationMs;
    unsigned maxSteps,capacity,workLimit;
};
struct V8Totals { Totals flow; unsigned words; };
// Room for 512 degree records plus two outlet signals. The kernel
// checks capacity before each degree and can return a shorter batch.
constexpr unsigned outputWords=128*1024;
static_assert(sizeof(V8Request)==164*4 && sizeof(V8Totals)==20);
constexpr double referenceEnergy=250000;
using Clock=std::chrono::steady_clock;
constexpr unsigned noResult=std::numeric_limits<unsigned>::max();
unsigned requestedGroups() {
    const char* value=std::getenv("FORGE_V8_GROUPS");
    if (!value || !*value || std::strcmp(value,"auto")==0) return 0;
    unsigned groups=0;
    auto end=value+std::strlen(value);
    const auto [p,ec]=std::from_chars(value,end,groups);
    if (ec!=std::errc{} || p!=end || groups<1 || groups>32)
        throw std::invalid_argument("FORGE_V8_GROUPS must be auto or an integer from 1 to 32");
    return groups;
}

// Large grids benefit from parallel cell sweeps when the GPU has capacity.
// Compare real batches on this grid. No warm-up simulation or replay is
// needed, and both schedules use the same gas and crank checkpoints.
struct GroupSelection {
    static constexpr unsigned parallel=16, sampleCount=6, holdCount=120;
    unsigned fixed{},selected=parallel,n{};
    double samples[sampleCount]{};
    unsigned current() const {
        if (fixed) return fixed;
        if (n>=sampleCount) return selected;
        return n%2 ? 1 : parallel;
    }
    void record(unsigned steps,double ms) {
        if (fixed || steps<64) return;
        if (n<sampleCount) samples[n]=ms/steps;
        if (++n==sampleCount) {
            auto median=[&](unsigned i) {
                double a=samples[i],b=samples[i+2],c=samples[i+4];
                return std::clamp(c,std::min(a,b),std::max(a,b));
            };
            selected=median(0)<median(1) ? parallel : 1;
        }
        if (n==sampleCount+holdCount) n=0;
    }
};

struct Pipeline {
    id<MTLDevice> gpu=MTLCreateSystemDefaultDevice();
    id<MTLComputePipelineState> state,running,controlled,tiledRunning,tiledControlled,sweep,sense,adapt;
    unsigned threads{},runningThreads{},controlledThreads{};
    explicit Pipeline(bool adaptive=false,bool local=false) {
        if (!gpu) return;
        NSError* error=nil;
        auto options=[MTLCompileOptions new];
        options.preprocessorMacros=@{@"ADAPTIVE":@(int(adaptive)),@"TWO_RATE":@(int(local))};
        auto lib=[gpu newLibraryWithSource:@(source) options:options error:&error];
        if (!lib) throw std::runtime_error(error.localizedDescription.UTF8String);
        if (adaptive) {
            sense=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"senseTiles"] error:&error];
            if (!sense) throw std::runtime_error(error.localizedDescription.UTF8String);
            adapt=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"adaptTiles"] error:&error];
            if (!adapt) throw std::runtime_error(error.localizedDescription.UTF8String);
            if (adapt.threadExecutionWidth!=32 || adapt.maxTotalThreadsPerThreadgroup<32) return;
        }
        state=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"manifoldStep"] error:&error];
        if (!state) throw std::runtime_error(error.localizedDescription.UTF8String);
        if (state.threadExecutionWidth!=32 || state.maxTotalThreadsPerThreadgroup<64) return;
        threads=std::min<NSUInteger>(1024,state.maxTotalThreadsPerThreadgroup);
        sweep=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"sweepTiles"] error:&error];
        if (!sweep) throw std::runtime_error(error.localizedDescription.UTF8String);
        if (sweep.threadExecutionWidth!=32 || sweep.maxTotalThreadsPerThreadgroup<32) return;
        // Compile out hand constraints for the normal running loop. The two
        // variants can use different register counts and group sizes.
        for (bool tiled:{false,true}) for (bool freeRunning:{true,false}) {
            MTLFunctionConstantValues* values=[MTLFunctionConstantValues new];
            [values setConstantValue:&freeRunning type:MTLDataTypeBool atIndex:0];
            [values setConstantValue:&tiled type:MTLDataTypeBool atIndex:1];
            auto kernel=[lib newFunctionWithName:@"v8Batch" constantValues:values error:&error];
            if (!kernel) throw std::runtime_error(error.localizedDescription.UTF8String);
            auto pipe=[gpu newComputePipelineStateWithFunction:kernel error:&error];
            if (!pipe) throw std::runtime_error(error.localizedDescription.UTF8String);
            if (pipe.threadExecutionWidth!=32 || pipe.maxTotalThreadsPerThreadgroup<256) return;
            const unsigned count=std::min<NSUInteger>(1024,pipe.maxTotalThreadsPerThreadgroup)/32*32;
            if (tiled) {
                if (freeRunning) tiledRunning=pipe;
                else tiledControlled=pipe;
            } else if (freeRunning) { running=pipe; runningThreads=count; }
            else { controlled=pipe; controlledThreads=count; }
        }
    }
    id<MTLBuffer> buffer(size_t bytes) const {
        auto buf=[gpu newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        if (!buf) throw std::runtime_error("Could not allocate Metal exhaust buffer");
        return buf;
    }
    template<typename T> id<MTLBuffer> table(const std::vector<T>& v) const {
        auto buf=buffer(sizeof(T)*v.size());
        std::memcpy(buf.contents,v.data(),sizeof(T)*v.size());
        return buf;
    }
};
}

struct Manifold::MetalGrid final : Device {
    const Pipeline& pipeline;
    id<MTLCommandQueue> queue;
    id<MTLBuffer> front,back,links,ports,indices,charges,feedback,audio,totals;
    id<MTLBuffer> records,stages;
    GroupSelection selection;
    unsigned v8Groups{},tileWidth{};
    double passesPerMs{};
    Config config;
#include "manifold_lod.mm.inc"

    MetalGrid(const Manifold& m,const Pipeline& pipeline,unsigned groups):pipeline(pipeline) {
        queue=[pipeline.gpu newCommandQueue];
        if (!queue) throw std::runtime_error("Could not create Metal exhaust command queue");
        config={unsigned(m.gas.size()),unsigned(m.intake.size()),unsigned(m.mouth.size()),0,
                float(m.spacing),float(m.volume),0,float(atmosphere.density)};
        if (config.inlets==8 && config.mouths==2) {
            selection.fixed=groups ? groups : requestedGroups();
            // On small grids a single group avoids per-substep dispatches.
            if (!selection.fixed && config.cells<=cpuCellLimit) selection.fixed=1;
            v8Groups=selection.current();
            // The adaptive dispatch runs separate fine and coarse loops.
            // Distribute each list across the whole grid in SIMD-sized strips.
            const unsigned lanes=m.mesh ? 224 : (config.cells+v8Groups-1)/v8Groups;
            const unsigned limit=std::min<NSUInteger>(512,pipeline.sweep.maxTotalThreadsPerThreadgroup);
            tileWidth=std::min((lanes+31)/32,limit/32)*32;
        }
        // The CPU rasterizer owns connectivity for both backends. Preserve
        // disconnected faces even when two separate pipes touch on the grid.
        std::vector<Links> map(config.cells);
        for (int a=0;a<3;++a) {
            for (auto [i,j]:m.interior[a]) {
                map[i].face[2*a+1]=j;
                map[j].face[2*a]=i;
            }
            for (auto [i,sign]:m.open[a]) map[i].face[2*a+(sign>0)]=-1;
        }
        std::vector<PortMap> ends;
        std::vector<unsigned> cells;
        auto append=[&](const End& e) {
            auto a=e.port.axis;
            const double r=e.port.radius*m.spacing;
            ends.push_back({{float(a.x),float(a.y),float(a.z),float(std::numbers::pi*r*r)},
                            unsigned(cells.size()),unsigned(e.cells.size())});
            cells.insert(cells.end(),e.cells.begin(),e.cells.end());
        };
        for (const auto& inlet:m.intake) {
            for (unsigned i:inlet.cells) map[i].valve=int(ends.size());
            append(inlet);
        }
        for (const auto& outlet:m.mouth) append(outlet);
        if (m.mesh) lod=std::make_unique<MeshBuffers>(*m.mesh,pipeline,map);
        links=pipeline.table(map);
        ports=pipeline.table(ends);
        indices=pipeline.table(cells);
        front=pipeline.buffer(config.cells*sizeof(Cell));
        back=pipeline.buffer(config.cells*sizeof(Cell));
        charges=pipeline.buffer(config.inlets*sizeof(simd_float4));
        feedback=pipeline.buffer(config.inlets*sizeof(simd_float4));
        audio=pipeline.buffer((maxSamples+1)*std::max(1u,config.mouths)*sizeof(simd_float2));
        totals=pipeline.buffer(sizeof(V8Totals));
        upload(m.gas);
    }
    void upload(const std::vector<Gas>& gas) override {
        if (lod) lod->upload();
        auto dst=static_cast<Cell*>(front.contents);
        for (auto& g:gas) {
            auto v=g.momentum;
            *dst++={{float(v.x),float(v.y),float(v.z),float(g.density)},float(g.energy-referenceEnergy),0,0,0};
        }
    }
    void read(std::vector<Gas>& gas) const override {
        if (lod) lod->read();
        auto src=static_cast<const Cell*>(front.contents);
        for (auto& g:gas) {
            auto q=src->q;
            g={q.w,{q.x,q.y,q.z},referenceEnergy+src->energy};
            ++src;
        }
    }
    void dispatch(Profile& stats,const V8Request* batch=nullptr,unsigned first=0,unsigned passes=1) {
        auto cmd=[queue commandBuffer];
        auto encoder=[cmd computeCommandEncoder];
        if (!encoder) throw std::runtime_error("Could not encode Metal manifold step");
        cmd.label=batch ? @"Forge • V8 crank, cylinders and 3D exhaust" : @"Forge • 3D exhaust";
        const bool controlled=batch && batch->params[25]!=0;
        const bool tiled=batch && v8Groups>1;
        auto kernel=!batch ? pipeline.state :
            tiled ? (controlled ? pipeline.tiledControlled : pipeline.tiledRunning) :
                    (controlled ? pipeline.controlled : pipeline.running);
        [encoder setComputePipelineState:kernel];
        id<MTLBuffer> buffers[]={front,back,links,ports,indices};
        for (unsigned i=0;i<std::size(buffers);++i) [encoder setBuffer:buffers[i] offset:0 atIndex:i];
        if (batch) {
            [encoder setBytes:batch length:sizeof(*batch) atIndex:5];
            [encoder setBuffer:records offset:0 atIndex:6];
            [encoder setBuffer:stages offset:0 atIndex:7];
            stats.v8Groups=v8Groups;
            if (tiled) ++stats.v8ParallelSubmissions;
            stats.v8Dispatches+=tiled ? 2*passes-(first==0) : 1;
        } else {
            [encoder setBuffer:charges offset:0 atIndex:5];
            [encoder setBuffer:feedback offset:0 atIndex:6];
            [encoder setBuffer:audio offset:0 atIndex:7];
        }
        [encoder setBuffer:totals offset:0 atIndex:8];
        [encoder setBytes:&config length:sizeof(config) atIndex:9];
        if (lod) lod->bind(encoder,first==0);
        const auto threads=!batch ? pipeline.threads : tiled ? tileWidth :
            controlled ? pipeline.controlledThreads : pipeline.runningThreads;
        const MTLSize shape=MTLSizeMake(batch ? v8Groups : 1,1,1);
        // The default encoder is serial. Each sweep sees the completed
        // field and all tile maxima from its predecessor in this buffer.
        for (unsigned i=first;i<first+passes;++i) {
            if (batch) [encoder setBytes:&i length:sizeof(i) atIndex:10];
            if (tiled) {
                if (i) {
                    [encoder setComputePipelineState:kernel];
                    [encoder dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(256,1,1)];
                }
                [encoder setComputePipelineState:pipeline.sweep];
            }
            [encoder dispatchThreadgroups:shape threadsPerThreadgroup:MTLSizeMake(threads,1,1)];
            if (lod && tiled && i && (i+lod->params.phase)%meshPeriod==0) {
                [encoder setComputePipelineState:pipeline.sense];
                [encoder dispatchThreadgroups:shape threadsPerThreadgroup:MTLSizeMake(std::min<NSUInteger>(threads,pipeline.sense.maxTotalThreadsPerThreadgroup),1,1)];
                [encoder setComputePipelineState:pipeline.adapt];
                [encoder dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(lod->threads,1,1)];
                stats.v8Dispatches+=2;
            }
        }
        [encoder endEncoding];
        const auto start=Clock::now();
        [cmd commit];
        [cmd waitUntilCompleted];
        stats.waitMs+=std::chrono::duration<double,std::milli>(Clock::now()-start).count();
        if (cmd.status!=MTLCommandBufferStatusCompleted)
            throw std::runtime_error(cmd.error.localizedDescription.UTF8String);
        stats.gpuMs+=(cmd.GPUEndTime-cmd.GPUStartTime)*1000;
        ++stats.submissions;
    }
    void runTiles(Profile& stats,const V8Request& batch) {
        // Estimate only the number of dispatches to encode. The GPU owns
        // the physical timestep and the stopping point. Extra passes return
        // immediately. A short block resumes from the same device state.
        auto result=static_cast<V8Totals*>(totals.contents);
        *result={{},noResult};
        const double msPerStep=batch.params[25]==0 ? 1000*std::numbers::pi/(180*batch.state[1]) : 2;
        const double span=std::min(msPerStep*batch.maxSteps,batch.durationMs+msPerStep);
        const double rate=passesPerMs>0 ? passesPerMs : 3.8/config.dx;
        unsigned count=2+unsigned(std::min<double>(batch.workLimit,std::ceil(span*rate*1.12)));
        unsigned first=0;
        do {
            @autoreleasepool {
                dispatch(stats,&batch,first,count);
            }
            first+=count;
            if (result->flow.error || result->words!=noResult) break;
            if (first>65536) throw std::runtime_error(invalidGas);
            count=std::clamp(first/4,32u,1024u);
        } while (true);
        if (!result->flow.error && batch.durationMs>0 && result->flow.steps>32 &&
            result->flow.steps<batch.workLimit && span>0.5 && batch.params[25]==0)
            passesPerMs=result->flow.steps/std::clamp<double>(batch.durationMs,msPerStep,span);
    }
    std::vector<double> runV8(std::span<const double> params,std::span<const double> state,
        double durationMs,unsigned maxSteps,Profile& stats,double& mass,double& energy) override {
        V8Request batch{};
        auto checked=[](double x) {
            if (!std::isfinite(x) || std::abs(x)>std::numeric_limits<float>::max())
                throw std::invalid_argument(badStep);
            return float(x);
        };
        std::transform(params.begin(),params.end(),batch.params,checked);
        std::transform(state.begin(),state.end(),batch.state,checked);
        const auto& p=batch.params;
        if (!(p[0]>0 && p[1]>0 && p[2]>p[1]/2 && p[3]>0 && p[4]>0 && p[5]>0 && p[6]>0 &&
              p[7]>=180 && p[7]<=240 && p[8]>p[9] && p[9]>=0 && p[10]>0 && p[11]>0 && p[11]<=1 &&
              p[12]>=0 && p[12]<=1 && p[13]>=0 && p[14]>=0 && p[15]>=p[7] && p[15]<=360 &&
              (p[24]==0 || p[24]==1) && p[25]>=0 && p[25]<=4 && std::floor(p[25])==p[25] &&
              state[0]>=0 && state[0]<720 && batch.state[2]>=0 &&
              (p[25]!=0 || (std::floor(state[0])==state[0] && batch.state[1]>=2 && batch.state[2]>0))))
            throw std::invalid_argument(badStep);
        auto port=static_cast<const PortMap*>(ports.contents);
        for (unsigned j=0;j<8;++j) {
            const auto c=batch.state+4+16*j;
            if (!(p[16+j]>=0 && p[16+j]<720 && std::floor(p[16+j])==p[16+j] &&
                c[0]>0 && c[1]>0 && c[2]>=0 && c[3]>=0 &&
                std::numbers::pi*(p[8]*p[8]-p[9]*p[9])*p[11]<=port[j].axisArea.w*(1+1e-6)))
                throw std::invalid_argument(badStep);
        }
        batch.durationMs=float(durationMs);
        batch.maxSteps=maxSteps;
        batch.capacity=outputWords;
        batch.workLimit=std::clamp(6000000u/config.cells,128u,4096u);
        v8Groups=selection.current();
        const auto startTime=Clock::now();
        @autoreleasepool {
            if (!records) {
                stages=pipeline.buffer(4096);
                records=pipeline.buffer(outputWords*sizeof(float));
            }
            if (v8Groups>1) runTiles(stats,batch);
            else dispatch(stats,&batch);
        }
        const auto result=*static_cast<const V8Totals*>(totals.contents);
        if (result.flow.error || result.words>outputWords) throw std::runtime_error(invalidGas);
        if (p[25]==0)
            selection.record(result.flow.steps,std::chrono::duration<double,std::milli>(Clock::now()-startTime).count());
        stats.substeps+=result.flow.steps;
        if (lod) lod->finish(stats,result.flow.steps);
        else stats.activeCellSteps+=uint64_t(result.flow.steps)*config.cells;
        if (result.flow.steps%2) { auto swap=front; front=back; back=swap; }
        mass+=result.flow.mass;
        energy+=result.flow.energy;
        const auto start=static_cast<const float*>(records.contents);
        return std::vector<double>(start,start+result.words);
    }
    void solve(double dt,const std::vector<Charge>& input,Result& r,Profile& stats,
               double& mass,double& energy) override {
        unsigned samples=unsigned(std::ceil(dt*outputHz));
        config.period=float(dt/samples);
        r.outletPa.resize(config.inlets);
        // Ordinarily one command per coupled crank step. Bound long calls
        // from other clients and keep a single shared sample at each seam.
        for (unsigned first=0;first<samples;) @autoreleasepool {
            config.intervals=std::min(maxSamples,samples-first);
            auto in=static_cast<simd_float4*>(charges.contents);
            for (unsigned k=0;k<config.inlets;++k)
                in[k]={float(r.mass[k]),float(r.energy[k]),float(input[k].volume),float(input[k].area)};
            dispatch(stats);
            const auto flow=*static_cast<const Totals*>(totals.contents);
            if (flow.error) throw std::runtime_error(invalidGas);
            stats.substeps+=flow.steps;
            if (lod) lod->finish(stats,flow.steps);
            else stats.activeCellSteps+=uint64_t(flow.steps)*config.cells;
            if (flow.steps%2) { auto swap=front; front=back; back=swap; }
            mass+=flow.mass;
            energy+=flow.energy;
            auto out=static_cast<const simd_float4*>(feedback.contents);
            for (unsigned k=0;k<config.inlets;++k) {
                r.mass[k]-=out[k].x;
                r.energy[k]-=out[k].y;
                r.jetJ[k]+=out[k].z;
                r.outletPa[k]=out[k].w;
            }
            auto signal=static_cast<const simd_float2*>(audio.contents);
            for (unsigned n=0;n<=config.intervals;++n) for (unsigned k=0;k<config.mouths;++k) {
                r.probes[k][first+n]=signal->x;
                r.volumeRates[k][first+n]=signal->y;
                ++signal;
            }
            first+=config.intervals;
        }
    }
};

std::unique_ptr<Manifold::Device> Manifold::makeMetal(const Manifold& m,unsigned groups) {
    @autoreleasepool {
        const Pipeline& pipeline=m.mesh && m.mesh->local ? []() -> const Pipeline& {
            static const Pipeline local(true,true);
            return local;
        }() : m.mesh ? []() -> const Pipeline& {
            static const Pipeline adaptive(true);
            return adaptive;
        }() : []() -> const Pipeline& {
            static const Pipeline uniform;
            return uniform;
        }();
        if (!pipeline.threads || !pipeline.runningThreads || !pipeline.controlledThreads ||
            !pipeline.tiledRunning || !pipeline.tiledControlled) return nullptr;
        return std::make_unique<MetalGrid>(m,pipeline,groups);
    }
}
} // namespace cad::air
