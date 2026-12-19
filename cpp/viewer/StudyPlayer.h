#pragma once
#import <Cocoa/Cocoa.h>
@class Viewport;

// The timeline addresses actual solver samples. Playback may skip frames,
// but stepping and export always refer to the same recorded state.
@interface StudyPlayer : NSView
@property(nonatomic,weak) Viewport *viewport;
@property(nonatomic,copy) void (^seek)(NSDictionary *sample);
@property(nonatomic,copy) BOOL (^advance)(double milliseconds, double audioRate);
@property(nonatomic,copy) void (^restart)(void);
@property(nonatomic,readonly) BOOL canRestart;
- (void)restartRun;
@property(nonatomic,copy) void (^resumeHere)(NSNumber *checkpoint);
@property(nonatomic,copy) void (^paused)(void);
@property(nonatomic,copy) void (^panelsChanged)(void);
@property(nonatomic,copy) void (^edit)(NSInteger controlIndex, double value);
@property(nonatomic,readonly) NSInteger sampleIndex;
@property(nonatomic,readonly) NSDictionary *sample;
@property(nonatomic,readonly) BOOL vectors;
@property(nonatomic,readonly) BOOL gas;
@property(nonatomic,readonly) BOOL thermal;
@property(nonatomic,readonly) BOOL live;
@property(nonatomic,readonly) BOOL reviewing;
@property(nonatomic,readonly) BOOL restoring;
@property(nonatomic,readonly) NSNumber *selectedCheckpoint;
- (NSNumber *)beginRestorePlaying:(BOOL)play;
- (void)finishRestore:(NSNumber *)accepted;
- (void)goToLatest;
- (void)clearHistory;
// The workspace hosts the mode switch even before the first bake.
@property(nonatomic,readonly) NSSegmentedControl *runMode;
- (instancetype)initInCanvas:(NSView *)canvas;
- (void)setPlaybackControls:(NSArray<NSString *> *)controls;
- (void)load:(NSArray<NSDictionary *> *)samples;
- (void)loadMotion:(NSDictionary *)motion;
- (void)loadMotion:(NSDictionary *)motion controls:(NSArray<NSDictionary *> *)controls;
- (void)loadMotion:(NSDictionary *)motion controls:(NSArray<NSDictionary *> *)controls checkpoint:(NSDictionary *)checkpoint;
- (void)updateLive:(NSDictionary *)sample done:(BOOL)done;
- (void)updateLive:(NSDictionary *)sample done:(BOOL)done checkpoint:(NSDictionary *)checkpoint;
- (BOOL)playing;
- (void)play;
- (void)pause;
- (BOOL)handleKey:(NSEvent *)event;
@end
