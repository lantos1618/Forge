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
#include <Jolt/Physics/Constraints/DistanceConstraint.h>
#include <Jolt/Physics/Constraints/HingeConstraint.h>
#include <Jolt/Physics/Constraints/SliderConstraint.h>
#include "air_step.hpp"
#include "air_mask.hpp"
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <numbers>
#include <stdexcept>
#include <string_view>
#include <utility>

namespace cad::mechanism {
namespace {
// Jolt works near unit scale. Use centimetres, kg and seconds internally.
// Forces scale with length, moments and inertia with its square.
constexpr float scale=100, squaredScale=scale*scale;
constexpr double maxStep=0.00025, maxFrame=10;
// Short, thick flexure chains excite higher bending modes than the rigid demo.
constexpr double maxFlexureStep=0.000125;
// Resolve the brief lift between the two stops even on long viewer frames.
constexpr double maxValveStep=50.e-6;
constexpr auto invalidValve="Quick exhaust needs separate pilot and cylinder slides. Pilot travel opens toward the negative stop";
constexpr auto noValve="This mechanism has no quick exhaust valve";
constexpr auto invalidOutlet="A free air domain needs a valve on a fixed housing";
constexpr auto backendVariable="FORGE_AIR_BACKEND", autoBackend="auto";
constexpr auto badBackend="FORGE_AIR_BACKEND must be auto, cpu, metal or coupled";
constexpr auto unsupportedCoupling="Coupled Metal requires independent fixed-frame slides and axial drive coils";
constexpr double activeContactStep=75.e-6, idleContactStep=250.e-6;
constexpr double cellFraction=0.25, axisTolerance=1.e-6;
constexpr auto noGPU="Metal air requested but no Metal device is available";
constexpr unsigned maxBodies=128, maxPairs=8192, maxContacts=16384, mutexes=1;
constexpr unsigned velocityIterations=20, positionIterations=6;
constexpr float hullTolerance=1e-5f, penetrationSlop=0.0002f, speculativeDistance=0.01f;
constexpr float impactSpeed=0.2f;
constexpr float minScale=1e-6f;
constexpr float grabRate=1200, maxHandForce=35, maxSpeed=200, maxSpin=1000;
constexpr float critical=2;
constexpr double endMassFraction=0.5, maxPhaseStep=0.18, seatTolerance=1.e-7;
constexpr double minSpringStep=1.e-6;
constexpr auto invalidSpring="Invalid spring seats or initial span below solid height";
constexpr auto stiffSpring="Spring stiffness requires substeps shorter than one microsecond";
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

// Only batch independent degrees of freedom. General linked assemblies still
// require the constraint graph to be resolved between mechanical substeps.
bool canBatch(const Config& config,const std::vector<resolver::Pose>& poses) {
    const auto& q=*config.quickExhaust;
    std::array<bool,maxBodies> guided{},spring{};
    for (std::size_t i=0;i<config.joints.size();++i) {
        const auto& j=config.joints[i];
        if (j.kind!=Kind::Slide || j.a>=poses.size() || j.b>=poses.size() ||
            !poses[j.a].fixed || poses[j.b].fixed || guided[j.b]) return false;
        if (i!=q.pilot && i!=q.cylinder && (j.chamber || j.stiffness)) return false;
        guided[j.b]=true;
    }
    for (const auto& s:config.coils) {
        bool matched=false;
        for (auto i:{q.pilot,q.cylinder}) {
            const auto& j=config.joints[i];
            if (!((s.a==j.a && s.b==j.b) || (s.b==j.a && s.a==j.b))) continue;
            const auto delta=s.end-s.start;
            if (spring[j.b] || std::abs(dot(delta,j.axis))<(1-axisTolerance)*norm(delta)*norm(j.axis))
                return false;
            spring[j.b]=matched=true;
        }
        if (!matched) return false;
    }
    return true;
}

std::unique_ptr<air::Accelerator> airBackend([[maybe_unused]] air::Domain& domain,bool eligible) {
    const auto selected=std::getenv(backendVariable);
    const std::string_view backend=selected ? selected : autoBackend;
    if (backend==air::cpuBackend) return {};
    if (backend!=autoBackend && backend!=air::metalBackend && backend!=air::coupledBackend)
        throw std::invalid_argument(badBackend);
    if (backend==air::coupledBackend && !eligible) throw std::invalid_argument(unsupportedCoupling);
#if defined(__APPLE__) && !defined(FORGE_PORTABLE_CPU)
    if (auto gpu=air::createMetal(domain)) {
        if (eligible && backend!=air::metalBackend) domain.state.backend=air::coupledBackend;
        return gpu;
    }
#endif
    if (backend!=autoBackend) throw std::runtime_error(noGPU);
    return {};
}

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

Rigid rigid(const std::vector<Solid3D>& solids,std::vector<MassProperties> props) {
    Rigid out;
    JPH::StaticCompoundShapeSettings compound;
    Vec3 center{};
    double total=0;
    for (const auto& end:props) {
        total+=end.mass;
        center+=end.center*end.mass;
    }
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
    struct Wire {
        coil::Result properties;
        JPH::Vec3 localA{}, localB{};
    };
    Config config;
    std::vector<resolver::Pose> initial;
    std::vector<Rigid> solids;
    std::vector<JPH::Body*> bodies;
    std::vector<JPH::TwoBodyConstraint*> constraints;
    std::vector<Wire> wires;
    std::vector<std::optional<chamber::Gas>> chambers;
    std::optional<qev::Valve> valve;
    std::optional<air::Domain> domain;
    std::unique_ptr<air::Accelerator> accelerator;
    std::vector<air::RigidBody> gpuBodies;
    std::optional<air::Mask> mask;
    bool supplying=true;
    double peakVentFlow{}, peakExhaustFlow{};
    double timeLimit=maxStep;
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
        // Axial reduction. Lump half of the wire's mass at each seat, in
        // that body's design coordinates, before building its mass tensor.
        std::vector<std::vector<MassProperties>> ends(initial.size());
        for (const auto& s:config.coils) {
            if (s.a>=initial.size() || s.b>=initial.size() || s.a==s.b)
                throw std::invalid_argument(invalidSpring);
            auto result=coil::solve(s.wire);
            if (!(norm(s.end-s.start)+seatTolerance>=result.solidHeight))
                throw std::invalid_argument(invalidSpring);
            const auto addEnd=[&](BodyId id,Vec3 point) {
                const auto& pose=initial[id];
                auto center=xyz(quat(pose.rotation).Conjugated()*vec(point-pose.translation));
                ends[id].push_back({endMassFraction*result.mass,0,center,{},0});
            };
            addEnd(s.a,s.start);
            addEnd(s.b,s.end);
            wires.push_back({std::move(result)});
        }
        for (BodyId i=0;i<initial.size();++i)
            solids.push_back(rigid(assembly.solids(i),std::move(ends[i])));
        physics.Init(maxBodies,mutexes,maxPairs,maxContacts,layers,layers,layers);
        auto options=physics.GetPhysicsSettings();
        options.mSpeculativeContactDistance=speculativeDistance;
        options.mPenetrationSlop=penetrationSlop;
        options.mNumVelocitySteps=velocityIterations;
        options.mNumPositionSteps=positionIterations;
        options.mMinVelocityForRestitution=impactSpeed*scale;
        // Multipart seat faces can span many convex pieces. Reuse resting
        // manifolds for the small steps of pilot-operated mechanisms.
        options.mUseBodyPairContactCache=config.quickExhaust.has_value();
        options.mUseManifoldReduction=config.outlet.has_value();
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
        chambers.clear();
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
        previousPilot=previousRam=0;
        timeLimit=maxStep;
        if (config.outlet && !config.quickExhaust) throw std::invalid_argument(invalidOutlet);
        if (const auto& v=config.quickExhaust) {
            if (v->pilot>=config.joints.size() || v->cylinder>=config.joints.size())
                throw std::invalid_argument(invalidValve);
            const auto& p=config.joints[v->pilot];
            const auto& c=config.joints[v->cylinder];
            if (!p.chamber || !c.chamber || p.kind!=Kind::Slide || c.kind!=Kind::Slide ||
                p.lower>=0 || p.upper!=0 || p.lower+p.chamber->initialLength<=0 ||
                c.lower+c.chamber->initialLength<=0)
                throw std::invalid_argument(invalidValve);
            valve.emplace(*v,*p.chamber,*c.chamber);
            if (config.outlet) {
                if (p.a>=initial.size() || !initial[p.a].fixed) throw std::invalid_argument(invalidOutlet);
                domain.emplace(*config.outlet,v->exhaustBore,*c.chamber);
                accelerator=airBackend(*domain,canBatch(config,initial));
                domain->state.adaptive=config.outlet->adaptive && domain->state.backend==air::coupledBackend;
                mask.emplace(domain->state.grid,scale);
            }
            supplying=true;
            peakVentFlow=peakExhaustFlow=0;
            valve->advance(0,0,0,supplying);
            timeLimit=std::min(timeLimit,maxValveStep);
        }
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
            // The guide leaves only axial travel. Let Jolt merge the many
            // coplanar patches of a tessellated seat, only for its two bodies.
            // Other pairs still report contacts separately per CAD child.
            settings.mUseManifoldReduction=false;
            if (domain) {
                const auto& pilot=config.joints[config.quickExhaust->pilot];
                settings.mUseManifoldReduction=i==pilot.a || i==pilot.b;
            }
            settings.mApplyGyroscopicForce=true;
            if (!p.fixed && solids[i].shape->GetInnerRadius()>0)
                settings.mMotionQuality=JPH::EMotionQuality::LinearCast;
            auto* body=api.CreateBody(settings);
            if (!body) throw std::runtime_error(capacity);
            bodies.push_back(body);
            api.AddBody(body->GetID(),p.fixed?JPH::EActivation::DontActivate:JPH::EActivation::Activate);
        }
        for (const auto& link:config.joints) attach(link);
        state.coils.assign(wires.size(),{});
        for (std::size_t i=0;i<wires.size();++i) attachWire(i);
        state.bodies.resize(initial.size());
        state.joints.assign(config.joints.size(),{});
        if (mask && mask->update(bodies)) {
            domain->geometry(mask->solid,mask->walls);
            if (accelerator) accelerator->upload(*domain);
        }
        sample();
    }

