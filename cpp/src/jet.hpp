#pragma once
#include "cad/jet.hpp"
#include <Jolt/Jolt.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <numbers>
#include <stdexcept>

namespace cad::jet {
// One-way, near-field model. Ballistic parcels carry the actual discharged
// mass. Their empirical spread represents divergence, not a solved turbulence
// field. There is no entrainment, downstream back-pressure or secondary jet
// after impingement. The fixed mounting absorbs nozzle recoil.
class Stream {
    static constexpr auto badOutlet="Invalid exhaust outlet pose, bore, spread or range";
    static constexpr auto badHousing="A world-space exhaust outlet requires a fixed housing";
    static constexpr auto badStep="Invalid exhaust step, emitted mass or speed";
    static constexpr auto invalidCoordinate="Exhaust outside the collision world's numeric range";
    static constexpr double minSpeed=1; // m/s, slower discharge mixes into the unresolved ambient
    static constexpr double vertical=0.9;
    static constexpr double turn=2*std::numbers::pi;
    static constexpr unsigned inner=4, outer=8, samples=1+inner+outer;
    static constexpr double innerRadius=0.5, outerRadiusSquared=11./16;
    static constexpr unsigned maxRows=256, capacity=samples*maxRows;

    Outlet nozzle;
    struct Sample { Vec3 position, direction; };
    std::array<Sample,samples> disk{};
    struct Impact {
        JPH::Body *body;
        Vec3 linear{}, angular{};
        double normal{}, work{}, parcelCost{};
    };
    std::vector<Impact> impacts;

    static bool positive(double n) { return n>0 && std::isfinite(n); }
    static Vec3 vector(JPH::Vec3 v) { return {v.GetX(),v.GetY(),v.GetZ()}; }
    static JPH::Vec3 scaled(Vec3 v,double scale) {
        JPH::Vec3 result(float(v.x*scale),float(v.y*scale),float(v.z*scale));
        if (!std::isfinite(result.LengthSq())) throw std::invalid_argument(invalidCoordinate);
        return result;
    }
    static double rotationalCost(const JPH::Body &body,JPH::Vec3 torque) {
        return torque.Dot(body.GetInverseInertia().Multiply3x3(torque));
    }

    void emit(double mass,double speed) {
        state.emittedMass+=mass;
        if (!mass) return;
        auto &packets=state.packets;
        // Bound the narrow-phase work even for tiny mechanical steps or
        // nearly stagnant flow. Already airborne packets keep their paths.
        if (speed<minSpeed || packets.size()+samples>capacity) {
            state.escapedMass+=mass;
            return;
        }
        for (const auto &s:disk)
            packets.push_back({s.position,s.direction*speed,mass/samples});
    }

    void intercept(JPH::Body &body,const JPH::RayCastResult &hit,JPH::RVec3 point,
                   double scale,Vec3 velocity,double mass) {
        state.hitMass+=mass;
        const auto n=-body.GetWorldSpaceSurfaceNormal(hit.mSubShapeID2,point);
        const auto direction=vector(n);
        const double closing=dot(direction,velocity-vector(body.GetPointVelocity(point))/scale);
        if (!(closing>0)) return;
        if (!body.IsDynamic()) {
            state.hitImpulse+=mass*closing;
            return;
        }
        // Perfectly inelastic normal contact. Tangential momentum leaves
        // with the spent air. Lever and inertia use the same Jolt length unit.
        const auto lever=JPH::Vec3(point-body.GetCenterOfMassPosition()).Cross(n);
        const double inverseMass=body.GetMotionProperties()->GetInverseMass()+rotationalCost(body,lever);
        const double impulse=mass*closing/(1+mass*inverseMass);
        auto it=std::find_if(impacts.begin(),impacts.end(),[&](const Impact &i){ return i.body==&body; });
        auto &load=it==impacts.end() ? impacts.emplace_back(Impact{&body}) : *it;
        load.linear+=direction*impulse;
        load.angular+=vector(lever)*(impulse/scale);
        load.normal+=impulse;
        load.work+=impulse*closing;
        load.parcelCost+=impulse*impulse/mass;
    }

    void apply(JPH::PhysicsSystem &physics,double scale) {
        // All rays see one pre-impact pose. This keeps opposite impacts
        // symmetric. For a common impulse multiplier s the total kinetic
        // energy change is -s*work + s²*(bodyCost+parcelCost)/2. Minimize
        // along that direction, accounting for the body's shared inertia.
        auto &api=physics.GetBodyInterfaceNoLock();
        for (const auto &load:impacts) {
            const auto &body=*load.body;
            const double bodyCost=dot(load.linear,load.linear)*body.GetMotionProperties()->GetInverseMass()
                +rotationalCost(body,scaled(load.angular,scale));
            const double s=std::min(1.,load.work/(bodyCost+load.parcelCost));
            api.AddImpulse(body.GetID(),scaled(load.linear,s*scale));
            api.AddAngularImpulse(body.GetID(),scaled(load.angular,s*scale*scale));
            state.hitImpulse+=s*load.normal;
        }
    }

