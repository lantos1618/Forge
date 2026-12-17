#include "cad/coil.hpp"

#include <cmath>
#include <iostream>
#include <limits>
#include <numbers>
#include <source_location>
#include <stdexcept>

namespace {
using namespace cad::coil;
constexpr Spec steel{Method::Beam,0.0007,0.010,10,0.058,200e9,0.3,7850};
constexpr double pi=std::numbers::pi;
constexpr double relativeTolerance=1e-10, quadratureTolerance=1e-6;
constexpr double nearCloseRateTolerance=5e-5, nearCloseStressTolerance=1e-3;
constexpr unsigned refinement=4;
constexpr auto mismatch="Unexpected coil response";
constexpr auto badInput="Invalid coil accepted";
constexpr auto passed="Coil passed: Wahl, spatial beam compliance, clamping, convergence, material and geometry";

void check(bool condition,std::source_location where=std::source_location::current()) {
    if (condition) return;
    std::cerr<<where.function_name()<<" line "<<where.line()<<'\n';
    throw std::runtime_error(mismatch);
}
void near(double actual,double expected,double tolerance=relativeTolerance,
          std::source_location where=std::source_location::current()) {
    check(std::abs(actual-expected)<=std::abs(expected)*tolerance,where);
}
void reject(Spec spec) {
    try { (void)solve(spec); } catch (const std::invalid_argument&) { return; }
    throw std::runtime_error(badInput);
}

void quick() {
    auto s=steel;
    s.method=Method::Quick;
    const auto spring=solve(s);
    const double G=s.youngsModulus/(2*(1+s.poissonsRatio));
    const double d=s.wireDiameter, D=s.meanDiameter, C=D/d;
    const double rate=G*std::pow(d,4)/(8*D*D*D*s.turns);
    const double wahl=(4*C-1)/(4*C-4)+0.615/C;
    const double stress=std::sqrt(3.)*wahl*8*rate*D/(pi*d*d*d);
    near(spring.rate,rate);
    near(spring.peakStressPerMetre,stress);
    near(spring.mass,0.00096474315052102);
    near(spring.solidHeight,0.0077);
    check(spring.inner.size()==samplesPerTurn*s.turns+1 && spring.inner.size()==spring.outer.size());
    for (unsigned i=0;i<spring.inner.size();++i) {
        near(spring.inner[i],stress);
        check(spring.outer[i]>0 && spring.outer[i]<stress);
    }
    s.wireDiameter*=2;
    near(solve(s).rate,16*rate);
    s.meanDiameter*=2;
    near(solve(s).rate,2*rate);
    s.turns*=2;
    near(solve(s).rate,rate);
}

void compliance() {
    namespace beam=cad::coil::detail;
    const beam::Helix h{steel};
    const unsigned intervals=samplesPerTurn*unsigned(steel.turns);
    const auto c=beam::flexibility(h,intervals);
    // Independent axial-load calculation. A centred axial force has constant
    // local tension/sin(alpha), shear/cos(alpha) and moment magnitude R F.
    // Add the transverse shear term to Selig's Eq. 40.
    const double E=steel.youngsModulus, nu=steel.poissonsRatio;
    const double cosAlpha=pi*steel.meanDiameter*steel.turns/h.length, sinAlpha=h.span/h.length;
    const double transverse=(7+6*nu)/(6*(1+nu)*h.shear*h.area);
    const double axial=1/(E*h.area);
    const double torsion=h.radius*h.radius/(h.shear*h.polar);
    const double bending=h.radius*h.radius/(E*h.bending);
    const double axialCompliance=h.length*(sinAlpha*sinAlpha*(axial+bending)
                                         +cosAlpha*cosAlpha*(transverse+torsion));
    near(c[beam::axialIndex][beam::axialIndex],axialCompliance);
    const auto load=beam::clampedReaction(c);
    const beam::Row reactions{load.force.x,load.force.y,load.force.z,load.moment.x,load.moment.y,load.moment.z};
    for (unsigned i=0;i<beam::dofs;++i) {
        double displacement=0;
        for (unsigned j=0;j<beam::dofs;++j) displacement+=c[i][j]*reactions[j];
        check(std::abs(displacement+(i==beam::axialIndex ? 1 : 0))<relativeTolerance);
    }
    const auto spring=solve(steel);
    near(spring.rate,-load.force.z);
    check(spring.rate>1/axialCompliance); // End constraints increase stiffness.
    const auto refined=beam::clampedReaction(beam::flexibility(h,intervals*refinement));
    near(spring.rate,-refined.force.z,quadratureTolerance);
    check(spring.inner.size()==intervals+1 && spring.outer.size()==intervals+1);
    const auto [low,high]=std::minmax_element(spring.inner.begin(),spring.inner.end());
    check(*low>0 && *high>*low);
    near(spring.peakStressPerMetre,*high);
    for (unsigned i=0;i<=intervals;++i) {
        near(spring.inner[i],spring.inner[intervals-i]);
        near(spring.outer[i],spring.outer[intervals-i]);
    }
}

void limitsAndScaling() {
    auto slender=steel;
    slender.wireDiameter=0.0001;
    slender.freeLength=0.00111;
    const auto beam=solve(slender);
    slender.method=Method::Quick;
    const auto close=solve(slender);
    near(beam.rate,close.rate,nearCloseRateTolerance);
    near(beam.peakStressPerMetre,close.peakStressPerMetre,nearCloseStressTolerance);
    for (auto method:{Method::Quick,Method::Beam}) {
        auto s=steel;
        s.method=method;
        const auto basic=solve(s);
        s.youngsModulus*=2;
        const auto stiffer=solve(s);
        near(stiffer.rate,2*basic.rate);
        near(stiffer.peakStressPerMetre,2*basic.peakStressPerMetre);
        near(stiffer.mass,basic.mass);
        s.density*=2;
        const auto heavier=solve(s);
        near(heavier.rate,stiffer.rate);
        near(heavier.mass,2*basic.mass);
    }
}

void invalid() {
    auto s=steel;
    s.freeLength=(s.turns+1)*s.wireDiameter;
    reject(s);
    s=steel;
    s.meanDiameter=s.wireDiameter;
    reject(s);
    s=steel;
    s.method=static_cast<Method>(-1);
    reject(s);
    constexpr double inf=std::numeric_limits<double>::infinity();
    constexpr double nan=std::numeric_limits<double>::quiet_NaN();
    for (double bad:{0.,-1.,nan,inf}) {
        s=steel; s.density=bad; reject(s);
        s=steel; s.youngsModulus=bad; reject(s);
        s=steel; s.wireDiameter=bad; reject(s);
        s=steel; s.meanDiameter=bad; reject(s);
        s=steel; s.freeLength=bad; reject(s);
        s=steel; s.turns=bad; reject(s);
    }
    for (double nu:{-1.,0.5,nan,inf}) { s=steel; s.poissonsRatio=nu; reject(s); }
    for (double turns:{1.5,maxTurns+1.}) { s=steel; s.turns=turns; s.freeLength=2; reject(s); }
}
} // namespace

int main() {
    quick();
    compliance();
    limitsAndScaling();
    invalid();
    std::cout<<passed<<'\n';
}
