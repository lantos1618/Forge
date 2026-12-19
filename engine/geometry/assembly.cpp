#include "cad/assembly.hpp"

#include <cmath>
#include <limits>
#include <stdexcept>
#include <utility>

namespace cad {
namespace {
constexpr auto invalidAxis = "Unknown local slide axis";
constexpr auto invalidFace = "Unknown support plane";
constexpr auto invalidBody = "Body ID does not identify an assembly body";
constexpr auto invalidGroup = "A body needs at least one solid and a finite positive mass";
constexpr auto invalidPair = "Expected two different assembly bodies";
constexpr auto invalidMate = "Unknown assembly mate";
constexpr auto invalidJoint = "Unknown joint type";
constexpr auto notSlide = "Requested joint is not a slide";
constexpr auto disconnected = "Slide requires a grounded guide and an independent moving body";
constexpr auto tooLarge = "No available assembly identifiers";
constexpr auto invalidPoses = "Expected one pose per assembly body";

Vec3 direction(Axis axis) {
    switch (axis) {
        case Axis::X: return {1, 0, 0};
        case Axis::Y: return {0, 1, 0};
        case Axis::Z: return {0, 0, 1};
        case Axis::NegX: return {-1, 0, 0};
        case Axis::NegY: return {0, -1, 0};
        case Axis::NegZ: return {0, 0, -1};
    }
    throw std::invalid_argument(invalidAxis);
}

struct Plane { Vec3 point, normal; };
Plane supportPlane(const Solid3D& solid, Face face) {
    const auto [lo, hi] = solid.bounds();
    const auto mid = (lo + hi) / 2;
    switch (face) {
        case Face::Left:   return {{lo.x, mid.y, mid.z}, direction(Axis::NegX)};
        case Face::Right:  return {{hi.x, mid.y, mid.z}, direction(Axis::X)};
        case Face::Back:   return {{mid.x, lo.y, mid.z}, direction(Axis::NegY)};
        case Face::Front:  return {{mid.x, hi.y, mid.z}, direction(Axis::Y)};
        case Face::Bottom: return {{mid.x, mid.y, lo.z}, direction(Axis::NegZ)};
        case Face::Top:    return {{mid.x, mid.y, hi.z}, direction(Axis::Z)};
    }
    throw std::invalid_argument(invalidFace);
}

physics::Slide makeSlide(const SlideOptions& options, const Material& moving,
                         Vec3 axis, double movingMass) {
    return physics::Slide({
        .mass = Mass{movingMass},
        .minLimit = options.limits.min, .maxLimit = options.limits.max,
        .springRate = options.spring.rate, .springFreeLen = options.spring.freeLength,
        .damping = options.damping,
        .restitution = moving.restitution, .friction = moving.friction, .axis = axis,
    });
}
} // namespace

Joint Joint::fixed(BodyId anchor, BodyId payload) { return {Kind::Fixed, anchor, payload}; }
Joint Joint::slide(BodyId guide, BodyId moving, SlideOptions options) {
    return {Kind::Slide, guide, moving, options};
}
Mate Mate::fix(BodyId body) { return {Kind::Fix, body}; }
Mate Mate::flush(BodyId a, Face fa, BodyId b, Face fb, std::size_t ca, std::size_t cb) {
    return {Kind::Flush, a, b, fa, fb, ca, cb};
}
Mate Mate::coplanar(BodyId a, Face fa, BodyId b, Face fb, std::size_t ca, std::size_t cb) {
    return {Kind::Coplanar, a, b, fa, fb, ca, cb};
}

double Assembly::mass() const {
    double kg = 0;
    for (const auto& body : bodies_) kg += body.massKg;
    if (!std::isfinite(kg)) throw std::overflow_error(invalidGroup);
    return kg;
}
double Assembly::mass(BodyId id) const { return bodies_.at(id).massKg; }
const std::vector<Solid3D>& Assembly::solids(BodyId id) const { return bodies_.at(id).children; }
const Joint& Assembly::joint(JointId id) const { return joints_.at(id); }

resolver::Result Assembly::resolve() {
    if (poses.size() != bodies_.size()) throw std::invalid_argument(invalidPoses);
    return resolver::solve(poses, constraints);
}

physics::Slide Assembly::slide(JointId id) const {
    if (poses.size() != bodies_.size()) throw std::invalid_argument(invalidPoses);
    const auto& guide = joint(id);
    if (guide.kind != Joint::Kind::Slide) throw std::invalid_argument(notSlide);

    // Welds form rigid components. Traverse each once, even when there are
    // redundant fixed joints, and include all payload inertia in the slide.
    std::vector<std::vector<BodyId>> adjacent(bodies_.size());
    for (const auto& link : joints_) {
        if (link.kind != Joint::Kind::Fixed) continue;
        adjacent[link.bodyA].push_back(link.bodyB);
        adjacent[link.bodyB].push_back(link.bodyA);
    }
    std::vector<bool> seen(bodies_.size());
    auto component = [&](BodyId start) {
        std::vector<BodyId> queue{start};
        seen[start] = true;
        bool anchored = false;
        double kg = 0;
        for (std::size_t i = 0; i < queue.size(); ++i) {
            const auto body = queue[i];
            anchored |= poses[body].fixed;
            kg += mass(body);
            for (const auto other : adjacent[body]) {
                if (seen[other]) continue;
                seen[other] = true;
                queue.push_back(other);
            }
        }
        return std::pair{anchored, kg};
    };
    if (!component(guide.bodyA).first || seen[guide.bodyB]) throw std::invalid_argument(disconnected);
    const auto [anchored, kg] = component(guide.bodyB);
    if (anchored) throw std::invalid_argument(disconnected);
    const auto axis = poses[guide.bodyA].rotate(direction(guide.options.axis));
    return makeSlide(guide.options, solids(guide.bodyB).front().material(), axis, kg);
}

BodyId AssemblyBuilder::add(Solid3D solid) { return addGroup({std::move(solid)}); }
BodyId AssemblyBuilder::addGroup(std::vector<Solid3D> solids) {
    if (assembly_.bodies_.size() > std::numeric_limits<BodyId>::max())
        throw std::length_error(tooLarge);
    double kg = 0;
    for (const auto& solid : solids) kg += solid.massProperties().mass;
    if (!std::isfinite(kg) || kg <= 0) throw std::invalid_argument(invalidGroup);
    const auto id = static_cast<BodyId>(assembly_.bodies_.size());
    assembly_.bodies_.push_back({std::move(solids), kg});
    assembly_.poses.emplace_back();
    return id;
}

void AssemblyBuilder::constrain(Mate mate) {
    if (mate.bodyA >= assembly_.poses.size()) throw std::invalid_argument(invalidBody);
    if (mate.kind == Mate::Kind::Fix) {
        assembly_.poses[mate.bodyA].fixed = true;
        return;
    }
    if (mate.kind != Mate::Kind::Flush && mate.kind != Mate::Kind::Coplanar)
        throw std::invalid_argument(invalidMate);
    if (mate.bodyA == mate.bodyB || mate.bodyB >= assembly_.poses.size())
        throw std::invalid_argument(invalidPair);
    const auto a = supportPlane(assembly_.solids(mate.bodyA).at(mate.childA), mate.faceA);
    const auto b = supportPlane(assembly_.solids(mate.bodyB).at(mate.childB), mate.faceB);
    const bool flush = mate.kind == Mate::Kind::Flush;
    assembly_.constraints.push_back({
        flush ? resolver::Kind::flush : resolver::Kind::coplanar, mate.bodyA, mate.bodyB,
        a.point, a.normal, b.point, b.normal,
    });
}

JointId AssemblyBuilder::addJoint(Joint joint) {
    if (joint.bodyA == joint.bodyB || joint.bodyA >= assembly_.poses.size() ||
        joint.bodyB >= assembly_.poses.size()) throw std::invalid_argument(invalidPair);
    if (joint.kind == Joint::Kind::Slide) {
        makeSlide(joint.options, assembly_.solids(joint.bodyB).front().material(),
                  direction(joint.options.axis), assembly_.mass(joint.bodyB));
    } else if (joint.kind != Joint::Kind::Fixed) {
        throw std::invalid_argument(invalidJoint);
    }
    if (assembly_.joints_.size() > std::numeric_limits<JointId>::max())
        throw std::length_error(tooLarge);
    const auto id = static_cast<JointId>(assembly_.joints_.size());
    assembly_.joints_.push_back(joint);
    return id;
}
Assembly AssemblyBuilder::build() const { return assembly_; }
} // namespace cad