    bool fly(JPH::PhysicsSystem &physics,Packet &packet,Vec3 gravity,double scale,double dt) {
        const Vec3 delta=(packet.velocity+gravity*(dt/2))*dt;
        const double start=dot(packet.position-nozzle.origin,nozzle.axis);
        const double axial=dot(delta,nozzle.axis);
        const double end=start+axial;
        const bool leaves=end>=nozzle.range || end<0;
        const double fraction=leaves ? (std::clamp(end,0.,nozzle.range)-start)/axial : 1.;
        const JPH::RRayCast ray{JPH::RVec3(scaled(packet.position,scale)),scaled(delta,fraction*scale)};
        JPH::RayCastResult hit;
        // Called between Jolt updates on the simulation thread. Static
        // occluders and moving parts participate in the same closest-hit cast.
        if (physics.GetNarrowPhaseQueryNoLock().CastRay(ray,hit)) {
            auto *body=physics.GetBodyLockInterfaceNoLock().TryGetBody(hit.mBodyID);
            const Vec3 velocity=packet.velocity+gravity*(dt*fraction*hit.mFraction);
            intercept(*body,hit,ray.GetPointOnRay(hit.mFraction),scale,velocity,packet.mass);
            return false;
        }
        packet.position+=delta;
        packet.velocity+=gravity*dt;
        if (leaves || norm(packet.velocity)<minSpeed) {
            state.escapedMass+=packet.mass;
            return false;
        }
        return true;
    }

public:
    State state;

    Stream(Outlet outlet,double bore):nozzle(outlet) {
        const double length=norm(nozzle.axis);
        if (!positive(bore) || !positive(length) || !std::isfinite(norm(nozzle.origin)) ||
            !positive(nozzle.range) || !(nozzle.spread>=0 && std::isfinite(nozzle.spread)))
            throw std::invalid_argument(badOutlet);
        nozzle.axis=nozzle.axis/length;
        const auto pole=std::abs(nozzle.axis.z)<vertical ? Vec3{0,0,1} : Vec3{0,1,0};
        const auto tangent=cross(nozzle.axis,pole);
        const auto u=tangent/norm(tangent), v=cross(nozzle.axis,u);
        // Equal mass quadrature on a disk, with paired offsets, zero net
        // transverse momentum and the uniform disk's mean square radius R²/2.
        disk[0]={nozzle.origin,nozzle.axis};
        unsigned index=1;
        auto ring=[&](unsigned count,double radius,double phase) {
            for (unsigned i=0;i<count/2;++i) {
                const double theta=phase+turn*i/count;
                const auto radial=radius*(std::cos(theta)*u+std::sin(theta)*v);
                for (double side:{-1.,1.}) {
                    const auto direction=nozzle.axis+radial*(side*nozzle.spread);
                    disk[index++]={nozzle.origin+radial*(side*bore/2),direction/norm(direction)};
                }
            }
        };
        ring(inner,innerRadius,0);
        ring(outer,std::sqrt(outerRadiusSquared),turn/(2*outer));
    }

    void step(JPH::PhysicsSystem &physics,const std::vector<JPH::Body*> &bodies,BodyId housing,
              double scale,double dt,double emittedMass,double speed) {
        if (housing>=bodies.size() || !bodies[housing] || !bodies[housing]->IsStatic())
            throw std::invalid_argument(badHousing);
        if (!positive(scale) || !positive(dt) || !(emittedMass>=0 && std::isfinite(emittedMass)) ||
            !(speed>=0 && std::isfinite(speed))) throw std::invalid_argument(badStep);
        auto &packets=state.packets;
        const auto previous=packets.size();
        emit(emittedMass,speed);
        if (packets.empty()) return;
        const Vec3 gravity=vector(physics.GetGravity())/scale;
        impacts.clear();
        std::size_t live=0;
        for (std::size_t i=0;i<packets.size();++i) {
            // Midpoint emission for the mass discharged during this step.
            if (fly(physics,packets[i],gravity,scale,i<previous ? dt : dt/2))
                packets[live++]=packets[i];
        }
        packets.resize(live);
        apply(physics,scale);
    }
};
} // namespace cad::jet
