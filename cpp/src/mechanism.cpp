#include "cad/mechanism.hpp"
#include <Jolt/Jolt.h>
#include <Jolt/RegisterTypes.h>
#include <Jolt/Core/Factory.h>
#include <Jolt/Core/JobSystemSingleThreaded.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Collision/Shape/ConvexHullShape.h>
#include <Jolt/Physics/Collision/Shape/StaticCompoundShape.h>
#include <Jolt/Physics/Collision/Shape/OffsetCenterOfMassShape.h>
#include <Jolt/Physics/Collision/Shape/ScaledShape.h>
#include <Jolt/Physics/Constraints/FixedConstraint.h>
#include <Jolt/Physics/Constraints/HingeConstraint.h>
#include <Jolt/Physics/Constraints/SliderConstraint.h>
#include <algorithm>
#include <cmath>
#include <numbers>
#include <stdexcept>
#include <utility>

namespace cad::mechanism {
namespace {
// Jolt works near unit scale. Use centimetres, kg and seconds internally.
// Forces scale with length, moments and inertia with its square.
constexpr float scale=100, squaredScale=scale*scale;
constexpr double maxStep=0.00025, maxFrame=10;
constexpr unsigned maxBodies=128, maxPairs=8192, maxContacts=16384, mutexes=1;
constexpr unsigned velocityIterations=20, positionIterations=6;
constexpr float hullTolerance=1e-5f, penetrationSlop=0.0002f, speculativeDistance=0.01f;
constexpr float impactSpeed=0.2f;
constexpr float minScale=1e-6f;
constexpr float grabRate=1200, maxHandForce=35, maxSpeed=200, maxSpin=1000;
constexpr float critical=2;
constexpr JPH::ObjectLayer fixedLayer=0, movingLayer=1;
constexpr unsigned layerCount=2;
constexpr auto invalidBody="Invalid mass, density or collision volume";
constexpr auto invalidJoint="Invalid 3D joint, limits or connected bodies";
constexpr auto invalidPoint="Expected a finite 3D point";
constexpr auto fixedGrab="Cannot drag a fixed body";
constexpr auto invalidScene="Could not resolve the rigid assembly";
constexpr auto capacity="Rigid world exceeds contact capacity";
constexpr auto badStep="Step duration must be positive and at most ten seconds";
constexpr auto invalidMotion="Nonfinite rigid-body state";

struct Runtime {
    Runtime() {
        JPH::RegisterDefaultAllocator();
        JPH::Factory::sInstance=new JPH::Factory;
        JPH::RegisterTypes();
    }
    ~Runtime() {
        JPH::UnregisterTypes();
        delete JPH::Factory::sInstance;
        JPH::Factory::sInstance=nullptr;
    }
};

struct Layers final : JPH::BroadPhaseLayerInterface, JPH::ObjectLayerPairFilter, JPH::ObjectVsBroadPhaseLayerFilter {
    unsigned GetNumBroadPhaseLayers() const override { return layerCount; }
    JPH::BroadPhaseLayer GetBroadPhaseLayer(JPH::ObjectLayer layer) const override {
        return JPH::BroadPhaseLayer(JPH::uint8(layer));
    }
    bool ShouldCollide(JPH::ObjectLayer a,JPH::ObjectLayer b) const override {
        return a==movingLayer || b==movingLayer;
    }
    bool ShouldCollide(JPH::ObjectLayer a,JPH::BroadPhaseLayer b) const override {
        return ShouldCollide(a,JPH::ObjectLayer(b.GetValue()));
    }
};

JPH::Vec3 vec(Vec3 a) {
    JPH::Vec3 v(float(a.x),float(a.y),float(a.z));
    if (!std::isfinite(v.LengthSq())) throw std::invalid_argument(invalidPoint);
    return v;
}
JPH::Vec3 lengthUnits(Vec3 a) { return vec(a*scale); }
Vec3 xyz(JPH::Vec3 v) { return {v.GetX(),v.GetY(),v.GetZ()}; }
JPH::Quat quat(resolver::Quaternion q) { return JPH::Quat(q.x,q.y,q.z,q.w).Normalized(); }

struct Rigid {
    JPH::ShapeRefC shape;
    JPH::MassProperties mass;
    std::vector<Material> materials;
};

Rigid rigid(const std::vector<Solid3D>& solids) {
    Rigid out;
    JPH::StaticCompoundShapeSettings compound;
    std::vector<MassProperties> props;
    Vec3 center{};
    double total=0;
    for (const auto& solid:solids) {
        const auto m=solid.massProperties();
        if (!(m.mass>0)) throw std::invalid_argument(invalidBody);
        props.push_back(m);
        total+=m.mass;
        center+=m.center*m.mass;
        for (const auto& vertices:solid.convexPieces()) {
            // Keep small cuts precise even when the part lies far from the origin.
            Vec3 origin{};
            for (auto p:vertices) origin+=p;
            origin=origin/double(vertices.size());
            JPH::ConvexHullShapeSettings hull;
            hull.mUserData=out.materials.size();
            hull.mMaxConvexRadius=0;
            hull.mHullTolerance=hullTolerance;
            for (auto p:vertices) hull.mPoints.push_back(lengthUnits(p-origin));
            auto piece=hull.Create();
            if (piece.IsValid() && piece.Get()->GetVolume()>0) {
                compound.AddShape(lengthUnits(origin),JPH::Quat::sIdentity(),piece.Get().GetPtr());
                continue;
            }
            // A skinny prism beside a cutout can fall below the hull builder's
            // coplanarity threshold. Recondition the input then restore its
            // exact dimensions with a local scale, keeping the hole open.
            auto extent=JPH::Vec3::sReplicate(minScale);
            for (auto v:hull.mPoints) extent=JPH::Vec3::sMax(extent,v.Abs());
            JPH::ConvexHullShapeSettings normalized;
            normalized.mUserData=hull.mUserData;
            normalized.mMaxConvexRadius=0;
            normalized.mHullTolerance=hullTolerance;
            for (auto v:hull.mPoints) normalized.mPoints.push_back(v/extent);
            auto retry=normalized.Create();
            if (retry.HasError()) throw std::invalid_argument(retry.GetError().c_str());
            if (!(retry.Get()->GetVolume()>0)) throw std::invalid_argument(invalidBody);
            compound.AddShape(lengthUnits(origin),JPH::Quat::sIdentity(),new JPH::ScaledShape(retry.Get().GetPtr(),extent));
        }
        out.materials.push_back(solid.material());
    }
    if (!(total>0 && std::isfinite(total))) throw std::invalid_argument(invalidBody);
    center=center/total;
    auto shape=compound.Create();
    if (shape.HasError()) throw std::invalid_argument(shape.GetError().c_str());
    // Analytical CAD mass and full inertia about the combined centre of mass.
    // Collision tessellation and the proxy's assumed uniform density never set these.
    const auto offset=lengthUnits(center)-shape.Get()->GetCenterOfMass();
    out.shape=new JPH::OffsetCenterOfMassShape(shape.Get().GetPtr(),offset);
    out.mass.mMass=float(total);
    auto& inertia=out.mass.mInertia;
    inertia=JPH::Mat44::sZero();
    inertia(3,3)=1;
    for (const auto& m:props) {
        const auto d=m.center-center;
        for (int i=0;i<3;++i) for (int j=0;j<3;++j) {
            const double local=i==j ? m.inertia[i] : (i+j==1 ? m.inertiaXY : 0.);
            inertia(i,j)+=float(squaredScale*(local+m.mass*((i==j?dot(d,d):0)-d[i]*d[j])));
        }
    }
    return out;
}

struct Contacts final : JPH::ContactListener {
    const std::vector<Rigid>& solids;
    std::vector<Contact>& samples;
    Contacts(const std::vector<Rigid>& bodies,std::vector<Contact>& out):solids(bodies),samples(out) {}
    void OnContactAdded(const JPH::Body& a,const JPH::Body& b,const JPH::ContactManifold& m,JPH::ContactSettings& s) override {
        const auto ia=BodyId(a.GetUserData()), ib=BodyId(b.GetUserData());
        auto ca=a.GetShape()->GetSubShapeUserData(m.mSubShapeID1);
        auto cb=b.GetShape()->GetSubShapeUserData(m.mSubShapeID2);
        const auto& ma=solids[ia].materials[ca];
        const auto& mb=solids[ib].materials[cb];
        s.mCombinedFriction=float(std::sqrt(ma.friction*mb.friction));
        s.mCombinedRestitution=float(std::max(ma.restitution,mb.restitution));
        if (m.mPenetrationDepth < -penetrationSlop || m.mRelativeContactPointsOn1.empty()) return;
        // Report physical contacts once per solid pair, not once per convex patch.
        for (const auto& contact:samples)
            if (contact.a==ia && contact.b==ib && contact.childA==ca && contact.childB==cb) return;
        samples.push_back({ia,ib,ca,cb,xyz(m.GetWorldSpaceContactPointOn1(0))/scale,
                           xyz(m.mWorldSpaceNormal),m.mPenetrationDepth/scale});
    }
    void OnContactPersisted(const JPH::Body& a,const JPH::Body& b,const JPH::ContactManifold& m,JPH::ContactSettings& s) override {
        OnContactAdded(a,b,m,s);
    }
};
} // namespace

struct System::World {
    Config config;
    std::vector<resolver::Pose> initial;
    std::vector<Rigid> solids;
    std::vector<JPH::Body*> bodies;
    std::vector<JPH::TwoBodyConstraint*> constraints;
    State state;
    Layers layers;
    Contacts contacts{solids,state.contacts};
    JPH::TempAllocatorMalloc temporary;
    JPH::JobSystemSingleThreaded jobs{JPH::cMaxPhysicsJobs};
    JPH::PhysicsSystem physics;
    JPH::Body* held=nullptr;
    JPH::Vec3 local{}, target{};
    float handDamping{};

