#pragma once

#include <cmath>
#include <compare>
#include <cstdint>
#include <stdexcept>

namespace cad {
// SI exponents in mass, length, time order. Only like dimensions add.
template<int M, int L, int T> struct Quantity {
    double si{};
    constexpr Quantity() = default;
    constexpr explicit Quantity(double x) : si(x) {}
    constexpr auto operator<=>(const Quantity&) const = default;
    constexpr Quantity operator-() const { return Quantity{-si}; }
    constexpr Quantity& operator+=(Quantity b) { si += b.si; return *this; }
    constexpr Quantity& operator-=(Quantity b) { si -= b.si; return *this; }
    friend constexpr Quantity operator+(Quantity a, Quantity b) { return a += b; }
    friend constexpr Quantity operator-(Quantity a, Quantity b) { return a -= b; }
    friend constexpr Quantity operator*(Quantity a, double b) { return Quantity{a.si*b}; }
    friend constexpr Quantity operator*(double a, Quantity b) { return b*a; }
    friend constexpr Quantity operator/(Quantity a, double b) { return Quantity{a.si/b}; }
    friend constexpr double operator/(Quantity a, Quantity b) { return a.si/b.si; }
};
template<int M,int L,int T,int A,int B,int C>
constexpr auto operator*(Quantity<M,L,T> a, Quantity<A,B,C> b) {
    return Quantity<M+A,L+B,T+C>{a.si*b.si};
}
template<int M,int L,int T,int A,int B,int C>
constexpr auto operator/(Quantity<M,L,T> a, Quantity<A,B,C> b) {
    return Quantity<M-A,L-B,T-C>{a.si/b.si};
}
using Length = Quantity<0,1,0>;
using Millimeters = Length;
using Area = Quantity<0,2,0>;
using Volume = Quantity<0,3,0>;
using Mass = Quantity<1,0,0>;
using Density = Quantity<1,-3,0>;
using Time = Quantity<0,0,1>;
using Velocity = Quantity<0,1,-1>;
using Force = Quantity<1,1,-2>;
using Pressure = Quantity<1,-1,-2>;
using Stiffness = Quantity<1,0,-2>;
using Damping = Quantity<1,0,-1>;
static_assert(sizeof(Length) == sizeof(double));

namespace literals {
#define CAD_LITERAL(suffix, type, scale) \
    constexpr type operator""##suffix(long double v) { return type{static_cast<double>(v * scale)}; } \
    constexpr type operator""##suffix(unsigned long long v) { return type{static_cast<double>(v * scale)}; }
CAD_LITERAL(_m, Length, 1.0L)
CAD_LITERAL(_mm, Length, 1e-3L)
CAD_LITERAL(_kg, Mass, 1.0L)
CAD_LITERAL(_mg, Mass, 1e-6L)
CAD_LITERAL(_kg_m3, Density, 1.0L)
CAD_LITERAL(_ms, Time, 1e-3L)
CAD_LITERAL(_s, Time, 1.0L)
CAD_LITERAL(_N, Force, 1.0L)
CAD_LITERAL(_N_m, Stiffness, 1.0L)
CAD_LITERAL(_Ns_m, Damping, 1.0L)
CAD_LITERAL(_Pa, Pressure, 1.0L)
CAD_LITERAL(_bar, Pressure, 1e5L)
CAD_LITERAL(_MPa, Pressure, 1e6L)
CAD_LITERAL(_GPa, Pressure, 1e9L)
#undef CAD_LITERAL
}

struct Material {
    Density density{};
    Pressure youngsModulus{};
    double poissonsRatio{};
    Pressure yieldStrength{};
    double friction{}, restitution{}, damping{};
    std::uint32_t color{};
};

template<class Q> class Param {
    Q current_, lower_, upper_;
public:
    Param(Q initial, Q low, Q high) : lower_(low), upper_(high) {
        if (!std::isfinite(low.si) || !std::isfinite(high.si) || low > high)
            throw std::invalid_argument("Invalid parameter bounds");
        set(initial);
    }
    void set(Q x) {
        if (!std::isfinite(x.si) || x < lower_ || x > upper_)
            throw std::out_of_range("Parameter outside range");
        current_ = x;
    }
    Q value() const { return current_; }
    Q min() const { return lower_; }
    Q max() const { return upper_; }
    operator Q() const { return current_; }
};
}
