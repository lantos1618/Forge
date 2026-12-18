#pragma once
#include "cad/mechanism.hpp"
#include "scene_ir.hpp"
#include <cmath>
#include <limits>
#include <stdexcept>

namespace cad::mechanism {
// Shared by the viewer and Node-API. Keep in sync with ts/src/Mechanism.ts.
inline Config readConfig(std::span<const double> data) {
    constexpr auto invalid="Invalid dynamics settings";
    constexpr std::size_t header=4, width=26, coilWidth=16, maxLinks=1024, maxID=127;
    constexpr std::size_t chamberStart=18;
    // A valve record follows all coils. Its width is distinct modulo coilWidth,
    // so mechanisms without valves keep their original representation.
    constexpr std::size_t valveWidth=11, outletWidth=9;
    constexpr std::size_t origin=0, axis=3, spacing=6, widthCells=7, depthCells=8;
    static_assert((valveWidth+outletWidth)%coilWidth!=0 && outletWidth%coilWidth!=0);
    constexpr double valveTag=-1;
    if (data.size()<header || data.size()>header+(width+coilWidth)*maxLinks+valveWidth+outletWidth+1)
        throw std::invalid_argument(invalid);
    for (double value:data) if (!std::isfinite(value)) throw std::invalid_argument(invalid);
    const auto count=data[header-1];
    if (count<0 || count>maxLinks || count!=std::trunc(count)) throw std::invalid_argument(invalid);
    const auto firstCoil=header+std::size_t(count)*width;
    if (data.size()<firstCoil) throw std::invalid_argument(invalid);
    auto index=[&](double n) {
        if (n<0 || n>maxID || n!=std::trunc(n)) throw std::invalid_argument(invalid);
        return BodyId(n);
    };
    Config config{{data[0],data[1],data[2]},{},{}};
    const bool adaptive=(data.size()-firstCoil)%coilWidth==(valveWidth+outletWidth+1)%coilWidth;
    if (adaptive) {
        if (data.size()<firstCoil+valveWidth+outletWidth+1 || data.back()!=1)
            throw std::invalid_argument(invalid);
        data=data.first(data.size()-1);
    }
    const auto remaining=data.size()-firstCoil;
    if (remaining>=valveWidth+outletWidth && (remaining-valveWidth-outletWidth)%coilWidth==0) {
        const auto outlet=data.last(outletWidth);
        const auto triple=[&](std::size_t offset) {
            return Vec3{outlet[offset],outlet[offset+1],outlet[offset+2]};
        };
        const auto extent=[&](double n) {
            if (n<1 || n>std::numeric_limits<unsigned>::max() || std::trunc(n)!=n)
                throw std::invalid_argument(invalid);
            return static_cast<unsigned>(n);
        };
        config.outlet=air::Outlet{triple(origin),triple(axis),outlet[spacing],
                                  extent(outlet[widthCells]),extent(outlet[depthCells]),adaptive};
        data=data.first(data.size()-outletWidth);
    }
    if ((data.size()-firstCoil)%coilWidth==valveWidth) {
        const auto v=data.last(valveWidth);
        const auto jointIndex=[&](double n) {
            if (n<0 || n>=count || n!=std::trunc(n)) throw std::invalid_argument(invalid);
            return std::size_t(n);
        };
        if (v.front()!=valveTag) throw std::invalid_argument(invalid);
        config.quickExhaust=qev::Spec{jointIndex(v[1]),jointIndex(v[2]),v[3],v[4],v[5],v[6],v[7],v[8],v[9],v[10]};
        data=data.first(data.size()-valveWidth);
    }
    if ((data.size()-firstCoil)%coilWidth || (data.size()-firstCoil)/coilWidth>maxLinks)
        throw std::invalid_argument(invalid);
    for (std::size_t i=header;i<firstCoil;i+=width) {
        const auto p=data.subspan(i,width);
        auto kind=index(p[0]);
        if (kind>unsigned(Kind::Fixed)) throw std::invalid_argument(invalid);
        config.joints.push_back({Kind(kind),index(p[1]),index(p[2]),
            {p[3],p[4],p[5]},{p[6],p[7],p[8]},p[9],p[10],p[11],p[12],p[13],
            {p[14],p[15],p[16],p[17]}});
        for (auto value:p.subspan(chamberStart)) if (value!=0) {
            config.joints.back().chamber=chamber::Spec{p[18],p[19],p[20],p[21],p[22],p[23],p[24],p[25]};
            break;
        }
    }
    for (std::size_t i=firstCoil;i<data.size();i+=coilWidth) {
        const auto p=data.subspan(i,coilWidth);
        const auto method=index(p[8]);
        if (method>unsigned(coil::Method::Beam)) throw std::invalid_argument(invalid);
        config.coils.push_back({index(p[0]),index(p[1]),{p[2],p[3],p[4]},{p[5],p[6],p[7]},
            {coil::Method(method),p[9],p[10],p[11],p[12],p[13],p[14],p[15]}});
    }
    return config;
}
} // namespace cad::mechanism
