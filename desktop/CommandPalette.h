#pragma once
#import <Cocoa/Cocoa.h>

// A transient overlay. Searching never invokes a command or evaluates a model.
enum class PaletteFile { Model, Current, Asset };
@interface CommandPalette : NSView
@property(nonatomic,copy) void (^openFile)(NSString *relative, BOOL edit);
- (void)addAction:(NSString *)title group:(NSString *)group icon:(NSString *)icon
         shortcut:(NSString *)key run:(dispatch_block_t)run;
- (void)addFile:(NSString *)relative kind:(PaletteFile)kind;
- (void)presentInWindow:(NSWindow *)window;
- (void)filesReady;
- (BOOL)handleKey:(NSEvent *)event;
- (void)dismiss;
@end
