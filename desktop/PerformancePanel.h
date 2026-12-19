#pragma once
#import <Cocoa/Cocoa.h>

@interface PerformancePanel : NSView
@property(nonatomic,copy) void (^resized)(void);
- (instancetype)initInCanvas:(NSView *)canvas;
- (void)loadMotion:(NSDictionary *)motion;
// An adaptive mesh may differ between displayed samples, including on seek.
- (void)displayResolution:(NSString *)resolution;
// Main thread. Use the actual drawable presentation time in host seconds.
- (void)framePresented:(double)atSeconds;
// Called once per new solver result delivered to the viewer.
- (void)solvedIn:(double)ms advancedMs:(double)advanced steps:(NSUInteger)steps;
@end
