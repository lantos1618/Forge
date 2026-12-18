#pragma once
#import <Cocoa/Cocoa.h>
#include <span>

@interface SpectrumView : NSView
- (instancetype)initInCanvas:(NSView *)canvas;
- (void)resetLive:(BOOL)live;
- (void)appendPCM:(std::span<const float>)samples;
- (void)showWav:(NSData *)wav;
- (void)seekToMs:(double)ms;
@property(nonatomic,readonly) double peakHz;
@end
