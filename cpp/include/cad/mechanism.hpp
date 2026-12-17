#pragma once

namespace cad::mechanism {

// Two grounded coordinates in the XY plane. Geometry is in world metres
// at angle = travel = 0. The follower is rigidly attached to the hinge.
struct Point { double x{}, y{}; };

struct Config {
    Point pivot{}, roller{}, boxMin{}, boxMax{};
    double radius{};                     // m
    double inertia{}, mass{};            // about hinge, kg m²; slider, kg
    double minAngle{}, maxAngle{};       // rad, positive counterclockwise
    double minTravel{}, maxTravel{};     // m, positive along world X
    double springRate{}, restTravel{};   // N/m, m at zero spring force
    double slideDamping{}, hingeDamping{}; // N s/m, N m s/rad
    double friction{};                   // Coulomb coefficient at the patch
    bool contactEnabled{true};           // false for disjoint Z intervals
    double grabStiffness{1200};          // N/m
    double grabMaxForce{35};             // N
};

struct State {
    double angle{}, angularVelocity{}, travel{}, velocity{};
    double springForce{};                 // instantaneous, along +X
    double contactForce{}, contactTorque{}; // mean normal N, total torque on hinge N m
    double gap{};                         // signed XY clearance in m
    double grabTorque{};                  // mean pointer torque on hinge N m
};

class System {
public:
    explicit System(Config config);
    // Attach to the current world position of a point on the rotating body.
    // Moving the target applies a compliant force, never a direct pose change.
    void grab(Point world);
    void drag(Point target);
    void release();
    void reset();
    State step(double seconds);
    [[nodiscard]] State state() const { return state_; }

private:
    Config config_;
    State state_;
    Point localGrab_{}, target_{};
    bool held_{};
};

} // namespace cad::mechanism
