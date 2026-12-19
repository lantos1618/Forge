#pragma once
#include "Microphone.hpp"
#include <numbers>

namespace viewer::audio {
// One normalized, monophonic virtual speaker in homogeneous air. Compute
// the listener's impulse response once, then convolve audio on the producer
// thread. The pressure variable is dimensionless. No coordinates, state or
// forces are exchanged with the mechanical or gas solver.
class CameraWave {
public:
    using Position=std::array<double,3>;
    static constexpr double speed=343, maximumDistanceM=10;
private:
    // Nineteen-point centered stencil for p_tt = c² ∇²p. The dimensionless
    // Laplacian weights the six faces by 1/3 and twelve edges by 1/6.
    // At C²=3/4 leapfrog gives the coefficients below. See Bilbao (2012),
    // doi:10.1109/TASL.2012.2186806 for 3D FDTD dispersion and stability.
    // Let the spacing grow with distance to bound grid work.
    static constexpr double courant=0.8660254037844386;
    static constexpr float axisWeight=0.25f, edgeWeight=0.125f, centerWeight=-1.f;
    static constexpr size_t radialCells=48, clearance=8, sponge=5, halo=1;
    static constexpr double oversampling=1.5, minSpacing=speed/(sampleRate*courant*oversampling);
    static constexpr double spreadCells=1.15, sigma=spreadCells/courant, sourceCentre=6;
    static constexpr double edgeLoss=3, tailSteps=14, taperSteps=6;
    static constexpr float fullScale=1, headroom=0.97f;
    size_t count{};
    double spacing{},delay{};
    std::vector<float> response;

