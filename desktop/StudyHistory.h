#pragma once
#import "Schema.h"

namespace viewer::transport {

// Live solver frames share a mutable sequence with RunDetails and the ruler.
// Bakes and static load sweeps keep the worker's original immutable sequence.
class StudyHistory {
    static constexpr NSUInteger maxFrames=600, maxGeometryBytes=48*1024*1024;
    NSMutableArray<NSDictionary *> *frames=nil;
    NSUInteger bytes=0;

    static NSUInteger geometryBytes(NSDictionary *sample) {
        NSDictionary *mesh=sample[field::replacement];
        return [mesh[field::triangles] length]+[mesh[field::edges] length]+[mesh[field::stressRatios] length]
               + [sample[field::volumeData] length];
    }
    static NSDictionary *pose(NSDictionary *sample,NSDictionary *checkpoint) {
        if (!checkpoint && !sample[field::audioPCM]) return sample;
        // PCM and chamber traces already belong to the audio clocks.
        NSMutableDictionary *frame=[sample mutableCopy];
        if (sample[field::audioPCM]) {
            [frame removeObjectForKey:field::audioPCM];
            [frame removeObjectForKey:field::physicalPCM];
            [frame removeObjectForKey:field::sourcesPCM];
            [frame removeObjectForKey:field::chamberTrace];
        }
        if (checkpoint) frame[field::checkpoint]=checkpoint;
        return frame;
    }
public:
    NSArray<NSDictionary *> *load(NSArray<NSDictionary *> *samples,NSDictionary *checkpoint,bool rolling) {
        frames=rolling ? [samples mutableCopy] : nil;
        if (frames.count && checkpoint) frames[0]=pose(frames.firstObject,checkpoint);
        bytes=0;
        for (NSDictionary *sample in frames) bytes+=geometryBytes(sample);
        return frames ?: samples;
    }
    bool rolling() const { return frames!=nil; }
    NSUInteger count() const { return frames.count; }

    // The worker can revoke older checkpoints before we reach either local
    // limit. Return the number of probe checkpoints to discard on both clocks.
    NSUInteger append(NSDictionary *sample,NSDictionary *checkpoint) {
        [frames addObject:pose(sample,checkpoint)];
        bytes+=geometryBytes(sample);
        const auto oldest=[checkpoint[field::oldest] unsignedLongLongValue];
        const auto before=frames.count;
        while (frames.count>1 && (frames.count>maxFrames || bytes>maxGeometryBytes ||
               [frames.firstObject[field::checkpoint][field::checkpointID] unsignedLongLongValue]<oldest)) {
            bytes-=geometryBytes(frames.firstObject);
            [frames removeObjectAtIndex:0];
        }
        return before-frames.count;
    }
    NSUInteger indexOf(NSNumber *checkpoint) const {
        return [frames indexOfObjectPassingTest:^BOOL(NSDictionary *frame,NSUInteger,BOOL *) {
            return [checkpoint isEqual:frame[field::checkpoint][field::checkpointID]];
        }];
    }
    void truncateAfter(NSUInteger index) {
        while (frames.count>index+1) {
            bytes-=geometryBytes(frames.lastObject);
            [frames removeLastObject];
        }
    }
    void keepLatest() {
        if (!frames.count) return;
        [frames removeObjectsInRange:NSMakeRange(0,frames.count-1)];
        bytes=geometryBytes(frames.lastObject);
    }
};
}
