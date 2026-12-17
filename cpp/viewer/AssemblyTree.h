#pragma once
#import <Cocoa/Cocoa.h>

@interface AssemblyTree : NSView
@property(nonatomic,copy) void (^pickPart)(NSInteger index);
@property(nonatomic,copy) void (^toggleVisibility)(NSIndexSet *indices);
@property(nonatomic,copy) void (^heightChanged)(CGFloat height);
- (instancetype)initWithWidth:(CGFloat)width parts:(NSArray<NSDictionary *> *)parts;
- (void)refresh:(NSInteger)selected hidden:(NSIndexSet *)hidden;
@end