    World(Assembly assembly, Config settings):config(std::move(settings)) {
        if (assembly.poses.empty() || assembly.poses.size()>maxBodies || !assembly.resolve().converged)
            throw std::invalid_argument(invalidScene);
        initial=assembly.poses;
        for (BodyId i=0;i<initial.size();++i) solids.push_back(rigid(assembly.solids(i)));
        physics.Init(maxBodies,mutexes,maxPairs,maxContacts,layers,layers,layers);
        auto options=physics.GetPhysicsSettings();
        options.mSpeculativeContactDistance=speculativeDistance;
        options.mPenetrationSlop=penetrationSlop;
        options.mNumVelocitySteps=velocityIterations;
        options.mNumPositionSteps=positionIterations;
        options.mMinVelocityForRestitution=impactSpeed*scale;
        options.mUseBodyPairContactCache=false;
        options.mUseManifoldReduction=false;
        options.mAllowSleeping=false;
        physics.SetPhysicsSettings(options);
        physics.SetGravity(lengthUnits(config.gravity));
        physics.SetContactListener(&contacts);
        build();
    }
    ~World() { clear(); }

    void clear() {
        held=nullptr;
        for (auto* constraint:constraints) physics.RemoveConstraint(constraint);
        constraints.clear();
        auto& api=physics.GetBodyInterface();
        for (auto* body:bodies) {
            auto id=body->GetID();
            api.RemoveBody(id);
            api.DestroyBody(id);
        }
        bodies.clear();
        state.contacts.clear();
    }
    void build() {
        auto& api=physics.GetBodyInterface();
        for (BodyId i=0;i<initial.size();++i) {
            const auto& p=initial[i];
            JPH::BodyCreationSettings settings(solids[i].shape.GetPtr(),lengthUnits(p.translation),quat(p.rotation),
                p.fixed?JPH::EMotionType::Static:JPH::EMotionType::Dynamic,p.fixed?fixedLayer:movingLayer);
            settings.mUserData=i;
            settings.mOverrideMassProperties=JPH::EOverrideMassProperties::MassAndInertiaProvided;
            settings.mMassPropertiesOverride=solids[i].mass;
            settings.mLinearDamping=settings.mAngularDamping=0;
            settings.mMaxLinearVelocity=maxSpeed*scale;
            settings.mMaxAngularVelocity=maxSpin;
            settings.mUseManifoldReduction=false;
            settings.mApplyGyroscopicForce=true;
            if (!p.fixed && solids[i].shape->GetInnerRadius()>0)
                settings.mMotionQuality=JPH::EMotionQuality::LinearCast;
            auto* body=api.CreateBody(settings);
            if (!body) throw std::runtime_error(capacity);
            bodies.push_back(body);
            api.AddBody(body->GetID(),p.fixed?JPH::EActivation::DontActivate:JPH::EActivation::Activate);
        }
        for (const auto& link:config.joints) attach(link);
        state.bodies.resize(initial.size());
        state.joints.resize(config.joints.size());
        sample();
    }

