#pragma once
#import <Cocoa/Cocoa.h>

// The timeline addresses actual solver samples. Playback may skip frames,
// but stepping and export always refer to the same recorded state.
@interface MotionBar : NSView
@property(nonatomic,copy) void (^seek)(NSDictionary *sample);
@property(nonatomic,copy) void (^design)(void);
@property(nonatomic,copy) BOOL (^advance)(double milliseconds, double audioRate);
@property(nonatomic,copy) void (^restart)(void);
@property(nonatomic,copy) void (^edit)(NSInteger controlIndex, double value);
@property(nonatomic,readonly) NSInteger sampleIndex;
@property(nonatomic,readonly) NSDictionary *sample;
@property(nonatomic,readonly) BOOL vectors;
@property(nonatomic,readonly) BOOL gas;
@property(nonatomic,readonly) BOOL live;
- (instancetype)initInCanvas:(NSView *)canvas;
- (void)load:(NSArray<NSDictionary *> *)samples;
- (void)loadMotion:(NSDictionary *)motion;
- (void)loadMotion:(NSDictionary *)motion controls:(NSArray<NSDictionary *> *)controls;
- (void)updateLive:(NSDictionary *)sample done:(BOOL)done;
- (void)pause;
- (BOOL)handleKey:(NSEvent *)event;
@end
