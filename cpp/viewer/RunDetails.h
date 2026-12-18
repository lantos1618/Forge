#pragma once
#import <Cocoa/Cocoa.h>

// A read-only projection of the same retained samples as the playhead.
@interface RunDetails : NSView
@property(nonatomic,copy) void (^seek)(double ms);
@property(nonatomic,copy) void (^resized)(void);
@property(nonatomic,readonly) NSIndexSet *changes;
+ (CGFloat)rulerOffset;
- (void)load:(NSArray<NSDictionary *> *)samples controls:(NSArray<NSDictionary *> *)controls;
- (void)keepReferenceFrom:(NSUInteger)index;
- (void)showIndex:(NSInteger)index time:(double)ms end:(double)endMs;
@end
