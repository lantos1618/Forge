#pragma once
#include "cad/math.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <numbers>
#include <stdexcept>
#include <vector>

namespace cad::coil {
// Open-ended cylindrical helix with round, homogeneous, isotropic wire.
// The seat separation includes half a wire diameter beyond each end centre.
enum class Method { Quick=0, Beam=1 };
struct Spec {
    Method method{};
    double wireDiameter{}, meanDiameter{}, turns{}, freeLength{}; // m, m, count, m
    double youngsModulus{}, poissonsRatio{}, density{};           // Pa, ratio, kg/m³
};
struct Result {
    double rate{}, mass{}, solidHeight{}, peakStressPerMetre{};   // N/m, kg, m, Pa/m
    // Elastic von Mises stress per metre of axial compression. Both traces
    // run from the first seat to the last, including the two end sections.
    std::vector<double> inner, outer;
};

constexpr unsigned samplesPerTurn=24;
constexpr unsigned maxTurns=1024;

namespace detail {
constexpr double pi=std::numbers::pi, turn=2*pi;
constexpr double wahlShear=0.615;
constexpr double innerSide=-1, outerSide=1;
constexpr double gaussOffset=0.5/std::numbers::sqrt3;
constexpr unsigned translationAxes=3, axialIndex=2, dofs=2*translationAxes;
constexpr auto badGeometry="Spring needs positive wire diameter, larger mean diameter, whole turns and clearance between turns";
constexpr auto badMaterial="Spring needs positive elastic modulus and density and Poisson ratio between -1 and 0.5";
constexpr auto badMethod="Unknown coil solver";
constexpr auto badCompliance="Nonfinite or singular coil response";

inline void validate(const Spec& s) {
    if (s.method!=Method::Quick && s.method!=Method::Beam) throw std::invalid_argument(badMethod);
    if (!(s.wireDiameter>0 && s.meanDiameter>s.wireDiameter &&
          s.turns>=1 && s.turns<=maxTurns && std::trunc(s.turns)==s.turns &&
          s.freeLength>(s.turns+1)*s.wireDiameter &&
          std::isfinite(s.meanDiameter) && std::isfinite(s.freeLength)))
        throw std::invalid_argument(badGeometry);
    if (!(s.youngsModulus>0 && s.density>0 && s.poissonsRatio>-1 && s.poissonsRatio<0.5 &&
          std::isfinite(s.youngsModulus) && std::isfinite(s.density)))
        throw std::invalid_argument(badMaterial);
}

struct Helix {
    const Spec& s;
    double radius=s.meanDiameter/2, wire=s.wireDiameter/2;
    double span=s.freeLength-s.wireDiameter, sweep=turn*s.turns;
    double length=std::hypot(radius*sweep,span);
    double area=pi*wire*wire, bending=area*wire*wire/4, polar=2*bending;
    double shear=s.youngsModulus/(2*(1+s.poissonsRatio));
};

inline double vonMises(double normal,double shear) {
    return std::hypot(normal,std::numbers::sqrt3*shear);
}

// Wahl curvature term. Its signed-radius continuation estimates the lower
// torsional stress at the outer fibre. Direct shear is added separately.
inline double curvature(double index,double side) {
    return (4*index+side)/(4*(index+side));
}

inline void quick(const Helix& h,Result& out) {
    // Close-coiled limit k=G d^4/(8 D^3 N), neglecting transverse compliance.
    out.rate=h.shear*h.polar/(h.radius*h.radius*h.radius*h.sweep);
    const double nominal=out.rate*h.radius*h.wire/h.polar;
    const double index=h.radius/h.wire;
    auto estimate=[&](double side) {
        return vonMises(0,nominal*(curvature(index,side)-side*wahlShear/index));
    };
    std::fill(out.inner.begin(),out.inner.end(),estimate(innerSide));
    std::fill(out.outer.begin(),out.outer.end(),estimate(outerSide));
}

using Row=std::array<double,dofs>;
using Matrix=std::array<Row,dofs>;
struct Wrench { Vec3 force, moment; };
struct Section {
    Vec3 tangent, radial, toSeat;
    Section(const Helix& h,double u) {
        const double theta=u*h.sweep;
        radial={std::cos(theta),std::sin(theta),0};
        tangent=Vec3{-radial.y*h.radius*h.sweep,radial.x*h.radius*h.sweep,h.span}/h.length;
        // Reference the end wrench at the centre of the translating seat.
        toSeat=Vec3{0,0,h.span*(1-u)}-radial*h.radius;
    }
    Vec3 moment(Wrench load) const {
        return load.moment+cross(toSeat,load.force);
    }
};

// Castigliano flexibility integral for a spatial beam on the exact helix.
// See Selig, On the Compliance of Coiled Springs, plus transverse shear.
// Each column is the section response to a unit force or moment at the seat.
// Flexibility is the Hessian of strain energy with respect to the six loads.
inline Matrix flexibility(const Helix& h,unsigned intervals) {
    const double nu=h.s.poissonsRatio;
    const double cowper=6*(1+nu)/(7+6*nu); // Solid circular cross-section
    const double ds=h.length/(2*intervals); // Two Gauss points per interval
    const double axial=ds/(h.s.youngsModulus*h.area), transverse=ds/(cowper*h.shear*h.area);
    const double flexure=ds/(h.s.youngsModulus*h.bending), twist=ds/(h.shear*h.polar);
    Matrix c{};
    struct Column { double tension,torque; Vec3 shear,bending; };
    for (unsigned k=0;k<intervals;++k) for (double offset:{-gaussOffset,gaussOffset}) {
        const Section p(h,(k+0.5+offset)/intervals);
        std::array<Column,dofs> columns{};
        for (unsigned i=0;i<dofs;++i) {
            Wrench unit{};
            if (i<translationAxes) unit.force[i]=1;
            else unit.moment[i-translationAxes]=1;
            const Vec3 m=p.moment(unit);
            auto& a=columns[i];
            a.tension=dot(unit.force,p.tangent);
            a.torque=dot(m,p.tangent);
            a.shear=unit.force-p.tangent*a.tension;
            a.bending=m-p.tangent*a.torque;
            for (unsigned j=0;j<=i;++j) {
                const auto& b=columns[j];
                c[i][j]+=axial*a.tension*b.tension+transverse*dot(a.shear,b.shear)
                        +twist*a.torque*b.torque+flexure*dot(a.bending,b.bending);
            }
        }
    }
    for (unsigned i=0;i<dofs;++i) for (unsigned j=0;j<i;++j) c[j][i]=c[i][j];
    return c;
}

// Fix the first end and prescribe unit axial compression at the second,
// holding its lateral position and rotation. The full six reactions affect
// stress even though only the axial reaction does work on the guide.
inline Wrench clampedReaction(Matrix c) {
    Row x{};
    x[axialIndex]=-1;
    // Cholesky factorisation and forward substitution, then solve Lᵀ x=y.
    for (unsigned i=0;i<dofs;++i) {
        for (unsigned j=0;j<=i;++j) {
            double entry=c[i][j];
            for (unsigned k=0;k<j;++k) entry-=c[i][k]*c[j][k];
            if (i==j) {
                if (!(entry>0 && std::isfinite(entry))) throw std::invalid_argument(badCompliance);
                c[i][j]=std::sqrt(entry);
            } else c[i][j]=entry/c[j][j];
        }
        for (unsigned j=0;j<i;++j) x[i]-=c[i][j]*x[j];
        x[i]/=c[i][i];
    }
    for (unsigned i=dofs;i-->0;) {
        for (unsigned j=i+1;j<dofs;++j) x[i]-=c[j][i]*x[j];
        x[i]/=c[i][i];
    }
    return {{x[0],x[1],x[2]},{x[3],x[4],x[5]}};
}

inline void beam(const Helix& h,Result& out,unsigned intervals) {
    const auto load=clampedReaction(flexibility(h,intervals));
    out.rate=-load.force.z;
    const double rise=h.span/h.sweep;
    const double index=(h.radius*h.radius+rise*rise)/(h.radius*h.wire); // Local curvature radius / wire radius
    const double nu=h.s.poissonsRatio;
    // Surface shear at the sides of a solid circular beam under transverse
    // force, with a local Wahl curvature estimate on the torsion term only.
    const double surfaceShear=(1+2*nu)/(1+nu);
    for (unsigned i=0;i<=intervals;++i) {
        const Section p(h,double(i)/intervals);
        const Vec3 m=p.moment(load);
        const Vec3 sideAxis=cross(p.tangent,p.radial);
        const double tension=dot(load.force,p.tangent)/h.area;
        const double bending=-dot(m,sideAxis)*h.wire/h.bending;
        const double torsion=dot(m,p.tangent)*h.wire/h.polar;
        const double direct=dot(load.force,sideAxis)*surfaceShear/h.area;
        auto fibre=[&](double side) {
            return vonMises(tension+side*bending,direct+side*torsion*curvature(index,side));
        };
        out.inner[i]=fibre(innerSide);
        out.outer[i]=fibre(outerSide);
    }
}
} // namespace detail

inline Result solve(const Spec& spec) {
    detail::validate(spec);
    const detail::Helix h{spec};
    const auto intervals=static_cast<unsigned>(spec.turns)*samplesPerTurn;
    Result out;
    out.solidHeight=(spec.turns+1)*spec.wireDiameter;
    out.mass=spec.density*h.area*h.length;
    out.inner.resize(intervals+1);
    out.outer.resize(intervals+1);
    if (spec.method==Method::Quick) detail::quick(h,out);
    else detail::beam(h,out,intervals);
    for (unsigned i=0;i<=intervals;++i) {
        if (!std::isfinite(out.inner[i]) || !std::isfinite(out.outer[i]))
            throw std::invalid_argument(detail::badCompliance);
        out.peakStressPerMetre=std::max({out.peakStressPerMetre,out.inner[i],out.outer[i]});
    }
    if (!(out.mass>0 && out.rate>0 && out.peakStressPerMetre>0 &&
          std::isfinite(out.mass) && std::isfinite(out.rate)))
        throw std::invalid_argument(detail::badCompliance);
    return out;
}
} // namespace cad::coil
