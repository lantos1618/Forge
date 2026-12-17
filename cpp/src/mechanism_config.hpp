#pragma once
#include "cad/mechanism.hpp"

// Both the Node binding and the native viewport consume the same resolved
// parameters. Every scalar here is SI. Only the viewer's transform uses mm.
namespace cad::mechanism {
template<class Read>
Config readConfig(Read get) {
    Config c{};
    c.pivot = {get("pivotX"), get("pivotY")};
    c.roller = {get("rollerX"), get("rollerY")};
    c.boxMin = {get("minX"), get("minY")};
    c.boxMax = {get("maxX"), get("maxY")};
    c.radius = get("radius");
    c.mass = get("mass");
    c.inertia = get("inertia");
    c.minAngle = get("minAngle");
    c.maxAngle = get("maxAngle");
    c.minTravel = get("minTravel");
    c.maxTravel = get("maxTravel");
    c.springRate = get("springRate");
    c.restTravel = get("restTravel");
    c.slideDamping = get("slideDamping");
    c.hingeDamping = get("hingeDamping");
    c.friction = get("friction");
    c.contactEnabled = get("contactEnabled") != 0;
    return c;
}
} // namespace cad::mechanism
