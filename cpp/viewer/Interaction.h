#pragma once
#import <Cocoa/Cocoa.h>
@class Viewport;

// Uses the resolved model in memory for the entire drag, including coast-down.
@interface Interaction : NSObject
- (instancetype)initWithViewport:(Viewport *)view readout:(NSTextField *)label;
- (void)load:(NSDictionary *)model;
- (void)reset:(id)sender;
- (NSDictionary *)pose;
@property(nonatomic,readonly) BOOL active;
@end
