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
- (void)seekToMs:(double)ms;
@property(nonatomic,copy) NSString *sourceLabel;
@property(nonatomic,copy) void (^seek)(double ms);
@property(nonatomic,readonly) double peakHz;
@end