    void attach(const Link& l) {
        if (l.a>=bodies.size() || l.b>=bodies.size() || l.a==l.b ||
            (initial[l.a].fixed && initial[l.b].fixed) ||
            !(l.lower<=0 && l.upper>=0 && l.damping>=0 && l.stiffness>=0) ||
            !std::isfinite(l.lower+l.upper+l.damping+l.stiffness+l.rest))
            throw std::invalid_argument(invalidJoint);
        auto& a=*bodies[l.a];
        auto& b=*bodies[l.b];
        JPH::TwoBodyConstraint* constraint=nullptr;
        if (l.kind==Kind::Fixed) {
            JPH::FixedConstraintSettings joint;
            joint.mAutoDetectPoint=true;
            constraint=joint.Create(a,b);
        } else {
            if (!(norm(l.axis)>0)) throw std::invalid_argument(invalidJoint);
            const auto axis=vec(l.axis/norm(l.axis));
            if (l.kind==Kind::Hinge) {
                if (l.lower < -std::numbers::pi || l.upper>std::numbers::pi) throw std::invalid_argument(invalidJoint);
                JPH::HingeConstraintSettings joint;
                joint.mPoint1=joint.mPoint2=lengthUnits(l.pivot);
                joint.mHingeAxis1=joint.mHingeAxis2=axis;
                joint.mNormalAxis1=joint.mNormalAxis2=axis.GetNormalizedPerpendicular();
                joint.mLimitsMin=float(l.lower);
                joint.mLimitsMax=float(l.upper);
                constraint=joint.Create(a,b);
            } else if (l.kind==Kind::Slide) {
                JPH::SliderConstraintSettings joint;
                joint.SetSliderAxis(axis);
                joint.mAutoDetectPoint=true;
                joint.mLimitsMin=float(l.lower*scale);
                joint.mLimitsMax=float(l.upper*scale);
                constraint=joint.Create(a,b);
            } else throw std::invalid_argument(invalidJoint);
        }
        physics.AddConstraint(constraint);
        constraints.push_back(constraint);
    }

