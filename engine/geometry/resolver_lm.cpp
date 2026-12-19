#include "cad/resolver.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <numeric>
#include <stdexcept>
#include <utility>

namespace cad::resolver {
namespace {
constexpr std::size_t poseWidth = 6;
constexpr std::size_t fixedIndex = std::numeric_limits<std::size_t>::max();
constexpr Vec3 axes[] = {{1,0,0}, {0,1,0}, {0,0,1}};
constexpr double unitTolerance = 1e-9;
constexpr double rankTolerance = 1e-7;
constexpr double smallAngle = 1e-4;
constexpr double firstDamping = 1e-3, minDamping = 1e-12, maxDamping = 1e14;
constexpr double decreaseDamping = 0.3, increaseDamping = 5.0;
constexpr double diagonalFloor = 1e-12;
constexpr auto invalidPose = "Pose requires a finite translation and a unit quaternion";
constexpr auto invalidMate = "Invalid mate type, references, direction, geometry or target";
constexpr auto invalidOptions = "Invalid assembly size, iteration limit or tolerance";
constexpr auto invalidRotation = "Rotation vector must be finite";
constexpr auto invalidResidual = "Non-finite assembly residual";

using Vector = std::vector<double>;
using Matrix = std::vector<Vector>;

bool finite(Vec3 v) {
    return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z);
}

double length(Quaternion q) {
    return std::hypot(std::hypot(q.w,q.x), std::hypot(q.y,q.z));
}

Quaternion product(Quaternion a, Quaternion b) {
    const Vec3 v{a.x,a.y,a.z}, w{b.x,b.y,b.z};
    const Vec3 xyz = a.w*w + b.w*v + cross(v,w);
    const Quaternion q{a.w*b.w - dot(v,w), xyz.x, xyz.y, xyz.z};
    const double scale = 1.0/length(q);
    return {scale*q.w, scale*q.x, scale*q.y, scale*q.z};
}

// Exponential map for a twist expressed in world axes at the body's origin.
// The SO(3) left Jacobian transports the linear part during the rotation.
void retract(Pose& pose, const double* step) {
    const Vec3 v{step[0],step[1],step[2]}, w{step[3],step[4],step[5]};
    const double angle = norm(w);
    const double a = angle < smallAngle ? 0.5 : (1-std::cos(angle))/(angle*angle);
    const double b = angle < smallAngle ? 1.0/6 : (angle-std::sin(angle))/(angle*angle*angle);
    const Vec3 wxv = cross(w,v);
    pose.translation += v + a*wxv + b*cross(w,wxv);
    pose.rotation = product(Quaternion::fromRotationVector(w),pose.rotation);
}

Vec3 normalized(Vec3 direction) {
    const double n = norm(direction);
    if (!(n > 0 && std::isfinite(n))) throw std::invalid_argument(invalidMate);
    return direction/n;
}

void validate(Constraint& c, std::size_t count) {
    if (c.bodyA >= count || c.bodyB >= count || c.bodyA == c.bodyB ||
        !finite(c.localPtA) || !finite(c.localPtB) || !finite(c.localDirA) ||
        !finite(c.localDirB) || !std::isfinite(c.targetValue))
        throw std::invalid_argument(invalidMate);
    switch (c.kind) {
    case Kind::flush: case Kind::coplanar: case Kind::concentric:
        c.localDirA = normalized(c.localDirA);
        c.localDirB = normalized(c.localDirB);
        break;
    case Kind::point: break;
    case Kind::distance:
        if (c.targetValue < 0) throw std::invalid_argument(invalidMate);
        // At zero distance the sphere collapses to a point with three constraints.
        if (c.targetValue == 0) c.kind = Kind::point;
        break;
    default: throw std::invalid_argument(invalidMate);
    }
}

// Choosing the nearest sign per plane can describe a reflection instead of a
// rotation. If LM stalls, try the other sign of the least-aligned normal.
// The caller accepts this branch only when it improves the full assembly.
bool alternateNormal(std::vector<Pose>& poses, const std::vector<Constraint>& mates) {
    double weakest = 1 - unitTolerance;
    Pose* moving = nullptr;
    Quaternion correction;
    for (const auto& c : mates) {
        if (c.kind == Kind::point || c.kind == Kind::distance) continue;
        auto& a = poses[c.bodyA];
        auto& b = poses[c.bodyB];
        if (a.fixed && b.fixed) continue;
        Vec3 from = b.rotate(c.localDirB), to = a.rotate(c.localDirA);
        if (b.fixed) std::swap(from,to);
        const double alignment = dot(from,to);
        if (std::abs(alignment) >= weakest) continue;
        weakest = std::abs(alignment);
        moving = b.fixed ? &a : &b;
        // The shortest rotation from u to v is proportional to (1+u·v, u×v).
        const Vec3 axis = cross(from,alignment < 0 ? to : -to);
        correction = {1-weakest,axis.x,axis.y,axis.z};
    }
    if (!moving) return false;
    moving->rotation = product(correction,moving->rotation);
    return true;
}

// Sparse analytic Jacobian. Each scalar residual touches at most two poses.
struct Block {
    std::size_t offset;
    Vec3 linear, angular;
    double operator[](std::size_t i) const { return i < 3 ? linear[i] : angular[i-3]; }
};

struct Row {
    double value;
    Block blocks[2];
    template<class F> void each(F f) const {
        for (const auto& block : blocks)
            if (block.offset != fixedIndex)
                for (std::size_t i=0; i<poseWidth; ++i) f(block.offset+i,block[i]);
    }
};

struct System {
    std::vector<Row> rows;
    double error{};