    void attachWire(std::size_t i) {
        auto& w=wires[i];
        const auto& s=config.coils[i];
        auto& a=*bodies[s.a];
        auto& b=*bodies[s.b];
        JPH::DistanceConstraintSettings stop;
        stop.mPoint1=lengthUnits(s.start);
        stop.mPoint2=lengthUnits(s.end);
        w.localA=a.GetRotation().Conjugated()*(stop.mPoint1-a.GetCenterOfMassPosition());
        w.localB=b.GetRotation().Conjugated()*(stop.mPoint2-b.GetCenterOfMassPosition());
        if (a.IsStatic() && b.IsStatic()) return;
        // A one-sided geometric limit at coil bind. Beyond free length the
        // seats can separate without pulling one another back together.
        stop.mMinDistance=float(w.properties.solidHeight*scale);
        stop.mMaxDistance=std::numeric_limits<float>::max();
        auto* constraint=stop.Create(a,b);
        physics.AddConstraint(constraint);
        constraints.push_back(constraint);
        // Bound the frequency using a conservative upper bound on the
        // inverse point mass over arbitrary directions, including rotation.
        auto compliance=[](const JPH::Body& body,JPH::Vec3 local) {
            if (body.IsStatic()) return 0.f;
            auto inertia=body.GetInverseInertia();
            return body.GetMotionProperties()->GetInverseMass()
                +local.LengthSq()*(inertia(0,0)+inertia(1,1)+inertia(2,2));
        };
        const auto inverseMass=compliance(a,w.localA)+compliance(b,w.localB);
        timeLimit=std::min(timeLimit,maxPhaseStep/std::sqrt(w.properties.rate*inverseMass));
        if (timeLimit<minSpringStep) throw std::invalid_argument(stiffSpring);
    }

