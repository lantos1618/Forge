#pragma once
#import <Cocoa/Cocoa.h>

// File-defined panels reuse real input rows and native mechanism tools.
// A column can scroll independently when the graph or editor needs space.
@interface PlaybackWidgets : NSScrollView
@property(class,nonatomic,readonly) CGFloat panelWidth;
@property(nonatomic,copy) void (^resized)(void);
- (instancetype)initInCanvas:(NSView *)canvas right:(BOOL)right;
- (void)clearPanels;
- (void)addPanel:(NSString *)title rows:(NSArray<NSView *> *)rows;
- (CGFloat)arrangeFrom:(CGFloat)top above:(CGFloat)bottom avoiding:(NSRect)graph;
@end
