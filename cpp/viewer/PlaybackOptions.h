#pragma once
#import <Foundation/Foundation.h>

// These identifiers form the wire contract with PlaybackControl in TypeScript.
// A missing list preserves automatic capability detection for older models.
namespace viewer::playback {
inline NSString *const details=@"details", *const peak=@"peak", *const spark=@"spark";
inline NSString *const vectors=@"vectors", *const pressure=@"pressure", *const thermal=@"thermal";
inline NSString *const audio=@"audio", *const spectrum=@"spectrum", *const capture=@"capture", *const stress=@"stress";
inline NSString *const left=@"left", *const right=@"right";
inline NSString *const sliceWidget=@"slice";
inline NSString *const gasWidget=@"gas", *const motionWidget=@"motion", *const stressWidget=@"stress";

inline bool allows(NSArray<NSString *> *controls, NSString *feature) {
    return !controls || [controls containsObject:feature];
}
} // namespace viewer::playback