    void wireForce(std::size_t i,bool apply) {
        const auto& s=config.coils[i];
        const auto& w=wires[i];
        auto& a=*bodies[s.a];
        auto& b=*bodies[s.b];
        const auto x=a.GetCenterOfMassPosition()+a.GetRotation()*w.localA;
        const auto y=b.GetCenterOfMassPosition()+b.GetRotation()*w.localB;
        const auto delta=y-x;
        const auto length=delta.Length();
        if (!(length>0)) throw std::runtime_error(invalidSpring);
        const auto direction=delta/length;
        auto& sample=state.coils[i];
        sample.span=double(length)/scale;
        sample.bound=sample.span<=w.properties.solidHeight+seatTolerance;
        // Single-precision world transforms can perturb an unloaded seat by a few nm.
        sample.compression=sample.span+seatTolerance>=s.wire.freeLength ? 0.
            : s.wire.freeLength-std::max(sample.span,w.properties.solidHeight);
        sample.force=w.properties.rate*sample.compression;
        sample.stress=w.properties.peakStressPerMetre*sample.compression;
        sample.peakStress=std::max(sample.peakStress,sample.stress);
        if (apply) {
            const auto f=direction*float(sample.force*scale);
            if (a.IsDynamic()) a.AddForce(-f,x);
            if (b.IsDynamic()) b.AddForce(f,y);
            return;
        }
        // Report the component along a shared slide, without applying it twice.
        for (std::size_t j=0;j<config.joints.size();++j) {
            const auto& link=config.joints[j];
            if (link.kind!=Kind::Slide) continue;
            if (!((s.a==link.a && s.b==link.b) || (s.b==link.a && s.a==link.b))) continue;
            const auto axis=bodies[link.a]->GetRotation()*quat(initial[link.a].rotation).Conjugated()
                *vec(link.axis/norm(link.axis));
            state.joints[j].springForce+=(s.b==link.b?1:-1)*sample.force*direction.Dot(axis);
        }
    }

