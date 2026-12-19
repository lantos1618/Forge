#pragma once
#import <Cocoa/Cocoa.h>
#include "Camera.hpp"
@class Viewport;

// The playback frame owns the entire volume. Inspection is local to the
// viewer, even while a new solver step is outstanding or a bake is paused.
@interface SlicePanel : NSView
@property(nonatomic,copy) void (^alignCamera)(viewer::View direction);
- (instancetype)initWithViewport:(Viewport *)viewport width:(CGFloat)width;
- (void)matchCamera:(NSInteger)preset;
- (void)configure:(NSDictionary *)volume;
// Initial scenes and bakes use base64 strings. Live updates carry NSData.
- (void)displayData:(id)encoded;
- (void)displayData:(id)encoded peak:(float)peak;
@end
