#pragma once
#import <Foundation/Foundation.h>

// A session owns a single model process. Call and receive on the main thread.
@interface ModelSession : NSObject
- (instancetype)initWithModel:(NSString *)absolutePath receive:(void (^)(NSDictionary *))receive;
- (void)update:(NSDictionary<NSString *, NSNumber *> *)patch reset:(BOOL)reset solved:(BOOL)solved;
- (void)previewSource:(NSString *)source path:(NSString *)path;
- (void)previewSource:(NSString *)source path:(NSString *)path resumeFrom:(NSNumber *)checkpoint;
- (void)restore:(NSNumber *)checkpoint values:(NSDictionary *)patch;
// Sent on the next accepted physics tick, including release (nil).
- (void)setCrankTarget:(NSNumber *)degrees;
// Refuse a tick while another request is in flight. Never queue elapsed time.
- (BOOL)advanceMilliseconds:(double)milliseconds audioRate:(double)rate;
- (void)execute:(NSString *)tool part:(NSInteger)part sample:(NSInteger)sample pose:(NSArray *)pose completion:(void (^)(NSDictionary *))completion;
- (void)stop;
@end
