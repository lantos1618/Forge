#pragma once
#import <Cocoa/Cocoa.h>

// The menu items supply the playback multipliers as positive NSNumbers.
// Dragging interpolates between presets and sends the same target/action.
@interface RatePicker : NSPopUpButton
@property(nonatomic,readonly) BOOL dragging;
@property(nonatomic) BOOL showsTarget;
// Initialisation and model changes select silently. Only gestures send actions.
- (void)loadPresets;
- (void)selectMultiplier:(double)value;
@end