    JointState joint(std::size_t i,bool apply) {
        const auto& l=config.joints[i];
        if (l.kind==Kind::Fixed) return {};
        auto& a=*bodies[l.a];
        auto& b=*bodies[l.b];
        const auto axis=a.GetRotation()*quat(initial[l.a].rotation).Conjugated()*vec(l.axis/norm(l.axis));
        if (l.kind==Kind::Hinge) {
            const auto& hinge=*static_cast<JPH::HingeConstraint*>(constraints[i]);
            const auto speed=axis.Dot(b.GetAngularVelocity()-a.GetAngularVelocity());
            if (apply) {
                auto t=axis*float(-speed*l.damping*squaredScale);
                if (b.IsDynamic()) b.AddTorque(t);
                if (a.IsDynamic()) a.AddTorque(-t);
            }
            return {hinge.GetCurrentAngle(),speed,0};
        }
        const auto& slider=*static_cast<JPH::SliderConstraint*>(constraints[i]);
        const double position=slider.GetCurrentPosition()/scale;
        const auto point=b.GetCenterOfMassPosition();
        const auto speed=axis.Dot(b.GetLinearVelocity()-a.GetPointVelocity(point))/scale;
        const double spring=l.stiffness*(l.rest-position);
        if (apply) {
            const auto f=axis*float((spring-l.damping*speed)*scale);
            if (b.IsDynamic()) b.AddForce(f);
            if (a.IsDynamic()) a.AddForce(-f,point);
        }
        return {position,speed,spring};
    }

