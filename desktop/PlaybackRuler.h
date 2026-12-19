#pragma once
#import <Cocoa/Cocoa.h>

// All timestamps are absolute elapsed milliseconds, including a rolling
// history window. The transport decides how to seek and whether to pause.
@interface PlaybackRuler : NSView
// A static load sweep uses the same scrubber in newtons, including seek callbacks.
@property(nonatomic) BOOL loadAxis;
// Benchmarks may use a dimensionless time coordinate rather than SI units.
@property(nonatomic) BOOL dimensionlessAxis;
@property(nonatomic,copy) void (^seek)(double targetMs);
// Optional discrete navigation. A fixed percentage can land between
// neighbouring samples and round back to the same value indefinitely.
@property(nonatomic,copy) BOOL (^stepSample)(BOOL forward);
- (void)showStart:(double)startMs end:(double)endMs current:(double)ms;
@end
