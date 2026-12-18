#pragma once
#import <Cocoa/Cocoa.h>
@class Viewport, PressureBar;

// Uses the resolved model in memory for the entire drag, including coast-down.
@interface MechanismPlayer : NSObject
@property(class,nonatomic,readonly) CGFloat transportHeight;
@property(nonatomic,readonly) NSSegmentedControl *runMode;
@property(nonatomic,readonly) NSArray<NSButton *> *transportButtons;
- (BOOL)handleKey:(NSEvent *)event;
- (instancetype)initWithViewport:(Viewport *)view readout:(NSTextField *)label title:(NSTextField *)title;
- (void)load:(NSDictionary *)model;
- (BOOL)updateLiveFrom:(NSDictionary *)previous to:(NSDictionary *)next;
- (void)reset:(id)sender;
- (NSArray *)pose;
@property(nonatomic,readonly) BOOL active;
@property(nonatomic,readonly) BOOL hasValve;
- (void)setSupply:(BOOL)supplying;
@property(nonatomic,readonly) BOOL hasStress;
@property(nonatomic,weak) NSTextField *wireReadout;
@property(nonatomic,strong) PressureBar *pressureBar;
@end