    void sample() {
        for (std::size_t i=0;i<bodies.size();++i) {
            const auto& b=*bodies[i];
            auto q=(b.GetRotation()*quat(initial[i].rotation).Conjugated()).Normalized();
            auto displacement=b.GetPosition()-q*lengthUnits(initial[i].translation);
            if (!std::isfinite(displacement.LengthSq()+b.GetLinearVelocity().LengthSq()+b.GetAngularVelocity().LengthSq()))
                throw std::runtime_error(invalidMotion);
            state.bodies[i]={xyz(displacement)/scale,{q.GetW(),q.GetX(),q.GetY(),q.GetZ()},
                xyz(b.GetLinearVelocity())/scale,xyz(b.GetAngularVelocity())};
        }
        for (std::size_t i=0;i<constraints.size();++i) state.joints[i]=joint(i,false);
    }
    void update(float h) {
        if (held) {
            const auto point=held->GetCenterOfMassPosition()+held->GetRotation()*local;
            auto force=(target-point)*grabRate-held->GetPointVelocity(point)*handDamping;
            const auto magnitude=force.Length();
            if (magnitude>maxHandForce*scale) force*=maxHandForce*scale/magnitude;
            held->AddForce(force,point);
        }
        for (std::size_t i=0;i<constraints.size();++i) joint(i,true);
        if (physics.Update(h,1,&temporary,&jobs)!=JPH::EPhysicsUpdateError::None)
            throw std::runtime_error(capacity);
    }
};

System::System(Assembly assembly, Config config) {
    static Runtime runtime;
    world_=std::make_unique<World>(std::move(assembly),std::move(config));
}
System::~System()=default;
void System::reset() { world_->clear(); world_->build(); }
const State& System::state() const { return world_->state; }
void System::grab(BodyId id,Vec3 point) {
    auto& w=*world_;
    auto* body=w.bodies.at(id);
    if (body->IsStatic()) throw std::invalid_argument(fixedGrab);
    w.target=lengthUnits(point);
    w.held=body;
    w.local=body->GetRotation().Conjugated()*(w.target-body->GetCenterOfMassPosition());
    w.handDamping=critical*std::sqrt(w.solids[id].mass.mMass*grabRate);
}
void System::drag(Vec3 target) { world_->target=lengthUnits(target); }
void System::release() { world_->held=nullptr; }
const State& System::step(double seconds) {
    if (!(seconds>0 && seconds<=maxFrame)) throw std::invalid_argument(badStep);
    const int count=int(std::ceil(seconds/maxStep));
    const float h=float(seconds/count);
    if (!(h>0)) throw std::invalid_argument(badStep);
    // Report encounters over the requested interval, including brief impacts
    // that separate before the final substep.
    world_->state.contacts.clear();
    for (int i=0;i<count;++i) world_->update(h);
    world_->sample();
    return state();
}
} // namespace cad::mechanism
