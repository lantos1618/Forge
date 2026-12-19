#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#include "cad/wave_metal.hpp"
#include "cad/wave_volume.hpp"
#include <bit>
#include <cstring>

namespace cad::wave {
namespace {
constexpr auto source=
#include "wave_kernels.inc"
;
constexpr auto noDevice="Metal wave solver requires a compatible GPU";
constexpr auto failed="Metal wave command failed";
constexpr auto noStorage="Unable to allocate Metal wave buffers";
constexpr unsigned groupSize=128, sweeps=3, slots=2, ends=2;
constexpr float interval=tEnd/(frameCount-1), scheduleMargin=1.1f;
constexpr size_t fluxChannels=2;

// Must match the buffer layout in wave_kernels.inc. The two state
// slots use six packed floats per cell in CPU checkpoint order.
struct Parameters {
    unsigned nx,ny,count,reactive;
    float dx,courant,gamma,heat;
    float threshold,tau,limiter;
    BeamSpec beam;
};
struct Clock {
    unsigned maximum,slot;
    float left,ratio,decay;
    float tip,speed,force,loss,oldTip,oldSpeed;
    unsigned invalid;
    BeamState motion() const { return {tip,speed,force,loss}; }
    void set(BeamState s) { tip=s.tip; speed=s.speed; force=s.force; loss=s.loss; }
    float maxSpeed() const { return std::bit_cast<float>(maximum); }
};
static_assert(sizeof(Parameters)==80 && sizeof(Clock)==48);
enum Buffer : unsigned { Storage, TimeStep, Fields, Settings, Ledger, Pass };

bool supported(id<MTLDevice> device) {
    return [device supportsFamily:MTLGPUFamilyApple4] || [device supportsFamily:MTLGPUFamilyMac2];
}
struct Pipeline {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    id<MTLComputePipelineState> prepare,choose,bend,remap,transport[2][sweeps];
    Pipeline() {
        if (!supported(device)) throw std::runtime_error(noDevice);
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
        auto library=[device newLibraryWithSource:@(source) options:options error:&error];
        if (!library) throw std::runtime_error(error.localizedDescription.UTF8String);
        const auto compile=[&](NSString *name,unsigned axis=sweeps,bool coupled=false) {
            id<MTLFunction> function;
            if (axis<sweeps) {
                auto constants=[MTLFunctionConstantValues new];
                [constants setConstantValue:&axis type:MTLDataTypeUInt atIndex:0];
                [constants setConstantValue:&coupled type:MTLDataTypeBool atIndex:1];
                function=[library newFunctionWithName:name constantValues:constants error:&error];
            } else function=[library newFunctionWithName:name];
            auto state=function ? [device newComputePipelineStateWithFunction:function error:&error] : nil;
            if (!state) throw std::runtime_error(error ? error.localizedDescription.UTF8String : failed);
            if (groupSize>state.maxTotalThreadsPerThreadgroup) throw std::runtime_error(noDevice);
            return state;
        };
        prepare=compile(@"prepareWave");
        choose=compile(@"chooseInterval");
        bend=compile(@"bendBeam");
        remap=compile(@"moveStrips");
        // Specialize the normal component and row stride for each axis.
        for (unsigned axis=0;axis<sweeps;++axis)
            for (bool coupled:{false,true}) transport[coupled][axis]=compile(@"transportWave",axis,coupled);
    }
    id<MTLBuffer> allocate(size_t bytes) const {
        auto buffer=[device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        if (!buffer) throw std::runtime_error(noStorage);
        return buffer;
    }
};
const Pipeline& pipeline() {
    static const Pipeline instance;
    return instance;
}
} // namespace

struct MetalVolume::Impl {
    using CPU=WaveVolume;
    const Pipeline& gpu;
    const Parameters p;
    const bool ripple;
    id<MTLCommandQueue> queue;
    id<MTLBuffer> storage,clockBuffer,fields,ledger;
    Clock *clock;
    unsigned frame{};
    float netMass{},netEnergy{};
    double elapsed{};
    size_t cellsSize() const { return size_t(p.count)*CPU::channels; }
    float *cells(unsigned slot) const {
        return static_cast<float*>(storage.contents)+slot*cellsSize();
    }
    Impl(unsigned nx,bool reaction,bool corrugated,BeamSpec beam):gpu(pipeline()),
            p{nx,nx/CPU::aspect,nx*(nx/CPU::aspect)*(nx/CPU::aspect),reaction,
              float((xMax-xMin)/nx),detail::courant,detail::gamma,detail::heat,
              detail::threshold,detail::tau,detail::limiter,beam},ripple(corrugated) {
        if (beam) beam.validate(1./p.ny);
        queue=[gpu.device newCommandQueue];
        if (!queue) throw std::runtime_error(noDevice);
        storage=gpu.allocate(slots*cellsSize()*sizeof(float));
        clockBuffer=gpu.allocate(sizeof(Clock));
        clock=static_cast<Clock*>(clockBuffer.contents);
        fields=gpu.allocate(CPU::fieldsPerCell*p.count*sizeof(float));
        ledger=gpu.allocate(ends*fluxChannels*p.ny*p.ny*sizeof(float));

        // Evaluate the same initial profile in double as the CPU. Only
        // the stored result is rounded, so front cells agree at x0.
        float *dst=cells(0);
        const double dx=(xMax-xMin)/nx;
        for (unsigned k=0;k<p.ny;++k) for (unsigned j=0;j<p.ny;++j) {
            const double shift=ripple ? CPU::displacement((j+CPU::half)*dx,(k+CPU::half)*dx) : 0;
            for (unsigned i=0;i<nx;++i) {
                const auto q=detail::initial(xMin+(i+CPU::half)*dx-shift).conserved();
                *dst++=float(q.rho);
                *dst++=float(q.momentum);
                *dst++=0;
                *dst++=0;
                *dst++=float(q.energy);
                *dst++=float(q.reagent);
            }
        }
        *clock={};
        submit(0);
        elapsed=0;
    }
    // Zero intervals prepares freshly loaded data. Otherwise a serial
    // compute encoder carries the CFL clock across all sweeps and steps.
    // Only the final sweep emits display fields.
    void submit(unsigned intervals) {
        auto command=[queue commandBuffer];
        auto encoder=[command computeCommandEncoder];
        [encoder setBuffer:storage offset:0 atIndex:Storage];
        [encoder setBuffer:clockBuffer offset:0 atIndex:TimeStep];
        [encoder setBuffer:fields offset:0 atIndex:Fields];
        [encoder setBytes:&p length:sizeof(p) atIndex:Settings];
        [encoder setBuffer:ledger offset:0 atIndex:Ledger];
        const auto grid=MTLSizeMake(p.count,1,1),group=MTLSizeMake(groupSize,1,1),one=MTLSizeMake(1,1,1);
        if (!intervals) {
            [encoder setComputePipelineState:gpu.prepare];
            [encoder dispatchThreads:grid threadsPerThreadgroup:group];
        }
        for (unsigned i=0;i<intervals;++i) {
            [encoder setComputePipelineState:gpu.choose];
            [encoder dispatchThreads:one threadsPerThreadgroup:one];
            if (p.beam) {
                [encoder setComputePipelineState:gpu.bend];
                [encoder dispatchThreads:group threadsPerThreadgroup:group];
            }
            for (unsigned stage=0;stage<sweeps;++stage) {
                const unsigned axis=frame%2 ? stage : p.beam ? (stage ? sweeps-stage : 0) : sweeps-1-stage;
                [encoder setComputePipelineState:gpu.transport[bool(p.beam)][axis]];
                [encoder setBytes:&stage length:sizeof(stage) atIndex:Pass];
                [encoder dispatchThreads:grid threadsPerThreadgroup:group];
                if (p.beam && !stage) {
                    [encoder setComputePipelineState:gpu.remap];
                    [encoder dispatchThreads:MTLSizeMake(p.ny*p.ny,1,1) threadsPerThreadgroup:group];
                }
            }
        }
        [encoder endEncoding];
        [command commit];
        [command waitUntilCompleted];
        if (command.status!=MTLCommandBufferStatusCompleted)
            throw std::runtime_error(command.error ? command.error.localizedDescription.UTF8String : failed);
        elapsed+=1000*(command.GPUEndTime-command.GPUStartTime);
        if (clock->invalid) throw std::runtime_error(BeamState::unstable);
        if (!(clock->maxSpeed()>0 && std::isfinite(clock->maxSpeed()))) throw std::runtime_error(detail::invalidGas);
    }
    void step() {
        if (frame>=frameCount-1) throw std::out_of_range(detail::endOfRun);
        elapsed=0;
        clock->left=interval;
        std::memset(ledger.contents,0,ledger.length);
        unsigned remaining=CPU::maxSubsteps;
        while (clock->left>0) {
            if (!remaining) throw std::runtime_error(CPU::invalidStep);
            // Estimate only how much work to enqueue. The GPU chooses
            // each dt from the current maximum, skipping surplus passes.
            const float estimate=clock->left*scheduleMargin*clock->maxSpeed()/(p.dx*p.courant);
            const auto count=unsigned(std::clamp(std::ceil(estimate),1.f,float(remaining)));
            submit(count);
            remaining-=count;
        }
        // Accumulate only the two open boundary planes in a fixed order.
        const auto *flux=static_cast<const float*>(ledger.contents);
        double mass=0,energy=0;
        for (unsigned i=0;i<ends*p.ny*p.ny;++i) {
            mass+=flux[fluxChannels*i];
            energy+=flux[fluxChannels*i+1];
        }
        const double volume=double(p.dx)*p.dx*p.dx;
        netMass+=mass*volume;
        netEnergy+=energy*volume;
        ++frame;
    }
    size_t checkpointSize() const { return CPU::HeaderSize+cellsSize()+(p.beam ? BeamState::saved : 0); }
    template<class T>
    void checkpoint(std::span<T> out) const {
        if (out.size()!=checkpointSize()) throw std::invalid_argument(CPU::invalidState);
        if (p.beam) clock->motion().save(p.beam,out.last(BeamState::saved));
        out[CPU::FrameIndex]=frame;
        out[CPU::Width]=p.nx;
        out[CPU::Reaction]=p.reactive;
        out[CPU::Corrugated]=ripple;
        out[CPU::NetMass]=netMass;
        out[CPU::NetEnergy]=netEnergy;
        std::copy_n(cells(clock->slot),cellsSize(),out.data()+CPU::HeaderSize);
    }
    template<class T>
    void restore(std::span<const T> data) {
        if (data.size()!=checkpointSize() || data[CPU::Width]!=p.nx || data[CPU::Reaction]!=p.reactive ||
            data[CPU::Corrugated]!=ripple || !(data[CPU::FrameIndex]>=0 && data[CPU::FrameIndex]<frameCount &&
            std::trunc(data[CPU::FrameIndex])==data[CPU::FrameIndex]) ||
            !std::isfinite(float(data[CPU::NetMass])) || !std::isfinite(float(data[CPU::NetEnergy])))
            throw std::invalid_argument(CPU::invalidState);
        // Validate the inactive slot on the GPU, including the rounded
        // pressure and speed. A rejected checkpoint leaves the old state
        // and preview intact.
        const auto oldMotion=clock->motion();
        const auto motion=p.beam ? BeamState::load(p.beam,data.last(BeamState::saved),p.dx) : BeamState{};
        const unsigned previous=clock->slot,next=previous^1;
        std::copy_n(data.data()+CPU::HeaderSize,cellsSize(),cells(next));
        *clock={};
        clock->slot=next;
        clock->set(motion);
        try { submit(0); }
        catch (...) {
            *clock={};
            clock->slot=previous;
            clock->set(oldMotion);
            submit(0);
            throw;
        }
        frame=unsigned(data[CPU::FrameIndex]);
        netMass=float(data[CPU::NetMass]);
        netEnergy=float(data[CPU::NetEnergy]);
        elapsed=0;
    }
};

bool MetalVolume::available() {
    @autoreleasepool { return supported(MTLCreateSystemDefaultDevice()); }
}
MetalVolume::MetalVolume(unsigned width,bool reactive,bool corrugated,BeamSpec beam) {
    @autoreleasepool { impl=std::make_unique<Impl>(WaveVolume::checked(width),reactive,corrugated,beam); }
}
MetalVolume::~MetalVolume()=default;
void MetalVolume::step() { @autoreleasepool { impl->step(); } }
size_t MetalVolume::fieldSize() const { return impl->fields.length/sizeof(float); }
void MetalVolume::fields(std::span<float> out) const {
    if (out.size()!=fieldSize()) throw std::invalid_argument(WaveVolume::invalidState);
    std::memcpy(out.data(),impl->fields.contents,out.size_bytes());
}
BeamState MetalVolume::beamState() const { return impl->clock->motion(); }
size_t MetalVolume::checkpointSize() const { return impl->checkpointSize(); }
void MetalVolume::checkpoint(std::span<float> out) const { impl->checkpoint(out); }
void MetalVolume::checkpoint(std::span<double> out) const { impl->checkpoint(out); }
void MetalVolume::restore(std::span<const float> data) { @autoreleasepool { impl->restore(data); } }
void MetalVolume::restore(std::span<const double> data) { @autoreleasepool { impl->restore(data); } }
double MetalVolume::lastGpuMs() const { return impl->elapsed; }
} // namespace cad::wave