    // Bound the mechanical timestep by the stiffest attainable gas spring.
    // Reuse the same estimate when the supply changes during a run.
    double chamberStep(const Link& l,double supply) const {
        const auto& c=*l.chamber;
        const auto area=std::numbers::pi*c.bore*c.bore/4;
        const auto minLength=c.initialLength+l.lower;
        const auto pressure=std::max(supply,c.pressure)*std::pow(c.initialLength/minLength,c.gamma)
            +(c.gamma-1)*c.heatJ/(area*minLength)*std::pow((c.initialLength+l.upper)/minLength,c.gamma-1);
        const auto rate=c.gamma*pressure*area/minLength+l.stiffness;
        const auto inverseMass=[](const JPH::Body& body){
            return body.IsStatic()?0.f:body.GetMotionProperties()->GetInverseMass();
        };
        const auto omega=std::sqrt(rate*(inverseMass(*bodies[l.a])+inverseMass(*bodies[l.b])));
        if (!std::isfinite(omega)) throw std::invalid_argument(invalidJoint);
        const auto limit=maxPhaseStep/omega;
        if (limit<minSpringStep) throw std::invalid_argument(stiffSpring);
        return limit;
    }
    void attach(const Link& l) {
        if (l.a>=bodies.size() || l.b>=bodies.size() || l.a==l.b ||
            (initial[l.a].fixed && initial[l.b].fixed) ||
            !(l.lower<=0 && l.upper>=0 && l.damping>=0 && l.stiffness>=0) ||
            !std::isfinite(l.lower+l.upper+l.damping+l.stiffness+l.rest))
            throw std::invalid_argument(invalidJoint);
        auto& a=*bodies[l.a];
        auto& b=*bodies[l.b];
        const auto& f=l.flexure;
        const bool elastic=f.width || f.thickness || f.length || f.youngsModulus;
        if (elastic) timeLimit=std::min(timeLimit,maxFlexureStep);
        chambers.emplace_back();
        if (l.chamber) {
            const auto& c=*l.chamber;
            if (l.kind!=Kind::Slide || !(l.lower+c.initialLength>0))
                throw std::invalid_argument(invalidJoint);
            chambers.back().emplace(c);
            const auto& q=config.quickExhaust;
            const auto i=chambers.size()-1;
            const bool connected=q && (q->pilot==i || q->cylinder==i);
            timeLimit=std::min(timeLimit,chamberStep(l,connected?q->supply:c.pressure));
            // The open-system energy and mass balance owns connected volumes.
            if (connected) chambers.back().reset();
        }
        if (elastic && !(l.kind==Kind::Hinge && f.width>0 && f.thickness>0 && f.length>0 &&
              f.youngsModulus>0 && f.rate()>0 && std::isfinite(float(f.rate()*squaredScale))))
            throw std::invalid_argument(invalidJoint);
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
                // Jolt's angular spring solves the elastic and viscous
                // moments together with all neighbouring constraints.
                if (elastic) joint.mMotorSettings.mSpringSettings={
                    JPH::ESpringMode::StiffnessAndDamping,
                    float(f.rate()*squaredScale),float(l.damping*squaredScale)};
                constraint=joint.Create(a,b);
                if (elastic) static_cast<JPH::HingeConstraint*>(constraint)->SetMotorState(JPH::EMotorState::Position);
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

    const chamber::Gas* gasAt(std::size_t i) const {
        if (valve) {
            if (config.quickExhaust->pilot==i) return &valve->pilot;
            if (config.quickExhaust->cylinder==i) return &valve->cylinder;
        }
        return chambers[i] ? &*chambers[i] : nullptr;
    }
    void sampleGas(double seconds,std::vector<GasSample>& trace) const {
        for (std::size_t i=0;i<chambers.size();++i) {
            if (const auto* gas=gasAt(i)) {
                const bool pilot=valve && config.quickExhaust->pilot==i;
                trace.push_back({seconds,i,gas->pressure,pilot ? valve->ventFlow : 0.});
                if (pilot && domain)
                    trace.back().exteriorPa=accelerator ? accelerator->exteriorPressurePa(*domain)
                                                        : domain->exteriorPressurePa();
            }
        }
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
            if (l.flexure.youngsModulus>0) {
                const auto theta=hinge.GetCurrentAngle();
                const auto stress=l.flexure.fibreStress(theta);
                auto& peak=state.joints[i].peakStress;
                peak=std::max(peak,stress);
                return {theta,speed,0,-l.flexure.rate()*theta,stress,peak};
            }
            if (apply) {
                auto t=axis*float(-speed*l.damping*squaredScale);
                if (b.IsDynamic()) b.AddTorque(t);
                if (a.IsDynamic()) a.AddTorque(-t);
            }
            return {hinge.GetCurrentAngle(),speed,0};
        }
        const auto& slider=*static_cast<JPH::SliderConstraint*>(constraints[i]);
        const double position=double(slider.GetCurrentPosition())/scale;
        const auto point=b.GetCenterOfMassPosition();
        const auto speed=axis.Dot(b.GetLinearVelocity()-a.GetPointVelocity(point))/scale;
        const double spring=l.stiffness*(l.rest-position);
        JointState result{position,speed,spring};
        if (const auto* gas=gasAt(i)) {
            result.pressure=gas->pressure;
            result.temperature=gas->temperature;
            result.volume=gas->volume;
            result.gasForce=gas->force;
            result.heatAdded=gas->heatAdded;
        }
        if (apply) {
            const auto f=axis*float((result.gasForce+spring-l.damping*speed)*scale);
            if (b.IsDynamic()) b.AddForce(f);
            if (a.IsDynamic()) a.AddForce(-f,point);
        }
        return result;
    }

