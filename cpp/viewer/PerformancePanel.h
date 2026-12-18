#pragma once
#import <Cocoa/Cocoa.h>

@interface PerformancePanel : NSView
- (instancetype)initInCanvas:(NSView *)canvas;
- (void)loadMotion:(NSDictionary *)motion;
// Main thread. Use the actual drawable presentation time in host seconds.
- (void)framePresented:(double)atSeconds;
// Called once per new solver result delivered to the viewer.
- (void)solvedIn:(double)ms;
@end
