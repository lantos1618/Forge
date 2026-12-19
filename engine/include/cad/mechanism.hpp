#pragma once
#include "cad/assembly.hpp"
#include "cad/coil.hpp"
#include "cad/chamber.hpp"
#include "cad/qev.hpp"
#include "cad/air.hpp"
#include <limits>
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
    std::optional<qev::Spec> quickExhaust{};
    std::optional<air::Outlet> outlet{};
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
struct GasSample {
    double seconds{}; // End of substep relative to this step() call
    std::size_t joint{};
    double pressure{}; // Absolute Pa at the end of the substep
    double ventFlow{}; // Mean pilot vent flow in kg/s, zero for all other joints
    // Mean gauge pressure on open sides and top of the exterior air grid.
    // Only the pilot carries the reading. Missing samples differ from silence.
    double exteriorPa=std::numeric_limits<double>::quiet_NaN();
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
struct ValveState {
    bool supplying{};
    double inletFlow{}, ventFlow{}, transferFlow{}, exhaustFlow{}; // kg/s
    double lipGap{}, pilotMass{}, cylinderMass{}; // m, kg, kg
    double peakVentFlow{}, peakExhaustFlow{}; // kg/s since pilot selector changed
};
struct State {
    std::vector<BodyState> bodies;
    std::vector<JointState> joints;
    std::vector<Contact> contacts;
    std::vector<CoilState> coils;
    std::optional<ValveState> quickExhaust{};
    std::optional<air::State> air{};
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
    void setSupply(bool supplying);
    void setSupplyPressure(double pascals);
    const State& step(double seconds);
    // Replace trace with one sample per chamber in joint order after each
    // mechanical substep (or completed coupled Metal batch).
    const State& step(double seconds, std::vector<GasSample>& trace);
    const State& state() const;
    const coil::Result& coilProperties(std::size_t index) const;
private:
    const State& advance(double seconds, std::vector<GasSample>* trace);
    struct World;
    std::unique_ptr<World> world_;
};
} // namespace cad::mechanism
