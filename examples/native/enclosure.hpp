#pragma once

#include "cad/engine.hpp"

#include <stdexcept>
#include <vector>

namespace cad::example {
using namespace cad::literals;

inline constexpr Material aluminium6061{
    .density=2700_kg_m3, .youngsModulus=68.9_GPa, .poissonsRatio=0.33,
    .yieldStrength=276_MPa, .friction=0.42, .restitution=0.20, .color=0xa8b5c2,
};
inline constexpr Material rubber{
    .density=950_kg_m3, .youngsModulus=50_MPa, .poissonsRatio=0.48,
    .yieldStrength=15_MPa, .friction=0.85, .restitution=0.60, .damping=1.30, .color=0x109888,
};

struct Settings {
    Length width = 80_mm, height = 50_mm, thickness = 3_mm;
    Length holeRadius = 2_mm, travel = 20_mm;
};

inline constexpr Length frameBorder = 10_mm;
inline constexpr TagId mountTag = tagId("enclosure.mounts");
inline constexpr Force drive = 45_N;
inline constexpr Length release = 18_mm;
inline constexpr Time frameStep = 1_ms, duration = 1.5_s;
inline constexpr int substeps = 4;
inline constexpr int ticks = static_cast<int>(duration / frameStep);
inline constexpr Length barLength = 24_mm, barWidth = 8_mm;
inline constexpr Length thinnest = 0.5_mm, initialThickness = 4_mm, thickest = 8_mm;
inline constexpr double minimumSafetyFactor = 2.5;
inline constexpr unsigned optimizationResolution = 4;
inline constexpr auto noFeasibleStop = "No feasible stop within the thickness bounds";

struct EnclosureModel {
    Assembly root;
    BodyId frame, cover, leftBracket, rightBracket;
    FeatureRef frameMounts;
    JointId coverSlide;
};

inline EnclosureModel buildEnclosure(const Settings& s = {}) {
    const auto mounts = b::circle(s.holeRadius)
        .grid(2,2,s.width-frameBorder,s.height-frameBorder).tagged(mountTag);
    const auto opening = b::rect(s.width-2*frameBorder,s.height-2*frameBorder);
    const auto frame = b::rect(s.width,s.height).cut(opening).cut(mounts)
        .extrude(s.thickness).material(aluminium6061);
    const auto slot = b::rect(16_mm,4_mm).round(2_mm);
    const auto plate = opening.cut(slot.at(0_mm,-8_mm)).extrude(s.thickness).material(aluminium6061);
    const auto handle = b::rect(24_mm,8_mm).add(b::circle(4_mm).at(12_mm,0_mm).symX())
        .extrude(6_mm).material(rubber).at(0_mm,4_mm).on(plate.top());
    const auto bracket = b::poly({{0,0},{30,0},{30,5},{5,5},{5,30},{0,30}})
        .cut(b::circle(1.5_mm).at(2.5_mm,15_mm)).extrude(4_mm).material(aluminium6061);

    AssemblyBuilder builder;
    const auto base = builder.add(frame);
    const auto cover = builder.addGroup({plate,handle});
    const auto left = builder.add(bracket);
    const auto right = builder.add(bracket.flipX());
    builder.constrain(Mate::fix(base));
    for (auto id : {left,right}) {
        const auto side = id == left ? Face::Left : Face::Right;
        builder.constrain(Mate::flush(id,Face::Back,base,Face::Front));
        builder.constrain(Mate::flush(id,side,base,side));
        builder.constrain(Mate::flush(id,Face::Bottom,base,Face::Bottom));
        builder.addJoint(Joint::fixed(base,id));
    }
    // The plate's back edge tracks the frame and its underside sits on top.
    // These two planes leave just the guide's X translation free.
    builder.constrain(Mate::coplanar(cover,Face::Back,base,Face::Back));
    builder.constrain(Mate::flush(cover,Face::Bottom,base,Face::Top));
    const auto slide = builder.addJoint(Joint::slide(base,cover,{
        .axis=Axis::X, .limits={0_mm,s.travel}, .damping=0.35_Ns_m, .spring={80_N_m,30_mm},
    }));
    return {builder.build(),base,cover,left,right,mounts.ref(),slide};
}

// Sample the drive at each outer tick, then latch it off at the release point.
inline physics::SlideState runSlide(physics::Slide slider) {
    bool driving = true;
    for (int i=0; i<ticks; ++i) {
        const auto& state = slider.step(frameStep,driving ? drive : 0_N,substeps);
        if (state.position >= release || state.peakReactionForce > 0_N) driving = false;
    }
    return slider.state();
}

struct StopDesign {
    Length thickness;
    Mass mass;
    double safetyFactor;
    int evaluations;
};

// A separate rectangular stop takes the sampled peak reaction as a static
// axial load. Its thickness cannot change the moving cover's inertia.
inline StopDesign optimizeStop(Force peak) {
    const auto massAt = [](Length thickness) {
        return aluminium6061.density*barLength*barWidth*thickness;
    };
    int evaluations = 0;
    const auto margin = [&](Length t) {
        ++evaluations;
        return fea::solveBar(barLength,barWidth,t,aluminium6061,peak,optimizationResolution).safetyFactor;
    };
    const auto best = opt::optimizeNelderMead({
        .lower={thinnest.si}, .upper={thickest.si}, .initial={initialThickness.si},
        .penalizedObjective=[&](const std::vector<double>& x) {
            const Length t{x.front()};
            const double factor = margin(t);
            // Any feasible mass is cheaper than an infeasible design.
            if (factor < minimumSafetyFactor)
                return massAt(thickest).si * (1 + (minimumSafetyFactor-factor)/minimumSafetyFactor);
            return massAt(t).si;
        },
    });
    const Length thickness{best.front()};
    const auto factor = margin(thickness);
    if (factor < minimumSafetyFactor) throw std::runtime_error(noFeasibleStop);
    return {thickness,massAt(thickness),factor,evaluations};
}

} // namespace cad::example