    System(const std::vector<Pose>& poses, const std::vector<Constraint>& constraints,
           const std::vector<std::size_t>& offsets) {
        for (const auto& c : constraints) {
            const auto& a = poses[c.bodyA];
            const auto& b = poses[c.bodyB];
            const Vec3 ra = a.rotate(c.localPtA), rb = b.rotate(c.localPtB);
            const Vec3 d = (b.translation-a.translation) + (rb-ra);
            const Vec3 na = a.rotate(c.localDirA), nb = b.rotate(c.localDirB);

            // Chain rule for residuals expressed through d, na and nb.
            auto add = [&](double residual, Vec3 gd, Vec3 ga = {}, Vec3 gb = {}) {
                rows.push_back({residual, {
                    {offsets[c.bodyA],-gd,cross(na,ga)-cross(ra,gd)},
                    {offsets[c.bodyB], gd,cross(nb,gb)+cross(rb,gd)}
                }});
                error = std::hypot(error,residual);
            };
            if (c.kind == Kind::point) {
                for (auto e : axes) add(dot(d,e),e);
            } else if (c.kind == Kind::distance) {
                const double distance = norm(d);
                // At coincident points use a deterministic separating subgradient.
                add(distance-c.targetValue,distance > 0 ? d/distance : axes[0]);
            } else {
                // Match the nearest orientation. A pure cross product would have
                // a stationary least-squares error at exactly perpendicular normals.
                const double sign = dot(na,nb) < 0 ? -1 : 1;
                for (auto e : axes) add(dot(na-sign*nb,e),{},e,-sign*e);
                const double axial = dot(d,na);
                if (c.kind == Kind::concentric) {
                    for (auto e : axes) {
                        const double component = dot(na,e);
                        add(dot(d-axial*na,e),e-component*na,-component*d-axial*e);
                    }
                } else add(axial,na,d);
            }
        }
        if (!std::isfinite(error)) throw std::runtime_error(invalidResidual);
    }

    // Reorthogonalize the Jacobian rows directly. Counting residuals would
    // overstate the rank of normal alignment and repeated mates.
    int nullity(std::size_t width) const {
        Matrix basis;
        Vector v(width);
        for (const auto& row : rows) {
            std::fill(v.begin(),v.end(),0);
            row.each([&](std::size_t i, double value){ v[i] = value; });
            for (int pass=0; pass<2; ++pass) {
                for (const auto& u : basis) {
                    const double projection = std::inner_product(u.begin(),u.end(),v.begin(),0.0);
                    for (std::size_t i=0; i<width; ++i) v[i] -= projection*u[i];
                }
            }
            const double n = std::sqrt(std::inner_product(v.begin(),v.end(),v.begin(),0.0));
            if (n <= rankTolerance) continue;
            for (auto& val : v) val /= n;
            basis.push_back(v);
            if (basis.size() == width) break;
        }
        return static_cast<int>(width-basis.size());
    }