    void sample() {
        if (domain) {
            if (accelerator) accelerator->download(*domain);
            state.air=domain->snapshot();
        }
        if (valve) state.quickExhaust=ValveState{supplying,valve->inletFlow,valve->ventFlow,
            valve->transferFlow,valve->exhaustFlow,valve->lipGap,valve->pilotMass,valve->cylinderMass,
            peakVentFlow,peakExhaustFlow};
        for (std::size_t i=0;i<bodies.size();++i) {
            const auto& b=*bodies[i];
            auto q=(b.GetRotation()*quat(initial[i].rotation).Conjugated()).Normalized();
            auto displacement=b.GetPosition()-q*lengthUnits(initial[i].translation);
            if (!std::isfinite(displacement.LengthSq()+b.GetLinearVelocity().LengthSq()+b.GetAngularVelocity().LengthSq()))
                throw std::runtime_error(invalidMotion);
            state.bodies[i]={xyz(displacement)/scale,{q.GetW(),q.GetX(),q.GetY(),q.GetZ()},
                xyz(b.GetLinearVelocity())/scale,xyz(b.GetAngularVelocity())};
        }
        for (std::size_t i=0;i<config.joints.size();++i) state.joints[i]=joint(i,false);
        for (std::size_t i=0;i<wires.size();++i) wireForce(i,false);
    }
    void prepareAir() {
        auto& air=*domain;
        const auto& grid=air.state.grid;
        if (mask->update(bodies)) {
            if (accelerator) accelerator->download(air);
            air.geometry(mask->solid,mask->walls);
            if (accelerator) accelerator->upload(air);
        }
        for (auto& w:air.walls) {
            if (w.id>=bodies.size() || bodies[w.id]->IsStatic()) continue;
            const auto velocity=bodies[w.id]->GetPointVelocity(lengthUnits(air.center(w.cell)));
            w.velocity=dot(xyz(velocity),grid.axes[w.axis])/scale;
        }
        air.begin();
    }
    void stepAir(double pilot,double ram,double h) {
        prepareAir();
        auto& air=*domain;
        const auto& grid=air.state.grid;
        // Integrate valve and grid on the same acoustic substeps. Interpolate
        // the displacement actually resolved by the constraints for P dV work.
        air::Interval step{previousPilot,pilot,previousRam,ram,h,supplying};
        if (accelerator) accelerator->advance(air,*valve,step);
        else while (step.remaining()>0) {
            const double dt=std::min(step.remaining(),air.stableStep());
            step.tick(*valve,air.port(),dt);
            air.advance(dt,valve->flux);
        }
        peakVentFlow=std::max(peakVentFlow,step.peakVent);
        peakExhaustFlow=std::max(peakExhaustFlow,step.peakExhaust);
        previousPilot=pilot;
        previousRam=ram;
        valve->pressureLoad(air.state.outletPressure);
        valve->inletFlow=step.in/h;
        valve->ventFlow=step.vent/h;
        valve->transferFlow=step.lip/h;
        valve->exhaustFlow=step.out/h;
        // The exact opposite of each face's accumulated pressure impulse
        // acts on its owner, at the same line of action (including torque).
        for (const auto& w:air.walls) {
            if (!w.impulse || w.id>=bodies.size() || bodies[w.id]->IsStatic()) continue;
            bodies[w.id]->AddImpulse(lengthUnits(grid.axes[w.axis]*w.impulse),lengthUnits(air.center(w.cell)));
        }
    }
    double previousPilot{},previousRam{};
    double travel(std::size_t index) const {
        return double(static_cast<JPH::SliderConstraint*>(constraints[index])->GetCurrentPosition())/scale;
    }
    air::Slide drive(const Link& j,double position) const {
        const auto& b=*bodies[j.b];
        const auto axis=j.axis/norm(j.axis);
        air::Slide s{};
        s.position=std::clamp(position,j.lower,j.upper);
        s.speed=dot(xyz(b.GetLinearVelocity()),axis)/scale;
        s.inverseMass=b.GetMotionProperties()->GetInverseMass();
        s.acceleration=dot(config.gravity,axis);
        s.lower=j.lower;
        s.upper=j.upper;
        s.damping=j.damping;
        s.stiffness=j.stiffness;
        s.rest=j.rest;
        for (std::size_t i=0;i<wires.size();++i) {
            const auto& wire=config.coils[i];
            if (wire.a!=j.b && wire.b!=j.b) continue;
            const auto& p=wires[i].properties;
            s.coilRate=p.rate;
            s.freeLength=wire.wire.freeLength;
            s.solidLength=p.solidHeight;
            s.initialSpan=norm(wire.end-wire.start);
            s.slope=dot(axis,wire.end-wire.start)*(wire.b==j.b ? 1 : -1)/s.initialSpan;
            const float bind=(s.solidLength-s.initialSpan)/s.slope;
            if (s.slope<0) s.upper=std::min(s.upper,bind);
            else s.lower=std::max(s.lower,bind);
        }
        return s;
    }

