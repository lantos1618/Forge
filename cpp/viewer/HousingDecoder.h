#pragma once
#import <Foundation/Foundation.h>
#include "HousingRadiation.hpp"

namespace viewer::audio {
namespace shellField {
inline NSString *const shell=@"housing", *const radius=@"radiusMM", *const thickness=@"thicknessMM";
inline NSString *const length=@"lengthMM", *const cap=@"capMM", *const damping=@"dampingRatio";
inline NSString *const material=@"capMaterial", *const density=@"densityKgM3", *const young=@"youngPa", *const poisson=@"poisson";
inline constexpr double mmPerMetre=1000;
}
inline Housing readHousing(NSDictionary *record) {
    using namespace shellField;
    NSDictionary *values=record[shell];
    if (!values) return {};
    auto solid=[](NSDictionary *v) {
        return Solid{[v[density] doubleValue],[v[young] doubleValue],[v[poisson] doubleValue]};
    };
    return {[values[radius] doubleValue]/mmPerMetre,[values[thickness] doubleValue]/mmPerMetre,
            [values[length] doubleValue]/mmPerMetre,[values[cap] doubleValue]/mmPerMetre,
            [values[damping] doubleValue],solid(values),solid(values[material] ?: values)};
}
} // namespace viewer::audio
