#pragma once
#import <Foundation/Foundation.h>

// A session owns a single model process. Call and receive on the main thread.
@interface ModelSession : NSObject
- (instancetype)initWithModel:(NSString *)absolutePath receive:(void (^)(NSDictionary *))receive;
- (void)update:(NSDictionary<NSString *, NSNumber *> *)patch reset:(BOOL)reset solved:(BOOL)solved;
- (void)execute:(NSString *)tool part:(NSInteger)part sample:(NSInteger)sample pose:(NSDictionary *)pose completion:(void (^)(NSDictionary *))completion;
- (void)stop;
@end