    unsigned stepCoupled(float h,unsigned available) {
        prepareAir();
        auto& air=*domain;
        const auto& grid=air.state.grid;
        const auto& q=*config.quickExhaust;
        const auto& pilot=config.joints[q.pilot];
        const auto& ram=config.joints[q.cylinder];
        const auto project=[&](Vec3 v,float w=0) -> air::Vector {
            return {float(dot(v,grid.axes[0])),float(dot(v,grid.axes[1])),float(dot(v,grid.axes[2])),w};
        };
        const auto world=[&](const air::Vector& v) { return air.world({v[0],v[1],v[2]}); };
        gpuBodies.assign(bodies.size(),{});
        double limit=!air.state.active && supplying ? idleContactStep : activeContactStep;
        for (std::size_t i=0;i<bodies.size();++i) {
            const auto& b=*bodies[i];
            if (b.IsStatic()) continue;
            auto& g=gpuBodies[i];
            const auto v=xyz(b.GetLinearVelocity())/scale;
            const auto w=xyz(b.GetAngularVelocity());
            const double speed=norm(v)+norm(w)*b.GetShape()->GetLocalBounds().GetExtent().Length()/scale;
            if (speed>0) limit=std::min(limit,cellFraction*grid.spacing/speed);
            g.centreAndInverseMass=project(xyz(b.GetCenterOfMassPosition())/scale-grid.first,
                                           b.GetMotionProperties()->GetInverseMass());
            if (i==pilot.b || i==ram.b) continue;
            g.velocity=project(v);
            g.omega=project(w);
            g.acceleration=project(config.gravity);
            const auto inertia=b.GetInverseInertia();
            for (unsigned k=0;k<grid.axes.size();++k)
                g.inverseInertia[k]=project(xyz(inertia*vec(grid.axes[k]))*squaredScale);
        }
        for (const auto& j:config.joints)
            gpuBodies[j.b].slideAxis=project(j.axis/norm(j.axis),j.damping);
        air::Batch batch{};
        batch.bodies=gpuBodies;
        batch.params=air::valveParams(q,*pilot.chamber,*ram.chamber);
        batch.valve=air::valveState(*valve);
        batch.slides[0]=drive(pilot,previousPilot);
        batch.slides[1]=drive(ram,previousRam);
        batch.valve.lift=std::max(0.f,-batch.slides[0].position);
        batch.dt=h;
        batch.steps=unsigned(std::clamp(std::floor(limit/h),1.,double(available)));
        batch.supplying=supplying;
        const unsigned advanced=batch.steps;
        // With both slides bearing on their upper stops and a closed seat,
        // forward charging can only increase ram thrust. The one-way lip
        // cannot equalize past the pilot. Use the minimum possible seat
        // thrust to check the pilot also stays pinned. The valve still
        // subcycles on its own swept-volume and acoustic turnover limits.
        const auto pinned=[](const air::Slide& s,double minGas) {
            const double span=s.initialSpan+s.slope*s.upper;
            const double coil=s.slope*s.coilRate*std::max(0.,s.freeLength-span);
            return s.position>=s.upper-seatTolerance && s.speed==0 &&
                s.acceleration+s.inverseMass*(minGas+coil+s.stiffness*(s.rest-s.upper))>0;
        };
        const auto& p=batch.params;
        const double minSeat=(valve->cylinder.pressure-p.ambient)*p.seatArea;
        if (supplying && !air.needsTransport({}) &&
            previousPilot==0 && valve->pilot.pressure<=q.supply &&
            valve->pilot.pressure>=valve->cylinder.pressure && valve->cylinder.pressure>=p.ambient &&
            pinned(batch.slides[0],minSeat) && pinned(batch.slides[1],valve->cylinder.force)) {
            batch.dt*=advanced;
            batch.steps=1;
        }
        accelerator->integrate(air,batch);

        // Jolt projects the swept motion onto contacts/constraints. Gravity
        // and the pressure impulses are already in the Metal velocities.
        const auto duration=double(advanced)*h;
        for (std::size_t i=0;i<bodies.size();++i) {
            auto& b=*bodies[i];
            if (b.IsStatic() || i==pilot.b || i==ram.b) continue;
            b.SetLinearVelocityClamped(lengthUnits(world(gpuBodies[i].velocity)));
            b.SetAngularVelocityClamped(vec(world(gpuBodies[i].omega)));
        }
        const auto sweep=[&](const Link& j,const air::Slide& s,double previous) {
            const auto axis=j.axis/norm(j.axis);
            const auto v=(s.position-previous)/duration+dot(world(gpuBodies[j.b].velocity),axis);
            bodies[j.b]->SetLinearVelocityClamped(lengthUnits(axis*v));
        };
        sweep(pilot,batch.slides[0],previousPilot);
        sweep(ram,batch.slides[1],previousRam);
        physics.SetGravity(JPH::Vec3::sZero());
        const auto result=physics.Update(float(duration),1,&temporary,&jobs);
        physics.SetGravity(lengthUnits(config.gravity));
        if (result!=JPH::EPhysicsUpdateError::None) throw std::runtime_error(capacity);
        ++air.state.contactSteps;
        previousPilot=travel(q.pilot);
        previousRam=travel(q.cylinder);
        const auto finish=[&](const Link& j,const air::Slide& s,double position) {
            // A contact that truncated the sweep owns the corrected velocity.
            if (std::abs(position-s.position)>seatTolerance) return;
            const auto axis=j.axis/norm(j.axis);
            const auto v=s.speed+dot(world(gpuBodies[j.b].velocity),axis);
            bodies[j.b]->SetLinearVelocityClamped(lengthUnits(axis*v));
        };
        finish(pilot,batch.slides[0],previousPilot);
        finish(ram,batch.slides[1],previousRam);
        for (std::size_t k=0;k<wires.size();++k) {
            const auto& wire=config.coils[k];
            const auto& s=batch.slides[wire.a==pilot.b || wire.b==pilot.b ? 0 : 1];
            auto& peak=state.coils[k].peakStress;
            peak=std::max(peak,s.maxCompression*wires[k].properties.peakStressPerMetre);
        }
        const auto& gas=batch.valve;
        valve->restore(previousPilot,previousRam,
            {gas.pilotVolume,double(gas.pilotPressure)+gas.pilotPressureTail,
             double(gas.pilotMass)+gas.pilotMassTail},
            {gas.ramVolume,double(gas.ramPressure)+gas.ramPressureTail,
             double(gas.ramMass)+gas.ramMassTail},air.state.outletPressure);
        valve->inletFlow=batch.inlet/duration;
        valve->ventFlow=batch.vent/duration;
        valve->transferFlow=batch.transfer/duration;
        valve->exhaustFlow=batch.exhaust/duration;
        peakVentFlow=std::max(peakVentFlow,batch.peakVent);
        peakExhaustFlow=std::max(peakExhaustFlow,batch.peakExhaust);
        return advanced;
    }
    void update(float h) {
        if (held) {
            const auto point=held->GetCenterOfMassPosition()+held->GetRotation()*local;
            auto force=(target-point)*grabRate-held->GetPointVelocity(point)*handDamping;
            const auto magnitude=force.Length();
            if (magnitude>maxHandForce*scale) force*=maxHandForce*scale/magnitude;
            held->AddForce(force,point);
        }
        for (std::size_t i=0;i<config.joints.size();++i) joint(i,true);
        for (std::size_t i=0;i<wires.size();++i) wireForce(i,true);
        if (physics.Update(h,1,&temporary,&jobs)!=JPH::EPhysicsUpdateError::None)
            throw std::runtime_error(capacity);
        if (domain) ++domain->state.contactSteps;
        // Work follows the constrained displacement, including contact stops.
        for (std::size_t i=0;i<chambers.size();++i) if (chambers[i])
            chambers[i]->advance(travel(i),h);
        if (valve) {
            const auto& q=*config.quickExhaust;
            if (domain) stepAir(travel(q.pilot),travel(q.cylinder),h);
            else valve->advance(travel(q.pilot),travel(q.cylinder),h,supplying);
            peakVentFlow=std::max(peakVentFlow,valve->ventFlow);
            peakExhaustFlow=std::max(peakExhaustFlow,valve->exhaustFlow);
        }
    }
};

