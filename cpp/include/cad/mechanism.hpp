#pragma once
#include "cad/assembly.hpp"
#include "cad/coil.hpp"
#include "cad/chamber.hpp"
#include <optional>
#include <memory>

namespace cad::mechanism {

// All quantities are SI. Axes and pivots refer to the resolved world pose.
enum class Kind { Hinge, Slide, Fixed };
struct Flexure {
    double width{}, thickness{}, length{}, youngsModulus{};
    // Rectangular section, bending about the width axis.
    double rate() const {
        constexpr double rectangleFactor=12;
        return youngsModulus*width*thickness*thickness*thickness/(rectangleFactor*length);
    }
    double fibreStress(double angle) const {
        return youngsModulus*std::abs(angle)*thickness/(2*length);
    }
};
struct Link {
    Kind kind{};
    BodyId a{}, b{};
    Vec3 axis{}, pivot{};
    double lower{}, upper{}, damping{}, stiffness{}, rest{};
    Flexure flexure{};
    std::optional<chamber::Spec> chamber{};
};
struct CompressionSpring {
    BodyId a{}, b{};
    Vec3 start{}, end{};
    coil::Spec wire{};
};
struct Config {
    Vec3 gravity{};
    std::vector<Link> joints;
    std::vector<CompressionSpring> coils;
};

struct BodyState {
    // Rigid transform FROM the initial resolved world mesh, not the COM.
    Vec3 translation{};
    resolver::Quaternion rotation{};
    Vec3 velocity{}, angularVelocity{};
};
struct JointState {
    double position{}, speed{}, springForce{}, springTorque{}, stress{}, peakStress{};
    double pressure{}, temperature{}, volume{}, gasForce{}, heatAdded{};
};
struct Contact {
    BodyId a{}, b{};
    std::size_t childA{}, childB{};
    Vec3 point{}, normal{};
    double depth{};
};
struct CoilState {
    double span{}, compression{}, force{}, stress{}, peakStress{};
    bool bound{};
};
struct State {
    std::vector<BodyState> bodies;
    std::vector<JointState> joints;
    std::vector<Contact> contacts;
    std::vector<CoilState> coils;
};

class System {
public:
    System(Assembly assembly, Config config);
    ~System();
    System(const System&) = delete;
    System &operator=(const System&) = delete;
    void grab(BodyId body, Vec3 world);
    void drag(Vec3 world);
    void release();
    void reset();
    const State& step(double seconds);
    const State& state() const;
    const coil::Result& coilProperties(std::size_t index) const;
private:
    struct World;
    std::unique_ptr<World> world_;
};
} // namespace cad::mechanism
