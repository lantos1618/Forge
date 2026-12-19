#pragma once
#import <Cocoa/Cocoa.h>
#include "LiveAudio.hpp"
#include <span>
#include <vector>

namespace viewer::audio {
std::vector<float> decodeWav(NSData *wav);
}

@interface SpectrumView : NSView
- (instancetype)initInCanvas:(NSView *)canvas;
- (CGFloat)transportXForWidth:(CGFloat)width expanded:(BOOL)expanded;
- (void)positionAboveTransport:(NSRect)transport expanded:(BOOL)expanded;
- (void)resetLive:(BOOL)live;
- (void)appendPCM:(std::span<const float>)samples;
- (void)showRecording:(viewer::audio::Recording)recording history:(BOOL)history;
- (void)showVelocity:(std::span<const double>)timesMs values:(std::span<const double>)velocities;
- (void)showModes:(NSArray<NSNumber *> *)frequenciesHz label:(NSString *)label;
- (void)showUnavailable:(NSString *)reason;
- (void)seekToMs:(double)ms;
@property(nonatomic,copy) NSString *sourceLabel;
@property(nonatomic) BOOL listenerTime;
@property(nonatomic,copy) void (^seek)(double ms);
@property(nonatomic,copy) void (^moved)(void);
@property(nonatomic,readonly) double peakHz;
@end
