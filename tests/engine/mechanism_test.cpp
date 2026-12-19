#include "cad/mechanism.hpp"
#include "cad/chamber.hpp"

#include <cmath>
#include <iostream>
#include <limits>
#include <numbers>
#include <source_location>
#include <stdexcept>

namespace {
using namespace cad;
using namespace cad::literals;
using namespace cad::mechanism;
constexpr Material metal{.density=2700_kg_m3, .friction=0.15};
constexpr auto side=20_mm, half=side/2;
constexpr double settle=0.30, distanceTolerance=30e-6, velocityTolerance=1e-3, angleTolerance=0.002;
constexpr double nanValue=std::numeric_limits<double>::quiet_NaN();
constexpr auto mismatch="Unexpected 3D mechanism result";
constexpr auto badInput="Accepted invalid mechanism input";
constexpr auto passed="Mechanism passed: 3D contact, cutouts, free fall, momentum, oblique hinge and slide, spring return, closed gas, pressure and vent traces";
constexpr Vec3 gravity{0,0,-9.81};
constexpr chamber::Spec air{
    .bore=0.020, .initialLength=0.040, .pressure=200000, .backPressure=100000,
    .gamma=1.4, .temperature=300
};
constexpr double pistonArea=std::numbers::pi*air.bore*air.bore/4;
constexpr double firstVolume=pistonArea*air.initialLength;
constexpr double pulseEnergy=2, pulseTime=0.125;
constexpr double gasTolerance=1e-11, derivativeStep=1e-7, derivativeTolerance=1e-6;
constexpr double traceInterval=0.002, ramStroke=0.030, pilotLift=0.002;
constexpr cad::air::Outlet monitorGrid{{0,0,0.1},{0,0,1},0.003,7,9,true};
constexpr double snapshotTolerancePa=0.01;
enum AirChannel : unsigned { pressurePa, vx, vy, vz, density, channelCount };
constexpr qev::Spec ports{
    .pilot=1,.cylinder=0,.supply=air.pressure,.inletBore=0.003,.ventBore=0.003,.exhaustBore=0.010,
    .maxLipGap=0.0005,.lipStiffness=20000,.discharge=0.7
};

void check(bool condition, std::source_location where=std::source_location::current()) {
    if (condition) return;
    std::cerr << where.function_name() << " line " << where.line() << '\n';
    throw std::runtime_error(mismatch);
}
void near(double actual,double expected,double tolerance=distanceTolerance,
          std::source_location where=std::source_location::current()) {
    if (std::abs(actual-expected)<=tolerance) return;
    std::cerr << actual << " vs " << expected << '\n';
    check(false,where);
}
template<typename F> void rejects(F fn) {
    try { fn(); } catch (const std::invalid_argument&) { return; }
    throw std::runtime_error(badInput);
}
Solid3D cube(Length x={},Length y={},Length z={}) {
    return b::rect(side,side).extrude(side).material(metal).at(x,y,z-half);
}
BodyId ground(AssemblyBuilder& builder) {
    const auto base=builder.add(cube(-100_mm));
    builder.constrain(Mate::fix(base));
    return base;
}

void adiabaticChamber() {
    chamber::Gas gas{air};
    near(gas.volume,firstVolume,gasTolerance);
    near(gas.force,pistonArea*(air.pressure-air.backPressure),gasTolerance);
    near(gas.stiffness,air.gamma*air.pressure*pistonArea/air.initialLength,gasTolerance);
    gas.advance(-derivativeStep,0);
    const double compressed=gas.force;
    gas.advance(derivativeStep,0);
    near((compressed-gas.force)/(2*derivativeStep),air.gamma*air.pressure*pistonArea/air.initialLength,derivativeTolerance);

    // The change in internal energy accounts for work on both the piston
    // and the backing gas. Integrate the actual force along the stroke.
    constexpr int steps=2048;
    constexpr double increment=air.initialLength/steps, workTolerance=1e-6;
    gas.advance(0,0);
    double work=0;
    for (int i=1;i<=steps;++i) {
        const auto oldForce=gas.force;
        gas.advance(i*increment,pulseTime/steps);
        work+=increment*(oldForce+gas.force)/2;
    }
    near(gas.volume,2*firstVolume,gasTolerance);
    near(gas.pressure/air.pressure,std::pow(2.,-air.gamma),gasTolerance);
    near(gas.temperature/air.temperature,std::pow(2.,1-air.gamma),gasTolerance);
    check(gas.force<0 && gas.stiffness>0);
    const double gasWork=(air.pressure*firstVolume-gas.pressure*gas.volume)/(air.gamma-1);
    near(work+air.backPressure*(gas.volume-firstVolume),gasWork,workTolerance);
    gas.advance(-air.initialLength/2,pulseTime);
    near(gas.pressure/air.pressure,std::pow(2.,air.gamma),gasTolerance);
    gas.advance(0,pulseTime);
    near(gas.pressure,air.pressure,gasTolerance);
    near(gas.temperature,air.temperature,gasTolerance);
    check(gas.heatAdded==0);
}

void heatedChamber() {
    auto spec=air;
    spec.heatJ=pulseEnergy;
    spec.heatDuration=pulseTime;
    chamber::Gas fixed{spec};
    fixed.advance(0,pulseTime/2);
    near(fixed.heatAdded,pulseEnergy/2,gasTolerance);
    fixed.advance(0,pulseTime);
    fixed.advance(0,pulseTime);
    near(fixed.heatAdded,pulseEnergy,gasTolerance);
    near((fixed.pressure-spec.pressure)*firstVolume/(spec.gamma-1),pulseEnergy,gasTolerance);
    near(fixed.temperature/spec.temperature,fixed.pressure/spec.pressure,gasTolerance);

    // Crossing the end of the pulse in a single call splits the interval
    // into heated and adiabatic segments at the corresponding piston pose.
    chamber::Gas whole{spec}, split{spec};
    whole.advance(spec.initialLength,2*pulseTime);
    split.advance(spec.initialLength/2,pulseTime);
    split.advance(spec.initialLength,pulseTime);
    near(whole.pressure/split.pressure,1,gasTolerance);

    // For gamma=3/2, linear expansion V/V0=1+u, the exact weighted
    // heat fraction is the integral of 6u(1-u) sqrt(1+u) on [0,1].
    spec.gamma=1.5;
    constexpr double integral=(88-32*std::numbers::sqrt2)/35;
    constexpr int coarse=32, fine=2*coarse;
    constexpr double expectedRatio=4, ratioTolerance=0.02;
    auto error=[&](int intervals) {
        chamber::Gas gas{spec};
        for (int i=1;i<=intervals;++i)
            gas.advance(spec.initialLength*i/intervals,pulseTime/intervals);
        const double weighted=(gas.pressure*gas.volume*std::numbers::sqrt2-spec.pressure*firstVolume)/(spec.gamma-1);
        return std::abs(weighted/pulseEnergy-integral);
    };
    near(error(coarse)/error(fine),expectedRatio,ratioTolerance);
}

void invalidChamber() {
    using chamber::Spec;
    for (auto field:{&Spec::bore,&Spec::initialLength,&Spec::pressure,&Spec::backPressure,
                     &Spec::gamma,&Spec::temperature,&Spec::heatJ,&Spec::heatDuration}) {
        auto bad=air;
        bad.*field=nanValue;
        rejects([&] { (void)chamber::Gas{bad}; });
        bad.*field=-1;
        rejects([&] { (void)chamber::Gas{bad}; });
    }
    auto bad=air;
    bad.gamma=1;
    rejects([&] { (void)chamber::Gas{bad}; });
    bad=air;
    bad.heatJ=pulseEnergy;
    rejects([&] { (void)chamber::Gas{bad}; });
    chamber::Gas gas{air};
    rejects([&] { gas.advance(-air.initialLength,pulseTime); });
    rejects([&] { gas.advance(nanValue,pulseTime); });
    rejects([&] { gas.advance(0,nanValue); });
    rejects([&] { gas.advance(0,-pulseTime); });
    near(gas.pressure,air.pressure,gasTolerance);
}

void gasTrace() {
    AssemblyBuilder builder;
    const auto anchor=ground(builder), piston=builder.add(cube());
    const Link ram{.kind=Kind::Slide,.a=anchor,.b=piston,.axis={0,0,1},.upper=ramStroke,.chamber=air};
    const Config sealed{.joints={ram}};
    System control(builder.build(),sealed), measured(builder.build(),sealed);
    std::vector<GasSample> trace;
    const auto& reference=control.step(traceInterval).joints.front();
    const auto& result=measured.step(traceInterval,trace).joints.front();
    check(result.position==reference.position && result.speed==reference.speed && result.pressure==reference.pressure);
    check(trace.size()>1 && trace.back().seconds==traceInterval && trace.back().pressure==result.pressure);
    double previous=0;
    for (const auto& sample:trace) {
        check(sample.joint==0 && sample.seconds>previous && sample.ventFlow==0);
        check(std::isnan(sample.exteriorPa));
        check(sample.pressure>0 && sample.pressure<=air.pressure);
        previous=sample.seconds;
    }
    check(trace.front().pressure>trace.back().pressure);

    // Reverse the usual cylinder/pilot order and reuse the same buffer.
    const auto shuttle=builder.add(cube(40_mm));
    const Link pilot{.kind=Kind::Slide,.a=anchor,.b=shuttle,.axis={0,0,1},.lower=-pilotLift,.chamber=air};
    System valve(builder.build(),Config{.joints={ram,pilot},.quickExhaust=ports});
    valve.setSupply(false);
    const auto& vented=valve.step(traceInterval,trace);
    check(!trace.empty() && trace.size()%2==0 && trace.back().seconds==traceInterval);
    previous=0;
    double mass=0;
    for (std::size_t i=0;i<trace.size();i+=2) {
        const auto& a=trace[i];
        const auto& b=trace[i+1];
        check(a.joint==ports.cylinder && a.ventFlow==0 && b.joint==ports.pilot);
        check(std::isnan(a.exteriorPa) && std::isnan(b.exteriorPa));
        check(a.seconds==b.seconds && b.seconds>previous);
        mass+=b.ventFlow*(b.seconds-previous);
        previous=b.seconds;
    }
    check(mass>0 && trace.back().pressure==vented.joints[ports.pilot].pressure);
    near(mass/traceInterval,vented.quickExhaust->ventFlow,derivativeTolerance);

    // Put the outlet away from the moving parts and start with a charged
    // cylinder and a vented pilot. The wave must reach the open boundary
    // between snapshots. Observing it must leave the full field unchanged.
    auto unloaded=pilot;
    unloaded.chamber->pressure=air.backPressure;
    const Config discharge{.joints={ram,unloaded},.quickExhaust=ports,.outlet=monitorGrid};
    System dry(builder.build(),discharge), mic(builder.build(),discharge);
    dry.setSupply(false);
    mic.setSupply(false);
    const auto& unobserved=*dry.step(traceInterval).air;
    const auto& observed=*mic.step(traceInterval,trace).air;
    check(unobserved.field==observed.field && unobserved.transportSteps==observed.transportSteps);
    bool heard=false;
    for (const auto& sample:trace) {
        if (sample.joint!=ports.pilot) check(std::isnan(sample.exteriorPa));
        else {
            check(std::isfinite(sample.exteriorPa));
            if (sample.seconds<traceInterval && sample.exteriorPa>snapshotTolerancePa) heard=true;
        }
    }
    check(heard && trace.back().joint==ports.pilot);
    // Independent check against the published x-fastest field. A corner
    // exposes multiple faces. The back plane does not count towards the mic.
    unsigned count=0;
    double sum=0;
    const auto width=observed.grid.width,depth=observed.grid.depth;
    for (unsigned z=0;z<depth;++z) for (unsigned y=0;y<width;++y) for (unsigned x=0;x<width;++x) {
        const auto index=channelCount*(x+width*(y+width*z));
        if (observed.field[index+density]<=0) continue;
        const auto faces=(x==0 || x+1==width)+(y==0 || y+1==width)+(z+1==depth);
        count+=faces;
        sum+=faces*(observed.field[index+pressurePa]-observed.ambient);
    }
    check(count>0);
    near(trace.back().exteriorPa,sum/count,snapshotTolerancePa);
}

void cutout() {
    // Three identical bodies fall together. One strikes the rim and another
    // passes through the hole with the same trajectory as the outside body.
    constexpr auto height=60_mm, rim=32_mm, outside=90_mm;
    constexpr double beforeHit=0.05, afterHit=0.13;
    AssemblyBuilder builder;
    const auto plate=b::rect(100_mm,100_mm).cut(b::rect(30_mm,30_mm)).extrude(6_mm).material(metal).on(-6_mm);
    const auto support=builder.addGroup({cube(-90_mm),plate});
    builder.constrain(Mate::fix(support));
    const auto through=builder.add(cube(0_mm,0_mm,height));
    const auto resting=builder.add(cube(rim,0_mm,height));
    const auto falling=builder.add(cube(outside,0_mm,height));
    System world(builder.build(),Config{.gravity=gravity});
    const auto& airborne=world.step(beforeHit);
    check(airborne.contacts.empty());
    near(airborne.bodies[falling].velocity.z,gravity.z*beforeHit,velocityTolerance);
    const auto& state=world.step(afterHit);
    const auto& body=state.bodies[resting];
    near(body.translation.z,(half-height).si);
    near(norm(body.velocity),0,velocityTolerance);
    near(norm(state.bodies[support].translation),0);
    near(state.bodies[through].translation.z,state.bodies[falling].translation.z);
    check(state.bodies[through].translation.z < -height.si);
    check(state.contacts.size()==1);
    const auto& c=state.contacts.front();
    check((c.a==support && c.childA==1 && c.b==resting && c.childB==0) ||
          (c.b==support && c.childB==1 && c.a==resting && c.childA==0));
    near(std::abs(c.normal.z),1,angleTolerance);
    near(c.point.z,0);
    world.reset();
    near(norm(world.state().bodies[resting].translation),0);
    check(world.state().contacts.empty());
}

void clearance(Length obstacleZ) {
    // The same X sweep must stop at the near face or pass below the obstacle.
    constexpr auto start=-40_mm, goal=35_mm;
    AssemblyBuilder builder;
    const auto anchor=ground(builder);
    const auto obstacle=builder.add(cube(0_mm,0_mm,obstacleZ));
    builder.constrain(Mate::fix(obstacle));
    const auto moving=builder.add(cube(start));
    const Link track{Kind::Slide,anchor,moving,{1,0,0},{},0,0.10};
    System world(builder.build(),Config{.joints={track}});
    world.grab(moving,{start.si,0,0});
    world.drag({goal.si,0,0});
    const auto& state=world.step(settle);
    const bool hit=obstacleZ<side;
    near(state.joints.front().position,((hit ? -side : goal)-start).si);
    check(state.contacts.empty()!=hit);
    if (hit) {
        const auto& contact=state.contacts.front();
        near(std::abs(contact.normal.x),1,angleTolerance);
        near(contact.point.x,-half.si);
    }
}

void momentum() {
    // No joints or contact list. A free body strikes a second one along Z.
    constexpr double launchTime=0.003, coast=0.05;
    AssemblyBuilder builder;
    const auto striker=builder.add(cube());
    const auto target=builder.add(cube(0_mm,0_mm,40_mm));
    System world(builder.build(),{});
    world.grab(striker,{});
    world.drag({0,0,0.035});
    const auto& start=world.step(launchTime);
    const auto speed=start.bodies[striker].velocity.z;
    check(speed>0 && start.contacts.empty());
    world.release();
    const auto& end=world.step(coast);
    check(end.bodies[target].velocity.z>0);
    near(end.bodies[striker].velocity.z+end.bodies[target].velocity.z,speed,velocityTolerance);
    check(end.bodies[striker].translation.z-end.bodies[target].translation.z<=side.si+distanceTolerance);
}

void inclinedSlide() {
    constexpr double limit=0.035, rate=200, damping=3;
    const Vec3 axis{0,1,1};
    const auto unit=axis/norm(axis);
    AssemblyBuilder builder;
    const auto anchor=ground(builder), moving=builder.add(cube());
    const Link track{Kind::Slide,anchor,moving,axis,{},0,limit,damping,rate};
    System world(builder.build(),Config{.joints={track}});
    world.grab(moving,{});
    world.drag(unit*0.030);
    const auto& held=world.step(settle);
    const auto spring=held.joints.front();
    check(spring.position>0.020 && spring.position<0.030);
    near(norm(held.bodies[moving].translation-unit*spring.position),0);
    near(spring.springForce,-rate*spring.position);
    world.drag(unit*0.050);
    near(world.step(settle).joints.front().position,limit);
    world.release();
    near(world.step(settle).joints.front().position,0);
}

void obliqueHinge() {
    constexpr double angle=0.35, limit=0.7;
    constexpr Vec3 pivot{0.020,0.010,0.030}, grip{0.020,0.010,0.080}, axis{1,1,0};
    const auto unit=axis/norm(axis);
    const auto goal=[&](double radians) {
        resolver::Pose transform{pivot,resolver::Quaternion::fromRotationVector(unit*radians)};
        return transform.apply(grip-pivot);
    };
    AssemblyBuilder builder;
    const auto anchor=ground(builder), moving=builder.add(cube(20_mm,10_mm,80_mm));
    const Link hinge{Kind::Hinge,anchor,moving,axis,pivot,-limit,limit};
    System world(builder.build(),Config{.joints={hinge}});
    world.grab(moving,grip);
    world.drag(goal(angle));
    const auto& state=world.step(settle);
    near(state.joints.front().position,angle,angleTolerance);
    const auto& pose=state.bodies[moving];
    const resolver::Pose transformed{pose.translation,pose.rotation};
    near(norm(transformed.apply(pivot)-pivot),0);
    near(norm(transformed.apply(grip)-goal(angle)),0);
    world.drag(goal(2*limit));
    near(world.step(settle).joints.front().position,limit,angleTolerance);
    world.reset();
    near(world.state().joints.front().position,0,angleTolerance);
    rejects([&] { world.grab(anchor,{}); });
    rejects([&] { world.drag({0,0,nanValue}); });
    rejects([&] { world.step(0); });
    rejects([&] { world.step(nanValue); });
    auto invalid=hinge;
    invalid.axis={};
    rejects([&] { System bad(builder.build(),Config{.joints={invalid}}); });
}
} // namespace

int main() {
    adiabaticChamber();
    heatedChamber();
    invalidChamber();
    gasTrace();
    cutout();
    clearance(0_mm);
    clearance(24_mm);
    momentum();
    inclinedSlide();
    obliqueHinge();
    std::cout << passed << '\n';
}
