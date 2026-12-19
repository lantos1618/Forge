#pragma once
#import <Cocoa/Cocoa.h>

namespace ui {
constexpr CGFloat choiceTop=23, choiceLine=25;
NSString *readable(NSString *key, BOOL integer);
}

@interface Sidebar : NSView
@end

@interface PaneDivider : NSView
@property(nonatomic) BOOL leading;
@property(nonatomic,copy) void (^resize)(CGFloat);
@end

@interface ChoiceButton : NSButton
@end

@interface ChoiceGrid : Sidebar
@property(nonatomic) NSInteger selectedSegment;
@property(nonatomic) BOOL enabled;
@property(nonatomic,copy) void (^choose)(NSInteger);
- (instancetype)initWithLabels:(NSArray<NSString *> *)labels title:(NSString *)title;
- (CGFloat)layoutWidth:(CGFloat)width;
- (NSButton *)selectedButton;
@end

@interface ParameterRow : Sidebar
@property(nonatomic,strong) ChoiceGrid *choices;
@end
