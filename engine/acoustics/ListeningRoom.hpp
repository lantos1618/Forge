#pragma once
#include "LiveAudio.hpp"
#include <Accelerate/Accelerate.h>
#include <bit>
#include <numbers>

namespace viewer::audio {
// Illustrative rooms for mono recordings. All times are relative to the
// direct sound in the PCM. Neither room is part of the CAD geometry.
struct Room {
    struct Axis {
        double length, source, listener; // metres in the virtual room
        double lowWall, highWall;       // amplitude retained at 0 and length
    };
    Axis x,y,z;
    size_t tailMs,taperMs;
};
inline constexpr Room studioRoom{{5.20,1.10,2.05,0.80,0.77},{3.85,1.45,1.76,0.73,0.84},
                                  {2.70,1.21,1.38,0.82,0.67},300,20};
inline constexpr Room hallRoom{{13.1,3.2,7.0,0.955,0.94},{9.9,2.7,4.5,0.925,0.94},
                                {5.5,1.3,1.6,0.96,0.925},1400,175};

// Render on the producer side, never in the audio callback.
template<const Room& geometry>
class ImageSourceRoom {
    using Axis=Room::Axis;
    static constexpr auto xAxis=geometry.x,yAxis=geometry.y,zAxis=geometry.z;
    static constexpr double metresPerSecond=343, dcHz=60;
    static constexpr float fullScale=1, limitedPeak=0.98f;
public:
    static constexpr size_t tailFrames=sampleRate*geometry.tailMs/msPerSecond;
private:
    static constexpr size_t taper=sampleRate*geometry.taperMs/msPerSecond;
    static constexpr size_t transformSize=std::bit_ceil(2*tailFrames);
    static constexpr size_t transformBits=std::countr_zero(transformSize);
    static constexpr size_t blockSize=transformSize-tailFrames;
    static constexpr double framesPerMetre=sampleRate/metresPerSecond;

    // Allen & Berkley, JASA 65 (1979), doi:10.1121/1.382599.
    // Mirror the source in alternating cells of the unfolded rectangular
    // room. With an odd reflection count, the extra bounce occurs on
    // the low wall for negative cells and the high wall for positive cells.
    struct Image { double squared, gain; };
    static std::vector<Image> images(Axis axis,double reach) {
        std::vector<Image> result;
        const int limit=int(std::ceil(reach/axis.length));
        for (int cell=-limit;cell<=limit;++cell) {
            const auto count=std::abs(cell);
            const int lowCount=(count+(cell<0))/2;
            const double position=cell*axis.length+(count%2 ? axis.length-axis.source : axis.source);
            const double delta=position-axis.listener;
            const double gain=std::pow(axis.lowWall,lowCount)*std::pow(axis.highWall,count-lowCount);
            result.push_back({delta*delta,gain});
        }
        return result;
    }

    struct Filter {
        FFTSetup setup=vDSP_create_fftsetup(transformBits,kFFTRadix2);
        std::vector<float> real,imag;
        size_t first=tailFrames;

        Filter():real(transformSize),imag(transformSize) {
            if (!setup) return;
            const auto direct=std::hypot(xAxis.source-xAxis.listener,yAxis.source-yAxis.listener,
                                         zAxis.source-zAxis.listener);
            const auto reach=direct+tailFrames/framesPerMetre;
            const auto xs=images(xAxis,reach),ys=images(yAxis,reach),zs=images(zAxis,reach);
            for (auto x:xs) for (auto y:ys) for (auto z:zs) {
                const auto squared=x.squared+y.squared+z.squared;
                const auto retained=x.gain*y.gain*z.gain;
                if (retained==1 || squared>=reach*reach) continue; // direct sound is mixed separately
                const auto distance=std::sqrt(squared);
                const auto delay=(distance-direct)*framesPerMetre;
                const auto frame=size_t(delay);
                const auto fraction=delay-frame;
                const auto gain=retained*direct/distance;
                first=std::min(first,frame);
                real[frame]+=float(gain*(1-fraction));
                real[frame+1]+=float(gain*fraction);
            }
            // Positive image weights otherwise accumulate a spurious DC
            // component. Reject it only on the reflections, then taper the
            // quiet end of the finite integration window to zero.
            const auto blend=-std::expm1(-2*std::numbers::pi*dcHz/sampleRate);
            double slow=0,residual=0;
            for (size_t i=first;i<=tailFrames;++i) {
                slow+=blend*(real[i]-slow);
                const auto value=real[i]-slow;
                residual+=blend*(value-residual);
                const auto remaining=tailFrames-i;
                const auto envelope=remaining>=taper ? 1. : (1-std::cos(std::numbers::pi*remaining/taper))/2;
                real[i]=float((value-residual)*envelope/transformSize);
            }
            DSPSplitComplex bins{real.data(),imag.data()};
            vDSP_fft_zip(setup,&bins,1,transformBits,FFT_FORWARD);
        }
        Filter(const Filter&)=delete;
        Filter& operator=(const Filter&)=delete;
        ~Filter() { if (setup) vDSP_destroy_fftsetup(setup); }
    };

public:
    std::vector<float> render(std::span<const float> pcm) const {
        if (pcm.empty()) return {};
        for (auto v:pcm) if (!std::isfinite(v) || std::abs(v)>fullScale) return {};
        std::vector<float> output;
        output.reserve(pcm.size()+tailFrames);
        output.insert(output.end(),pcm.begin(),pcm.end());
        output.resize(pcm.size()+tailFrames);
        const auto onset=std::find_if(pcm.begin(),pcm.end(),[](auto v){return v!=0;});
        if (onset==pcm.end()) return output;
        static const Filter room;
        if (!room.setup) return {};
        // Linear overlap-add convolution. Scratch space stays bounded as
        // recordings grow. Scaling for the inverse FFT is in the filter.
        std::vector<float> real(transformSize),imag(transformSize);
        DSPSplitComplex bins{real.data(),imag.data()};
        for (size_t start=onset-pcm.begin();start<pcm.size();start+=blockSize) {
            const auto count=std::min(blockSize,pcm.size()-start);
            std::copy_n(pcm.data()+start,count,real.data());
            std::fill(real.begin()+count,real.end(),0);
            std::fill(imag.begin(),imag.end(),0);
            vDSP_fft_zip(room.setup,&bins,1,transformBits,FFT_FORWARD);
            for (size_t i=0;i<transformSize;++i) {
                const auto a=real[i],b=imag[i];
                real[i]=a*room.real[i]-b*room.imag[i];
                imag[i]=a*room.imag[i]+b*room.real[i];
            }
            vDSP_fft_zip(room.setup,&bins,1,transformBits,FFT_INVERSE);
            for (size_t i=room.first;i<count+tailFrames;++i) output[start+i]+=real[i];
        }
        // Leave quiet material at its original gain. Apply a single trim
        // only if summing the paths would otherwise overload the output.
        float peak=0;
        for (auto v:output) peak=std::max(peak,std::abs(v));
        if (peak>fullScale) for (auto& v:output) v*=limitedPeak/peak;
        return output;
    }
};
using ListeningRoom=ImageSourceRoom<studioRoom>;
using ListeningHall=ImageSourceRoom<hallRoom>;
} // namespace viewer::audio
