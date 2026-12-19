#pragma once
#import "Schema.h"
#include <simd/simd.h>

namespace viewer::study {
// The primary chamber supplies the internal microphone. Camera gain
// references the centre of the heads for a multi-cylinder study.
struct Chamber {
    simd_float3 base,axis;
    float length,radius;
    double pressure,temperature;
    simd_float3 head() const { return base+length*axis; }
    simd_float3 centre() const { return base+length*axis/2; }
};

inline Chamber chamber(NSDictionary *row) {
    auto xyz=[](NSArray *v) -> simd_float3 {
        return {[v[0] floatValue],[v[1] floatValue],[v[2] floatValue]};
    };
    return {xyz(row[field::baseM]),xyz(row[field::axis]),[row[field::lengthM] floatValue],
            [row[field::radiusM] floatValue],[row[field::pressurePa] doubleValue],[row[field::temperature] doubleValue]};
}
inline simd_float3 listenerOrigin(NSDictionary *sample,bool inside) {
    NSArray<NSDictionary *> *chambers=sample[field::chambers];
    if (!chambers.count) {
        NSArray *gas=sample[field::gas];
        const auto length=[gas[1] floatValue];
        return {0,0,[gas[0] floatValue]+(inside ? length/2 : length)};
    }
    if (inside) return chamber(chambers.firstObject).centre();
    simd_float3 sum{};
    for (NSDictionary *row in chambers) sum+=chamber(row).head();
    return sum/float(chambers.count);
}
}
