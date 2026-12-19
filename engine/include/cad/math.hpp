#pragma once
#include <cmath>
#include <cstddef>
#include <stdexcept>

namespace cad {
struct Vec3 {
    double x{}, y{}, z{};
    constexpr double& operator[](std::size_t i) {
        if (i > 2) throw std::out_of_range("Vec3 index");
        return i == 0 ? x : i == 1 ? y : z;
    }
    constexpr double operator[](std::size_t i) const {
        if (i > 2) throw std::out_of_range("Vec3 index");
        return i == 0 ? x : i == 1 ? y : z;
    }
    constexpr Vec3& operator+=(Vec3 b) { x+=b.x; y+=b.y; z+=b.z; return *this; }
    constexpr Vec3& operator-=(Vec3 b) { x-=b.x; y-=b.y; z-=b.z; return *this; }
    constexpr Vec3 operator-() const { return {-x,-y,-z}; }
    constexpr bool operator==(const Vec3&) const = default;
};
constexpr Vec3 operator+(Vec3 a, Vec3 b) { return a+=b; }
constexpr Vec3 operator-(Vec3 a, Vec3 b) { return a-=b; }
constexpr Vec3 operator*(Vec3 a, double s) { return {a.x*s,a.y*s,a.z*s}; }
constexpr Vec3 operator*(double s, Vec3 a) { return a*s; }
constexpr Vec3 operator/(Vec3 a, double s) { return a*(1.0/s); }
constexpr double dot(Vec3 a, Vec3 b) { return a.x*b.x+a.y*b.y+a.z*b.z; }
constexpr Vec3 cross(Vec3 a, Vec3 b) {
    return {a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x};
}
inline double norm(Vec3 a) { return std::sqrt(dot(a,a)); }
}
