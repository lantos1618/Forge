#pragma once
#import "HousingDecoder.h"
#import "Schema.h"
#import "SpectrumView.h"
#include "OutletAudio.hpp"

namespace viewer::audio {
enum class StudyListener : NSInteger { Camera, Chamber, Original, Room, Spatial };
inline bool externalMic(StudyListener mic) { return mic==StudyListener::Camera || mic==StudyListener::Room; }
inline constexpr NSUInteger gasComponents=4, gasRadius=2, pointSize=2;
inline constexpr double followPlayback=-1;

inline std::optional<OutletAudio> outletAudio(NSDictionary *motion,bool live) {
    OutletAudio::Locations positions;
    OutletAudio::Tracks tracks{};
    NSArray *sources=motion[field::sourcesM], *waveforms=motion[field::sourcesWav];
    if (sources.count!=positions.size() || (!live && waveforms.count!=tracks.size())) return {};
    for (size_t i=0;i<positions.size();++i) {
        NSArray *xyz=sources[i];
        if (xyz.count!=positions[i].size()) return {};
        for (size_t j=0;j<xyz.count;++j) {
            const double x=[xyz[j] doubleValue];
            if (!std::isfinite(x)) return {};
            positions[i][j]=x;
        }
        if (!live) {
            auto data=[[NSData alloc] initWithBase64EncodedString:waveforms[i] options:0];
            tracks[i]=recorded(decodeWav(data));
            if (!tracks[i] || tracks[i]->pcm.size()!=tracks.front()->pcm.size()) return {};
        }
    }
    return OutletAudio(positions,std::move(tracks));
}

inline bool appendOutlets(OutletAudio& outlets,NSDictionary *sample) {
    NSArray *channels=sample[field::sourcesPCM];
    OutletAudio::Signals signals;
    if (channels.count!=signals.size()) return false;
    NSMutableArray *buffers NS_VALID_UNTIL_END_OF_SCOPE=[NSMutableArray array];
    for (size_t i=0;i<signals.size();++i) {
        auto bytes=[[NSData alloc] initWithBase64EncodedString:channels[i] options:0];
        if (!bytes.length || bytes.length%sizeof(float)) return false;
        [buffers addObject:bytes];
        signals[i]={static_cast<const float *>(bytes.bytes),bytes.length/sizeof(float)};
    }
    return outlets.append([sample[field::physicalStart] doubleValue],signals);
}

// The uniform chamber provides one pressure per solver step. Interpolate
// between those pressures, even when a display tick ends inside a step.
// Store the filter and interpolated endpoint together for branched replay.
struct ChamberProbe {
    viewer::audio::PressureFilter filter;
    viewer::audio::Housing housing;
    viewer::audio::WallSignal wall;
    double pa{};
    void prime(double pressure) {
        pa=pressure;
        filter.reset(pa);
        wall.reset(housing,pa);
    }
    void resize(double radius) {
        if (!housing.valid() || !(radius>0) || radius==housing.radius) return;
        housing.radius=radius;
        wall.reset(housing,pa);
    }
    std::vector<float> render(NSArray<NSNumber *> *trace,double start,double end,std::span<float> camera,
                              double sampleOrigin=followPlayback) {
        const auto count=camera.size();
        std::vector<float> pcm(count);
        if (!(end>start) || !trace.count || trace.count%pointSize) return pcm;
        // One physical sample can span many tiny live advances. Carry the
        // fractional offset forward even on advances that emit no PCM.
        const bool physical=sampleOrigin!=followPlayback;
        const double phase=physical ? std::max(0.,(start-sampleOrigin)*framesPerMs) : 0;
        const double frames=physical ? (end-start)*framesPerMs : double(count);
        // Preserve knots between PCM frames, including a worker block whose
        // last crank sample extends into the next time request.
        if (wall.solver.enabled()) {
            double from=start;
            size_t first=0;
            auto mixTo=[&](double to,double pressure) {
                if (!(to>from)) return;
                const double offset=phase+frames*((from-start)/(end-start));
                const double span=frames*((to-from)/(end-start));
                const auto limit=to>=end ? count : std::min(count,size_t(offset+span+frameTolerance));
                wall.mix(camera.subspan(first,limit-first),offset-first,span,(to-from)/msPerSecond,pressure,1);
                first=limit;
                from=to;
            };
            for (NSUInteger i=0;i<trace.count && from<end;i+=pointSize) {
                const auto time=trace[i].doubleValue;
                const auto pressure=trace[i+1].doubleValue;
                if (time<=from) continue;
                if (time<=end) mixTo(time,pressure);
                else mixTo(end,std::lerp(wall.pa,pressure,(end-from)/(time-from)));
            }
            mixTo(end,wall.pa);
        }
        NSUInteger cursor=0;
        double left=start, right=start, a=pa, b=pa;
        auto at=[&](double ms) {
            while (right<ms && cursor<trace.count) {
                left=right;
                a=b;
                right=trace[cursor++].doubleValue;
                b=trace[cursor++].doubleValue;
            }
            return right>ms ? std::lerp(a,b,(ms-left)/(right-left)) : b;
        };
        for (size_t i=0;i<count;++i) {
            const double time=physical ? std::min(end,sampleOrigin+(i+1)/framesPerMs) : std::lerp(start,end,(i+0.5)/count);
            pcm[i]=filter.sample(at(time));
        }
        pa=at(end);
        return pcm;
    }
};

struct StudyChannel {
    Recording baked;
    std::vector<float> decay;
    History live;
    Recording track() { return baked ? baked : live.snapshot(); }
};

// Both render clocks follow the same physical pressure history. Each
// needs its own filter, wall integrator, seek table and branch state.
struct StudyAudio {
    StudyChannel source,chamber,camera,housingAudio;
    ChamberProbe probe;
    std::deque<ChamberProbe> checkpoints;
    bool hasGas=false, separateHousing=false;
    // Keep the normalized housing monitor independent of the outlet mix.
    // Subtracting a flow signal after limiting could leave it in the mic.
    static void mixExterior(std::span<float> wall,std::span<const float> outside) {
        for (size_t i=0;i<wall.size();++i) wall[i]=std::clamp(wall[i]+outside[i],-1.f,1.f);
    }
    StudyChannel& channel(StudyListener listener) {
        if (listener==StudyListener::Spatial) return separateHousing ? housingAudio : source;
        if (hasGas && listener==StudyListener::Chamber) return chamber;
        if (hasGas && externalMic(listener) && probe.housing.valid()) return camera;
        return source;
    }
    void configure(NSDictionary *motion,NSString *encoded,double scale,bool physical,bool gasAvailable) {
        hasGas=gasAvailable;
        if (encoded.length) {
            NSData *bytes=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
            source.baked=recorded(decodeWav(bytes),scale);
        }
        NSString *tail=motion[field::tailWav];
        if (physical && source.baked && tail.length)
            source.decay=decodeWav([[NSData alloc] initWithBase64EncodedString:tail options:0]);
        if (!hasGas) return;
        NSArray<NSDictionary *> *samples=motion[field::samples];
        probe.housing=readHousing(motion);
        separateHousing=physical && probe.housing.valid() && [motion[field::transient] boolValue]
                        && !motion[field::probePosition];
        probe.prime([[samples.firstObject[field::gas] lastObject] doubleValue]);
        if (!source.baked) {
            checkpoints.push_back(probe);
            return;
        }
        NSArray *trace=motion[field::chamberTrace];
        if (!trace) {
            auto points=[NSMutableArray array];
            for (NSDictionary *sample in samples) {
                [points addObject:sample[field::ms]];
                [points addObject:[sample[field::gas] lastObject]];
            }
            trace=points;
        }
        auto mix=separateHousing ? std::vector<float>(source.baked->pcm.size()) : source.baked->pcm;
        chamber.baked=recorded(probe.render(trace,0,source.baked->endMs(),mix,physical ? 0 : followPlayback),scale);
        if (probe.housing.valid()) {
            if (separateHousing) {
                housingAudio.baked=recorded(mix,scale);
                mixExterior(mix,source.baked->pcm);
            }
            camera.baked=recorded(std::move(mix),scale);
            if (!source.decay.empty()) {
                // Let the existing wall filter settle at its last input.
                // This is an audio tail only, never a solver advance.
                camera.decay=separateHousing ? std::vector<float>(source.decay.size()) : source.decay;
                auto wall=probe.wall;
                const double frames=camera.decay.size();
                wall.mix(camera.decay,0,frames,frames/sampleRate,wall.pa,1);
                if (separateHousing) {
                    housingAudio.decay=camera.decay;
                    mixExterior(camera.decay,source.decay);
                }
            }
        }
    }
    std::span<const float> append(NSDictionary *sample,bool physical,StudyListener listener) {
        NSString *encoded=sample[physical ? field::physicalPCM : field::audioPCM];
        if (!encoded) return {};
        NSData *bytes=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
        if (!bytes || bytes.length%sizeof(float)) return {};
        const std::span chunk{static_cast<const float *>(bytes.bytes),bytes.length/sizeof(float)};
        const double start=[sample[field::audioStart] doubleValue], end=[sample[field::audioEnd] doubleValue];
        if (!(end>start && start>=0 && std::isfinite(end))) return {};
        const auto origin=physical ? std::max(0.,[(sample[field::physicalStart] ?: sample[field::audioStart]) doubleValue]) : start;
        const auto limit=physical ? origin+chunk.size()/framesPerMs : end;
        if (!chunk.empty() && !source.live.append(origin,limit,chunk)) return {};
        if (hasGas) {
            NSArray *trace=sample[field::chamberTrace];
            NSArray *gas=sample[field::gas];
            if (!trace && gas.count==gasComponents) trace=@[sample[field::ms],gas.lastObject];
            if (gas.count==gasComponents) probe.resize([gas[gasRadius] doubleValue]);
            std::vector<float> mix;
            if (separateHousing) mix.resize(chunk.size());
            else if (!chunk.empty()) mix.assign(chunk.begin(),chunk.end());
            auto inside=probe.render(trace,start,end,mix,physical ? origin : followPlayback);
            if (!chunk.empty()) {
                if (separateHousing) {
                    housingAudio.live.append(origin,limit,mix);
                    mixExterior(mix,chunk);
                }
                if (probe.housing.valid()) camera.live.append(origin,limit,mix);
                chamber.live.append(origin,limit,inside);
            }
        }
        if (chunk.empty()) return {};
        return channel(listener).live.lastBlock();
    }
    void saveCheckpoint(NSUInteger dropped,double start) {
        if (hasGas) {
            checkpoints.push_back(probe);
            for (NSUInteger i=0;i<dropped;++i) checkpoints.pop_front();
        }
        discardBefore(start);
    }
    void discardBefore(double ms) {
        for (auto item:{&source,&camera,&chamber,&housingAudio}) item->live.discardBefore(ms);
    }
    void restore(size_t count,double end) {
        for (auto item:{&source,&camera,&chamber,&housingAudio}) item->live.truncate(end+frameTolerance/framesPerMs);
        if (hasGas) {
            while (checkpoints.size()>count) checkpoints.pop_back();
            probe=checkpoints.back();
        }
    }
    void clear() {
        for (auto item:{&source,&camera,&chamber,&housingAudio}) item->live={};
        if (hasGas) checkpoints={probe};
    }
};
}
