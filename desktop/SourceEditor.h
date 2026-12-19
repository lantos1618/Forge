#pragma once
#import <Cocoa/Cocoa.h>

// The host owns the pane and calls confirmClose before removing it.
// Previews use an immutable snapshot. Only an explicit save writes to disk.
@interface SourceEditor : NSView
@property(nonatomic,copy,readonly) NSString *path;
@property(nonatomic,readonly,getter=isDirty) BOOL dirty;
@property(nonatomic,copy) void (^preview)(NSString *source);
@property(nonatomic,copy) void (^closePane)(void);
- (instancetype)initWithPath:(NSString *)path saved:(void (^)(NSString *path))saved;
- (void)focus;
- (BOOL)confirmClose;
- (NSString *)sourceText;
- (void)showPreviewStatus:(NSString *)message;
- (void)showModelError:(NSString *)message;
@end
