#pragma once
#import <Cocoa/Cocoa.h>

// The timeline addresses actual solver samples. Playback may skip frames,
// but stepping and export always refer to the same recorded state.
@interface MotionBar : NSView
@property(nonatomic,copy) void (^seek)(NSDictionary *sample);
@property(nonatomic,copy) void (^design)(void);
@property(nonatomic,readonly) NSInteger sampleIndex;
@property(nonatomic,readonly) NSDictionary *sample;
- (instancetype)initInCanvas:(NSView *)canvas;
- (void)load:(NSArray<NSDictionary *> *)samples;
- (void)pause;
- (BOOL)handleKey:(NSEvent *)event;
@end
