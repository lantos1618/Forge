#pragma once
#import "Schema.h"
#include <cmath>

namespace viewer::readouts {
inline NSString *const measurement=@"%@ %.*f", *const withUnit=@"%@ %@", *const separator=@"   ·   ";
inline NSString *const lineBreak=@"\n";
inline constexpr NSInteger maxDigits=6;
inline constexpr NSUInteger perRow=4;

// Legacy providers and guided slides can omit metadata. Display only
// measurements supplied by the worker, regardless of how a pose was drawn.
inline NSArray<NSDictionary *> *defaults() {
    static NSArray *const fields=@[
        @{field::readoutKey:field::pressure,field::label:@"Pressure",field::unit:@"bar abs",field::digits:@2},
        @{field::readoutKey:field::temperature,field::label:@"Temperature",field::unit:@"K",field::digits:@0},
        @{field::readoutKey:field::load,field::label:@"Load",field::unit:@"N",field::digits:@1},
        @{field::readoutKey:field::mm,field::label:@"Travel",field::unit:@"mm",field::digits:@3},
        @{field::readoutKey:field::velocity,field::label:@"Velocity",field::unit:@"m/s",field::digits:@3},
        @{field::readoutKey:field::spring,field::label:@"Spring",field::unit:@"N",field::digits:@2},
        @{field::readoutKey:field::stop,field::label:@"Stop",field::unit:@"N",field::digits:@2},
        @{field::readoutKey:field::peak,field::label:@"Peak",field::unit:@"N",field::digits:@2}];
    return fields;
}

// Model code supplies field names and units only. Formatting, separators,
// precision bounds and the treatment of absent fields belong to the host.
inline NSString *format(NSArray<NSDictionary *> *specs,NSDictionary *sample) {
    if (!specs.count) specs=defaults();
    auto lines=[NSMutableArray arrayWithCapacity:specs.count];
    NSString *phase=sample[field::phaseLabel];
    if ([phase isKindOfClass:NSString.class] && phase.length) [lines addObject:phase];
    for (NSDictionary *spec in specs) {
        NSString *key=spec[field::readoutKey], *label=spec[field::label], *unit=spec[field::unit];
        NSNumber *number=key ? sample[key] : nil;
        if (!label.length || ![number isKindOfClass:NSNumber.class]) continue;
        const auto scale=spec[field::multiplier] ? [spec[field::multiplier] doubleValue] : 1;
        const double value=number.doubleValue*scale;
        if (!std::isfinite(value)) continue;
        const NSInteger digits=[spec[field::digits] integerValue];
        if (digits<0 || digits>maxDigits) continue;
        auto text=[NSString stringWithFormat:measurement,label,int(digits),value];
        [lines addObject:unit.length ? [NSString stringWithFormat:withUnit,text,unit] : text];
    }
    if (lines.count<=perRow) return lines.count ? [lines componentsJoinedByString:separator] : nil;
    auto first=[lines subarrayWithRange:NSMakeRange(0,perRow)];
    auto second=[lines subarrayWithRange:NSMakeRange(perRow,lines.count-perRow)];
    return [@[[first componentsJoinedByString:separator],[second componentsJoinedByString:separator]]
        componentsJoinedByString:lineBreak];
}
} // namespace viewer::readouts
