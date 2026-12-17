#pragma once
#include "cad/assembly.hpp"
#include <memory>

namespace cad::mechanism {

// All quantities are SI. Axes and pivots refer to the resolved world pose.
enum class Kind { Hinge, Slide, Fixed };
struct Link {
    Kind kind{};
    BodyId a{}, b{};
    Vec3 axis{}, pivot{};
    double lower{}, upper{}, damping{}, stiffness{}, rest{};
};
struct Config {
    Vec3 gravity{};
    std::vector<Link> joints;
};

struct BodyState {
    // Rigid transform FROM the initial resolved world mesh, not the COM.
    Vec3 translation{};
    resolver::Quaternion rotation{};
    Vec3 velocity{}, angularVelocity{};
};
struct JointState { double position{}, speed{}, springForce{}; };
struct Contact {
    BodyId a{}, b{};
    std::size_t childA{}, childB{};
    Vec3 point{}, normal{};
    double depth{};
};
struct State {
    std::vector<BodyState> bodies;
    std::vector<JointState> joints;
    std::vector<Contact> contacts;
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
private:
    struct World;
    std::unique_ptr<World> world_;
};
} // namespace cad::mechanism
