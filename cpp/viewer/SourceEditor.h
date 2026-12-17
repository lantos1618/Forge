#pragma once
#import <Cocoa/Cocoa.h>

// Own one editor per path until NSWindowWillCloseNotification. Save As
// moves this editor to a new file and leaves the original on disk.
@interface SourceEditor : NSWindowController
@property(nonatomic,copy,readonly) NSString *path;
@property(nonatomic,readonly,getter=isDirty) BOOL dirty;
- (instancetype)initWithPath:(NSString *)path saved:(void (^)(NSString *path))saved;
- (void)showModelError:(NSString *)message;
@end