    // Mirror the three coordinate planes through the speaker. In an
    // unbounded uniform space the other seven octants are identical.
    static void reflect(float *p,size_t stride,size_t plane) {
        const auto n=stride-2*halo;
        for (size_t i=halo;i<=n;++i) {
            p[i*plane]=p[i*plane+2*halo*(stride+1)];
            p[i*stride]=p[i*stride+2*halo*(plane+1)];
            p[i]=p[i+2*halo*(plane+stride)];
            for (size_t j=halo;j<=n;++j) {
                p[i*plane+j*stride]=p[i*plane+j*stride+2*halo];
                p[i*plane+j]=p[i*plane+j+2*halo*stride];
                p[i*stride+j]=p[i*stride+j+2*halo*plane];
            }
        }
    }
    static void advance(float *older,const float *current,const float *absorb,size_t stride,size_t plane,
                        const Position& mic,size_t step,size_t remaining) {
        // Each step can only reach one cell per axis. Update the exact
        // intersection of the source and receiver dependency boxes.
        const auto n=std::min(stride-2*halo,step+1);
        std::array<size_t,3> low,high;
        for (size_t a=0;a<mic.size();++a) {
            const auto center=size_t(mic[a]);
            low[a]=halo+(center>remaining ? center-remaining : 0);
            high[a]=std::min(n,halo+center+1+remaining);
        }
        // The sponge multiplies the new and previous steps by the same
        // retention factor, giving a smooth decay in the outer layer.
        for (size_t z=low[2];z<=high[2];++z) for (size_t y=low[1];y<=high[1];++y) {
            const auto row=z*plane+y*stride;
            for (size_t i=row+low[0];i<=row+high[0];++i) {
                const float sum=(current[i+1]+current[i-1])+(current[i+stride]+current[i-stride])
                                +(current[i+plane]+current[i-plane]);
                const auto near=[&](size_t j) {
                    return (current[j+1]+current[j-1])+(current[j+stride]+current[j-stride]);
                };
                const float edge=near(i+plane)+near(i-plane)+(current[i+stride+1]+current[i+stride-1])
                                 +(current[i-stride+1]+current[i-stride-1]);
                const float spatial=edgeWeight*edge+axisWeight*sum+centerWeight*current[i];
                older[i]=absorb[i]*(spatial-absorb[i]*older[i]);
            }
        }
    }
    static float sample(const float *p,Position mic,size_t stride,size_t plane) {
        const auto x=size_t(mic[0]),y=size_t(mic[1]),z=size_t(mic[2]);
        const float a=mic[0]-x,b=mic[1]-y,c=mic[2]-z;
        const size_t first=(z+halo)*plane+(y+halo)*stride+x+halo;
        const auto row=[&](size_t i) { return std::lerp(p[i],p[i+1],a); };
        const auto slice=[&](size_t i) { return std::lerp(row(i),row(i+stride),b); };
        return std::lerp(slice(first),slice(first+plane),c);
    }

public:
    explicit CameraWave(Position offset) {
        const double distance=std::hypot(offset[0],offset[1],offset[2]);
        if (!std::isfinite(distance) || distance>maximumDistanceM) return;
        delay=distance*msPerSecond/speed;
        spacing=std::max(minSpacing,distance/radialCells);
        const double radius=distance/spacing;
        for (auto& x:offset) x=std::abs(x)/spacing;
        const size_t inner=std::min(radialCells,size_t(std::ceil(radius)))+1+clearance;
        const size_t n=inner+sponge, stride=n+2*halo, plane=stride*stride;
        count=n*n*n;
        std::vector<float> current(plane*stride),older(current.size()),absorb(current.size(),1);
        for (size_t z=halo;z<=n;++z) for (size_t y=halo;y<=n;++y) for (size_t x=halo;x<=n;++x) {
            const size_t r=std::max({x,y,z});
            if (r>inner) {
                const double edge=double(r-inner)/sponge;
                absorb[z*plane+y*stride+x]=float(std::exp(-edgeLoss*edge*edge));
            }
        }
        // A smooth unit-sum pulse avoids exciting lattice modes too
        // short for the grid to carry. Its center is the time origin.
        const auto source=halo*(1+stride+plane);
        const auto arrival=radius/courant;
        const auto last=sourceCentre+arrival+tailSteps;
        std::vector<float> trace(size_t(std::ceil(last))+2);
        double weight=0;
        for (size_t step=0;step+1<trace.size();++step) {
            reflect(current.data(),stride,plane);
            advance(older.data(),current.data(),absorb.data(),stride,plane,offset,step,trace.size()-step-2);
            if (step<=2*sourceCentre) {
                const auto t=(step-sourceCentre)/sigma;
                const auto pulse=std::exp(-t*t/2);
                older[source]+=float(pulse);
                weight+=pulse;
            }
            current.swap(older);
            trace[step+1]=sample(current.data(),offset,stride,plane);
        }
        // Convert the sampled impulse to the audio clock, retaining
        // time of flight. The reference factor sets one fixed music level
        // across all voxel sizes. Spreading is already in the solution.
        const auto rate=speed/(courant*spacing*sampleRate);
        const auto strength=4*std::numbers::pi*courant*courant*referenceDistanceM*rate/(spacing*weight);
        response.resize(size_t(std::ceil((arrival+tailSteps)/rate))+1);
        double norm=0;
        for (size_t frame=0;frame<response.size();++frame) {
            const auto t=sourceCentre+frame*rate;
            if (t>=last) break;
            const auto i=size_t(t);
            const auto taper=std::min(1.,(last-t)/taperSteps);
            const auto blend=(1-std::cos(std::numbers::pi*taper))/2;
            const auto u=t-i;
            const auto a=trace[i],b=trace[i+1];
            const auto m0=(b-trace[i-1])/2,m1=(trace[i+2]-a)/2;
            const auto level=std::lerp(a,b,u*u*(3-2*u))+u*(1-u)*((1-u)*m0-u*m1);
            const auto v=level*strength*blend;
            response[frame]=float(v);
            norm+=std::abs(v);
        }
        // Smooth near-speaker overload protection. An absolute-sum bound
        // keeps every normalized input within full scale at unity volume.
        const auto gain=float(headroom/std::hypot(1.,norm));
        for (auto& v:response) v*=gain;
    }
    double spacingMetres() const { return spacing; }
    size_t cells() const { return count; }
    size_t tailFrames() const { return response.empty() ? 0 : response.size()-1; }
    // Geometric reference time. The sampled wavefront has finite bandwidth.
    double delayMs() const { return delay; }

    // Overlap-save callers supply prior input as a prefix. Accumulate only
    // the new output interval and flush the delayed tail on the last packet.
    std::vector<float> render(std::span<const float> mono,size_t prefix=0,bool finish=true) const {
        if (prefix>=mono.size() || response.empty()) return {};
        for (const float v:mono) if (!std::isfinite(v) || std::abs(v)>fullScale) return {};
        const size_t end=mono.size()+(finish ? tailFrames() : 0);
        std::vector<float> output(end-prefix);
        for (size_t tap=0;tap<std::min(end,response.size());++tap) {
            const float v=response[tap];
            if (v==0) continue;
            const size_t first=std::max(prefix,tap);
            const size_t count=std::min(end,mono.size()+tap)-first;
            const float* src=mono.data()+(first-tap);
            float* dst=output.data()+(first-prefix);
            // Vectorize across time, preserving tap order across packet sizes.
            for (size_t i=0;i<count;++i) dst[i]+=v*src[i];
        }
        return output;
    }
};
} // namespace viewer::audio
