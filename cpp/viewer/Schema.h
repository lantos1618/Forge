#pragma once
#import <Foundation/Foundation.h>

// Property names in the model worker's response.
namespace field {
inline NSString *const tools = @"tools", *const toolID = @"id", *const label = @"label", *const scope = @"scope";
inline NSString *const part = @"part", *const data = @"data", *const message = @"message", *const extension = @"extension";
inline NSString *const parts = @"parts", *const path = @"path", *const color = @"color";
inline NSString *const triangles = @"triangles", *const edges = @"edges", *const grams = @"grams";
inline NSString *const motion = @"motion", *const names = @"names", *const offset = @"offset";
inline NSString *const axis = @"axis", *const samples = @"samples", *const velocity = @"velocity";
inline NSString *const spring = @"springN", *const stop = @"stopN";
inline NSString *const controls = @"controls", *const key = @"key", *const value = @"value";
inline NSString *const options = @"options", *const unit = @"unit", *const coils = @"coils";
inline NSString *const min = @"min", *const max = @"max", *const error = @"error";
inline NSString *const hasPhysics = @"hasPhysics", *const mm = @"mm", *const ms = @"ms", *const peak = @"peakN";
}
