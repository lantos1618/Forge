#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <span>
#include <stdexcept>

namespace cad::wave {
// Coordinates relative to the lower corner, in units of the domain height.
// The fluid and cantilever share a dimensionless length, mass and time scale.
struct BeamSpec {
    float x{},y{},height{},width{},thickness{},mass{},stiffness{},damping{},rigid{};
    static constexpr unsigned count=9;
    static constexpr auto invalid="Invalid wave beam geometry or modal properties";
    static constexpr auto unresolved="Beam requires one cell through its thickness and clearance at both open ends";
    explicit operator bool() const { return height>0; }
    static BeamSpec read(std::span<const double> data) {
        if (data.size()!=count) throw std::invalid_argument(invalid);
        for (auto d:data) if (!std::isfinite(float(d))) throw std::invalid_argument(invalid);
        return {float(data[0]),float(data[1]),float(data[2]),float(data[3]),float(data[4]),
                float(data[5]),float(data[6]),float(data[7]),float(data[8])};
    }
    auto values() const { return std::array{x,y,height,width,thickness,mass,stiffness,damping,rigid}; }
    void validate(double dx) const {
        for (auto d:values()) if (!std::isfinite(d)) throw std::invalid_argument(invalid);
        if (!(height>0 && height<=1 && width>0 && y>=width/2 && y<=1-width/2 && thickness>0 &&
              mass>0 && stiffness>0 && damping>=0 && damping<=1 && (rigid==0 || rigid==1)))
            throw std::invalid_argument(invalid);
        if (height<dx || width<dx || thickness<dx || x-thickness/2<4*dx || x+thickness/2>4-4*dx)
            throw std::invalid_argument(unresolved);
    }
    double mode(double z) const {
        const double s=z/height;
        return s*s*(3-s)*0.5;
    }
    bool intersects(double rowY,double rowZ) const {
        return rowY>=y-width/2 && rowY<y+width/2 && rowZ<height;
    }
};
struct BeamState {
    double tip{},speed{},force{},loss{};
    auto values() const { return std::array{tip,speed,force,loss}; }
    static constexpr auto badState="Invalid or mismatched wave beam checkpoint";
    static constexpr auto unstable="Moving beam exceeded its cell or domain clearance";
    static constexpr unsigned saved=BeamSpec::count+4;
    template<class T> void save(const BeamSpec& spec,std::span<T> data) const {
        auto it=data.begin();
        for (auto d:spec.values()) *it++=d;
        for (auto d:values()) *it++=T(d);
    }
    template<class T> static BeamState load(const BeamSpec& spec,std::span<const T> data,double dx) {
        auto it=data.begin();
        for (auto d:spec.values()) if (*it++!=d) throw std::invalid_argument(badState);
        BeamState s{it[0],it[1],it[2],it[3]};
        for (auto d:s.values()) if (!std::isfinite(float(d))) throw std::invalid_argument(badState);
        if (s.loss<0 || (spec.rigid && (s.tip!=0 || s.speed!=0)) ||
            spec.x+s.tip-spec.thickness/2<3*dx || spec.x+s.tip+spec.thickness/2>4-3*dx)
            throw std::invalid_argument(badState);
        return s;
    }
    // Implicit midpoint for a single bending mode. Use the same midpoint
    // velocity for the swept volume and pressure work at the wall.
    void step(const BeamSpec& spec,double dt,double resultant,double generalized,double dx) {
        force=resultant;
        if (spec.rigid) return;
        const double half=dt/2, k=spec.stiffness, c=2*spec.damping*std::sqrt(spec.mass*k);
        const double mid=(spec.mass*speed+half*(generalized-k*tip))/(spec.mass+half*(c+half*k));
        tip+=dt*mid;
        speed=2*mid-speed;
        loss+=dt*c*mid*mid;
        if (!(std::abs(dt*mid)<dx && spec.x+tip-spec.thickness/2>=3*dx &&
              spec.x+tip+spec.thickness/2<=4-3*dx)) throw std::runtime_error(unstable);
    }
};
} // namespace cad::wave