    // LDL^T of the lower triangle of J^T J + lambda * D.
    Vector step(std::size_t width, double lambda) const {
        Matrix h(width,Vector(width));
        Vector rhs(width);
        for (const auto& row : rows)
            row.each([&](std::size_t i, double vi) {
                rhs[i] -= vi*row.value;
                row.each([&](std::size_t j, double vj) { if (j <= i) h[i][j] += vi*vj; });
            });
        for (std::size_t i=0; i<width; ++i) {
            h[i][i] += lambda*std::max(h[i][i],diagonalFloor);
            for (std::size_t j=0; j<=i; ++j) {
                for (std::size_t k=0; k<j; ++k) h[i][j] -= h[i][k]*h[k][k]*h[j][k];
                if (j < i) {
                    h[i][j] /= h[j][j];
                    rhs[i] -= h[i][j]*rhs[j];
                }
            }
            if (!(h[i][i] > 0 && std::isfinite(h[i][i]))) return {};
        }
        for (std::size_t i=width; i-- > 0;) {
            rhs[i] /= h[i][i];
            for (std::size_t j=i+1; j<width; ++j) rhs[i] -= h[j][i]*rhs[j];
            if (!std::isfinite(rhs[i])) return {};
        }
        return rhs;
    }
};
} // namespace

Quaternion Quaternion::fromRotationVector(Vec3 radians) {
    const double angle = norm(radians);
    if (!std::isfinite(angle)) throw std::invalid_argument(invalidRotation);
    if (angle == 0) return {};
    const double scale = std::sin(angle/2)/angle;
    return {std::cos(angle/2),radians.x*scale,radians.y*scale,radians.z*scale};
}

Vec3 Pose::rotate(Vec3 local) const {
    const Vec3 q{rotation.x,rotation.y,rotation.z};
    const Vec3 t = 2*cross(q,local);
    return local + rotation.w*t + cross(q,t);
}

Result solve(std::vector<Pose>& poses, const std::vector<Constraint>& constraints,
             int maxIterations, double tolerance) {
    if (maxIterations <= 0 || !(tolerance > 0 && std::isfinite(tolerance)) ||
        poses.size() > std::numeric_limits<int>::max()/poseWidth)
        throw std::invalid_argument(invalidOptions);
    auto mates = constraints;
    std::vector<bool> used(poses.size());
    for (auto& c : mates) {
        validate(c,poses.size());
        used[c.bodyA] = used[c.bodyB] = true;
    }
    std::vector<std::size_t> offsets(poses.size(),fixedIndex);
    std::size_t width = 0;
    int unreferenced = 0;
    for (std::size_t i=0; i<poses.size(); ++i) {
        const double n = length(poses[i].rotation);
        if (!finite(poses[i].translation) || !std::isfinite(n) || std::abs(n-1) > unitTolerance)
            throw std::invalid_argument(invalidPose);
        if (poses[i].fixed) continue;
        if (!used[i]) {
            unreferenced += poseWidth;
            continue;
        }
        offsets[i] = width;
        width += poseWidth;
    }

    auto current = poses;
    System system(current,mates,offsets);
    double damping = firstDamping;
    int iteration = 0;
    bool triedAlternative = false;
    while (system.error > tolerance && width && iteration < maxIterations && damping <= maxDamping) {
        ++iteration;
        const auto step = system.step(width,damping);
        if (!step.empty()) {
            auto trial = current;
            for (std::size_t i=0; i<trial.size(); ++i)
                if (offsets[i] != fixedIndex) retract(trial[i],step.data()+offsets[i]);
            System next(trial,mates,offsets);
            if (next.error < system.error) {
                current = std::move(trial);
                system = std::move(next);
                damping = std::max(minDamping,damping*decreaseDamping);
                triedAlternative = false;
                continue;
            }
        }
        if (!triedAlternative) {
            triedAlternative = true;
            auto trial = current;
            if (alternateNormal(trial,mates)) {
                System next(trial,mates,offsets);
                if (next.error < system.error) {
                    current = std::move(trial);
                    system = std::move(next);
                    damping = firstDamping;
                    continue;
                }
            }
        }
        damping *= increaseDamping;
    }
    if (system.error > tolerance) return {false,-1,system.error,iteration};
    const int dof = system.nullity(width) + unreferenced;
    poses = std::move(current);
    return {true,dof,system.error,iteration};
}

} // namespace cad::resolver