System::System(Assembly assembly, Config config) {
    static Runtime runtime;
    world_=std::make_unique<World>(std::move(assembly),std::move(config));
}
System::~System()=default;
void System::reset() { world_->clear(); world_->build(); }
void System::setSupplyPressure(double pressure) {
    auto& w=*world_;
    if (!w.valve) throw std::logic_error(noValve);
    auto& v=*w.config.quickExhaust;
    // A lower regulator setting cannot instantly empty a charged cylinder.
    // Retain the tighter step bound until the next reset.
    const auto limit=std::min({w.timeLimit,w.chamberStep(w.config.joints[v.pilot],pressure),
                               w.chamberStep(w.config.joints[v.cylinder],pressure)});
    w.valve->setSupplyPressure(pressure);
    w.timeLimit=limit;
    v.supply=pressure;
}
void System::setSupply(bool supplying) {
    auto& w=*world_;
    if (!w.valve) throw std::logic_error(noValve);
    if (supplying==w.supplying) return;
    const auto& v=*w.config.quickExhaust;
    const auto port=w.domain ? w.domain->port() : qev::Port{};
    w.valve->advance(w.state.joints[v.pilot].position,w.state.joints[v.cylinder].position,0,supplying,
                     w.domain ? &port : nullptr);
    w.supplying=supplying;
    w.peakVentFlow=w.peakExhaustFlow=0;
    w.sample();
}
const State& System::state() const { return world_->state; }
const coil::Result& System::coilProperties(std::size_t i) const { return world_->wires.at(i).properties; }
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
    return advance(seconds,nullptr);
}
const State& System::step(double seconds,std::vector<GasSample>& trace) {
    trace.clear();
    return advance(seconds,&trace);
}
const State& System::advance(double seconds,std::vector<GasSample>* trace) {
    if (!(seconds>0 && seconds<=maxFrame)) throw std::invalid_argument(badStep);
    const int count=int(std::ceil(seconds/world_->timeLimit));
    const float h=float(seconds/count);
    if (!(h>0)) throw std::invalid_argument(badStep);
    // Report encounters over the requested interval, including brief impacts
    // that separate before the final substep.
    world_->state.contacts.clear();
    // Integrate every substep so an entire vent pulse between two viewer
    // frames remains measurable. Expose means over this call, in kg/s.
    ValveState total{};
    for (int i=0;i<count;) {
        unsigned advanced=1;
        if (!world_->held && world_->domain && world_->domain->state.backend==air::coupledBackend)
            advanced=world_->stepCoupled(h,count-i);
        else world_->update(h);
        i+=advanced;
        // The clock follows the requested duration, avoiding float-step
        // drift. Sample completed substeps without publishing the full grid.
        if (trace) world_->sampleGas(seconds*(double(i)/count),*trace);
        const double interval=double(h)*advanced;
        if (const auto& v=world_->valve) {
            total.inletFlow+=v->inletFlow*interval;
            total.ventFlow+=v->ventFlow*interval;
            total.exhaustFlow+=v->exhaustFlow*interval;
            total.transferFlow+=v->transferFlow*interval;
        }
    }
    world_->sample();
    if (auto& v=world_->state.quickExhaust) {
        v->inletFlow=total.inletFlow/seconds;
        v->ventFlow=total.ventFlow/seconds;
        v->exhaustFlow=total.exhaustFlow/seconds;
        v->transferFlow=total.transferFlow/seconds;
    }
    return state();
}
} // namespace cad::mechanism
