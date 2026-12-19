#pragma once
#import <Cocoa/Cocoa.h>
@class Viewport, PressureBar;

// Uses the resolved model in memory for the entire drag, including coast-down.
@interface MechanismPlayer : NSObject
@property(class,nonatomic,readonly) CGFloat transportHeight;
@property(nonatomic,readonly) NSSegmentedControl *runMode;
@property(nonatomic,readonly) NSArray<NSButton *> *transportButtons;
- (void)layoutSpectrum;
- (void)setPlaybackControls:(NSArray<NSString *> *)controls;
- (BOOL)handleKey:(NSEvent *)event;
- (instancetype)initWithViewport:(Viewport *)view transport:(NSView *)panel readout:(NSTextField *)label title:(NSTextField *)title;
@property(nonatomic,copy) void (^panelsChanged)(void);
- (void)load:(NSDictionary *)model;
- (BOOL)updateLiveFrom:(NSDictionary *)previous to:(NSDictionary *)next;
- (void)resetRun:(id)sender;
- (NSArray *)pose;
@property(nonatomic,readonly) BOOL active;
@property(nonatomic,readonly) BOOL hasValve;
- (void)setSupply:(BOOL)supplying;
@property(nonatomic,readonly) BOOL hasStress;
@property(nonatomic,weak) NSTextField *wireReadout;
@property(nonatomic) BOOL compactStress;
@property(nonatomic,strong) PressureBar *pressureBar;
// Optional per-file panels observe the same solved frame as the viewport.
@property(nonatomic,copy) void (^presentMetrics)(NSDictionary *sample);
- (NSDictionary *)panelSample;
@end
