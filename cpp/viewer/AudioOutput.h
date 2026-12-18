#pragma once
#import <AVFAudio/AVFAudio.h>
#include "LiveAudio.hpp"
#include <mach/mach_time.h>

namespace viewer::audio {
constexpr AVAudioChannelCount monoChannels=1;

// Source owns its immutable clip or live ring until the device releases
// the render block. No allocation, locks or Objective-C on that thread.
inline AVAudioEngine *connectOutput(std::shared_ptr<Clip> clip,std::shared_ptr<Queue> queue,float gain=1) {
    if (bool(clip)==bool(queue)) return nil;
    @try {
        auto engine=[AVAudioEngine new];
        auto device=[engine.outputNode outputFormatForBus:0];
        if (!device.channelCount || !device.sampleRate) return nil;
        auto format=[[AVAudioFormat alloc] initStandardFormatWithSampleRate:sampleRate channels:monoChannels];
        auto source=[[AVAudioSourceNode alloc] initWithFormat:format renderBlock:
            ^OSStatus(BOOL *silence,const AudioTimeStamp *timestamp,AVAudioFrameCount frames,AudioBufferList *buffers) {
                auto data=static_cast<float *>(buffers->mBuffers[0].mData);
                if (clip) {
                    const auto host=(timestamp->mFlags & kAudioTimeStampHostTimeValid) && timestamp->mHostTime
                        ? timestamp->mHostTime : mach_absolute_time();
                    *silence=clip->pull(data,frames,host)==0;
                } else *silence=queue->pull(data,frames)==0;
                return noErr;
            }];
        [engine attachNode:source];
        [engine connect:source to:engine.mainMixerNode format:format];
        engine.mainMixerNode.outputVolume=gain;
        return [engine startAndReturnError:nil] ? engine : nil;
    } @catch (NSException *exception) {
        // A missing system audio component can throw during node creation.
        return nil;
    }
}
} // namespace viewer::audio
