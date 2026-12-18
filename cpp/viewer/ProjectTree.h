#pragma once
#import <Cocoa/Cocoa.h>

// The project owns the file hierarchy. Each model has a separate
// assembly tree and solver session. All file actions use relative names.
@interface ProjectTree : NSView
@property(nonatomic,readonly,copy) NSString *root;
@property(nonatomic,readonly,copy) NSString *activeFile;
@property(nonatomic,copy) void (^chooseProject)(void);
@property(nonatomic,copy) void (^openModel)(NSString *relative);
@property(nonatomic,copy) void (^editSource)(NSString *relative);
@property(nonatomic,copy) void (^reportError)(NSString *message);
@property(nonatomic,copy) void (^heightChanged)(CGFloat height);
- (instancetype)initWithWidth:(CGFloat)width;
- (BOOL)openFolder:(NSString *)path;
- (NSString *)relativeFile:(NSString *)absolute;
- (NSString *)resolveModel:(NSString *)relative;
- (void)showModel:(NSString *)relative;
- (void)refresh:(id)sender;
- (BOOL)ownsFocus:(NSResponder *)responder;
@end
