#include "cad/fea.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <numeric>
#include <stdexcept>

namespace cad::fea {
namespace {
using ScalarField = std::vector<double>;
using Mask = std::vector<std::array<bool, 3>>;
using Kind = BoundaryCondition::Kind;
using Block = std::array<std::array<double, 3>, 3>;

constexpr double jacobianTolerance = 1e-12;
constexpr double rankTolerance = 1e-10;
constexpr auto invalidSettings = "Invalid elasticity parameters or convergence settings";
constexpr auto invalidMesh = "Empty, disconnected or invalid Tet4 mesh";
constexpr auto invalidElement = "Degenerate tetrahedron or non-finite element geometry";
constexpr auto invalidBoundary = "Missing or invalid boundary nodes, load or surface";
constexpr auto freeBody = "Supports leave rigid modes unconstrained";
constexpr auto breakdown = "Non-positive or non-finite stiffness system";
constexpr auto nonconvergence = "PCG did not reach the requested relative residual";
constexpr auto invalidBar = "Invalid dimensions or mesh resolution";
constexpr unsigned maxBarNodes = 250000;

struct Shape {
    double volume;
    std::array<Vec3, 4> grad;
};

Shape gradients(const TetMesh& m, const Tet4& t) {
    const Vec3 origin = m.nodes[t.n[0]];
    const Vec3 a = m.nodes[t.n[1]] - origin;
    const Vec3 b = m.nodes[t.n[2]] - origin;
    const Vec3 c = m.nodes[t.n[3]] - origin;
    const double det = dot(a, cross(b, c));
    if (!std::isfinite(det) || std::abs(det) <= jacobianTolerance * norm(a)*norm(b)*norm(c))
        throw std::invalid_argument(invalidElement);
    const Vec3 i = cross(b,c) / det, j = cross(c,a) / det, k = cross(a,b) / det;
    return {std::abs(det)/6, {(i+j+k)*-1, i, j, k}};
}

struct Elastic {
    double lambda, mu;
};

// Compressed sparse rows of 3x3 blocks, one row per mesh node.
struct BlockCSR {
    std::vector<std::size_t> offsets;
    std::vector<Index> columns;
    std::vector<Block> blocks;

    explicit BlockCSR(const TetMesh& mesh) {
        std::vector<std::vector<Index>> adjacent(mesh.nodes.size());
        for (const auto& t : mesh.elements)
            for (auto i : t.n) {
                if (i >= mesh.nodes.size()) throw std::invalid_argument(invalidMesh);
                adjacent[i].insert(adjacent[i].end(), t.n.begin(), t.n.end());
            }
        for (auto& row : adjacent) {
            std::sort(row.begin(), row.end());
            offsets.push_back(columns.size());
            row.erase(std::unique(row.begin(),row.end()),row.end());
            columns.insert(columns.end(), row.begin(), row.end());
        }
        offsets.push_back(columns.size());
        blocks.resize(columns.size());
        std::vector<bool> seen(mesh.nodes.size());
        std::vector<Index> stack{0};
        seen[0] = true;
        for (std::size_t j = 0; j < stack.size(); ++j)
            for (auto id : adjacent[stack[j]]) {
                if (!seen[id]) stack.push_back(id);
                seen[id] = true;
            }
        if (stack.size() != mesh.nodes.size()) throw std::invalid_argument(invalidMesh);
    }

    void add(const Tet4& t, const Shape& shape, Elastic mat) {
        // Isotropic closed form of V B^T D B, including shear terms.
        for (unsigned a = 0; a < 4; ++a) {
            const auto i = t.n[a];
            const auto ga = shape.grad[a];
            for (unsigned b = 0; b < 4; ++b) {
                const auto gb = shape.grad[b];
                const auto col = std::lower_bound(columns.begin()+offsets[i], columns.begin()+offsets[i+1], t.n[b]);
                auto& block = blocks[col-columns.begin()];
                const double diagonal = mat.mu * dot(ga,gb);
                for (unsigned r = 0; r < 3; ++r)
                    for (unsigned c = 0; c < 3; ++c)
                        block[r][c] += shape.volume * (mat.lambda*ga[r]*gb[c] + mat.mu*ga[c]*gb[r]
                                                       + (r == c ? diagonal : 0));
            }
        }
    }

    ScalarField constrain(const Mask& fixed, ScalarField& rhs) {
        ScalarField inverse(rhs.size());
        for (Index i = 0; i < fixed.size(); ++i)
            for (auto k = offsets[i]; k < offsets[i+1]; ++k) {
                const Index j = columns[k];
                auto& block = blocks[k];
                for (unsigned r = 0; r < 3; ++r)
                    for (unsigned c = 0; c < 3; ++c) {
                        const bool diagonal = i == j && r == c;
                        if (fixed[i][r] || fixed[j][c]) block[r][c] = diagonal ? 1 : 0;
                        if (diagonal) {
                            if (fixed[i][r]) rhs[3*i+r] = 0;
                            inverse[3*i+r] = 1 / block[r][c];
                        }
                    }
            }
        for (double d : inverse)
            if (!(d > 0) || !std::isfinite(d)) throw std::runtime_error(breakdown);
        return inverse;
    }

    void multiply(const ScalarField& x, ScalarField& out) const {
        for (std::size_t i = 0; i+1 < offsets.size(); ++i) {
            double ax[3]{};
            for (auto k = offsets[i]; k < offsets[i+1]; ++k) {
                const auto& b = blocks[k];
                const double* v = &x[3*columns[k]];
                for (unsigned r = 0; r < 3; ++r)
                    ax[r] += b[r][0]*v[0] + b[r][1]*v[1] + b[r][2]*v[2];
            }
            std::copy_n(ax, 3, out.begin()+3*i);
        }
    }
};

double inner(const ScalarField& a, const ScalarField& b) {
    return std::inner_product(a.begin(), a.end(), b.begin(), 0.0);
}

ScalarField pcg(const BlockCSR& K, const ScalarField& f, const ScalarField& inverse,
                Options opts, Result& result) {
    ScalarField x(f.size()), r=f, p(f.size()), z(f.size()), ap(f.size());
    const double f2 = inner(f, f);
    if (!std::isfinite(f2)) throw std::runtime_error(breakdown);
    if (f2 == 0) return x;
    const double stop = f2 * opts.tolerance * opts.tolerance;
    double previous = 0;
    while (result.iterations < opts.maxIterations) {
        for (std::size_t i=0; i<f.size(); ++i) z[i] = r[i]*inverse[i];
        const double rz = inner(r, z);
        const double beta = previous == 0 ? 0 : rz/previous;
        for (std::size_t i=0; i<f.size(); ++i) p[i] = z[i] + beta*p[i];
        K.multiply(p, ap);
        const double pap = inner(p, ap);
        if (!(pap > 0 && rz > 0) || !std::isfinite(pap+rz)) throw std::runtime_error(breakdown);
        const double alpha = rz/pap;
        for (std::size_t i=0; i<f.size(); ++i) {
            x[i] += alpha*p[i];
            r[i] -= alpha*ap[i];
        }
        previous = rz;
        ++result.iterations;
        if (inner(r,r) <= stop) {
            // Recompute the actual residual to guard against recurrence drift.
            K.multiply(x, ap);
            for (std::size_t i=0; i<f.size(); ++i) r[i] = f[i]-ap[i];
            result.relativeResidual = std::sqrt(inner(r,r)/f2);
            if (result.relativeResidual <= opts.tolerance) return x;
            previous = 0;
        }
    }
    throw std::runtime_error(nonconvergence);
}

// Every rigid translation and rotation must be suppressed. A zero load alone
// cannot distinguish a free body from a well-supported one.
void checkSupports(const TetMesh& mesh, const Mask& fixed) {
    using Row = std::array<double,6>;
    std::array<Row,6> basis{};
    unsigned rank = 0;
    const auto origin = mesh.nodes.front();
    double scale = 0;
    for (auto p : mesh.nodes) scale = std::max(scale,norm(p-origin));
    for (Index i = 0; i < mesh.nodes.size(); ++i)
        for (unsigned r = 0; r < 3; ++r) {
            if (!fixed[i][r]) continue;
            Vec3 axis{};
            axis[r] = 1;
            const Vec3 moment = cross((mesh.nodes[i]-origin)/scale,axis);
            Row row{axis.x,axis.y,axis.z,moment.x,moment.y,moment.z};
            for (unsigned j = 0; j < rank; ++j) {
                const double projection = std::inner_product(row.begin(),row.end(),basis[j].begin(),0.0);
                for (unsigned k = 0; k < row.size(); ++k) row[k] -= projection*basis[j][k];
            }
            const double length = std::sqrt(std::inner_product(row.begin(),row.end(),row.begin(),0.0));
            if (length <= rankTolerance) continue;
            for (auto& v : row) v /= length;
            basis[rank++] = row;
            if (rank == basis.size()) return;
        }
    throw std::invalid_argument(freeBody);
}

void apply(const TetMesh& m, const BoundaryCondition& bc, double density, Mask& fixed, ScalarField& rhs) {
    auto load = [&](Index id, Vec3 value) {
        if (id >= m.nodes.size()) throw std::invalid_argument(invalidBoundary);
        for (unsigned r = 0; r < 3; ++r) rhs[3*id+r] += value[r];
    };
    if (!std::isfinite(bc.magnitude)) throw std::invalid_argument(invalidBoundary);
    Vec3 vector{};
    if (bc.kind == Kind::Gravity || bc.kind == Kind::Force) {
        const double length = norm(bc.direction);
        if (!(length > 0) || !std::isfinite(length)) throw std::invalid_argument(invalidBoundary);
        vector = bc.direction * (bc.magnitude / length);
    }
    if (bc.kind == Kind::Gravity) {
        if (!(density > 0) || !std::isfinite(density)) throw std::invalid_argument(invalidBoundary);
        for (const Tet4& t : m.elements) {
            const auto perNode = vector * (gradients(m,t).volume * density / t.n.size());
            for (auto id : t.n) load(id,perNode);
        }
        return;
    }
    const auto faces = m.taggedFaces.find(bc.targetTag);
    if (bc.kind == Kind::Pressure || (bc.kind == Kind::Force && faces != m.taggedFaces.end())) {
        if (faces == m.taggedFaces.end() || faces->second.empty())
            throw std::invalid_argument(invalidBoundary);
        auto areaNormal = [&](const Tri& tri) {
            for (auto id : tri) if (id >= m.nodes.size()) throw std::invalid_argument(invalidBoundary);
            auto a=m.nodes[tri[0]], b=m.nodes[tri[1]], c=m.nodes[tri[2]];
            const Vec3 normal = cross(b-a,c-a)*0.5;
            if (!(norm(normal) > 0)) throw std::invalid_argument(invalidBoundary);
            return normal;
        };
        double area = 0;
        for (const auto& tri : faces->second) area += norm(areaNormal(tri));
        for (const auto& tri : faces->second) {
            const auto n = areaNormal(tri);
            const auto total = bc.kind == Kind::Pressure ? n*(-bc.magnitude) : vector*(norm(n)/area);
            for (auto id : tri) load(id,total/3.0);
        }
        return;
    }
    const auto nodes = m.taggedNodes.find(bc.targetTag);
    if (nodes == m.taggedNodes.end() || nodes->second.empty()) throw std::invalid_argument(invalidBoundary);
    for (auto id : nodes->second) {
        if (id >= m.nodes.size()) throw std::invalid_argument(invalidBoundary);
        switch (bc.kind) {
        case Kind::FixXYZ: fixed[id].fill(true); break;
        case Kind::FixX: fixed[id][0] = true; break;
        case Kind::FixY: fixed[id][1] = true; break;
        case Kind::FixZ: fixed[id][2] = true; break;
        case Kind::Force: load(id, vector / static_cast<double>(nodes->second.size())); break;
        default: throw std::invalid_argument(invalidBoundary);
        }
    }
}

struct Stress { double vonMises, axial; };

Stress elementStress(const Tet4& t, const Shape& s, const std::vector<Vec3>& u, Elastic mat) {
    Block du{};
    for (unsigned a = 0; a < 4; ++a)
        for (unsigned i = 0; i < 3; ++i)
            for (unsigned j = 0; j < 3; ++j)
                du[i][j] += u[t.n[a]][i]*s.grad[a][j];
    // The volumetric term contributes to signed axial stress, but cancels
    // from the diagonal differences used for the von Mises equivalent.
    const double axial = mat.lambda*(du[0][0]+du[1][1]+du[2][2]) + 2*mat.mu*du[0][0];
    double squared = 0;
    for (unsigned i = 0; i < 3; ++i) {
        const unsigned j = (i+1)%3;
        const double difference = 2*mat.mu*(du[i][i]-du[j][j]);
        const double shear = mat.mu*(du[i][j]+du[j][i]);
        squared += 0.5*difference*difference + 3*shear*shear;
    }
    if (!std::isfinite(squared) || !std::isfinite(axial)) throw std::runtime_error(breakdown);
    return {std::sqrt(squared),axial};
}

enum BarTag : Tag { MinX, MinY, MinZ, End };

} // namespace

Result solveLinearStatic(const TetMesh& m, const Material& material,
                         const std::vector<BoundaryCondition>& conditions, Options options) {
    const double E = material.youngsModulus.si, nu = material.poissonsRatio;
    if (!(E > 0 && std::isfinite(E) && nu > -1 && nu < 0.5 &&
          material.yieldStrength.si > 0 && std::isfinite(material.yieldStrength.si) &&
          options.tolerance > 0 && options.tolerance < 1 && options.maxIterations > 0 &&
          options.targetSafetyFactor > 0 && std::isfinite(options.targetSafetyFactor)))
        throw std::invalid_argument(invalidSettings);
    if (m.nodes.empty() || m.elements.empty() || m.nodes.size() > std::numeric_limits<Index>::max()/3)
        throw std::invalid_argument(invalidMesh);
    const Elastic mat{E*nu/((1+nu)*(1-2*nu)), E/(2*(1+nu))};
    BlockCSR k(m);
    for (const auto& t : m.elements) k.add(t, gradients(m,t), mat);
    Mask fixed(m.nodes.size());
    ScalarField force(m.nodes.size()*3);
    for (const auto& bc : conditions) apply(m,bc,material.density.si,fixed,force);
    checkSupports(m,fixed);
    const auto inverse = k.constrain(fixed,force);
    Result result;
    result.nodeCount = m.nodes.size();
    result.elementCount = m.elements.size();
    const auto x = pcg(k,force,inverse,options,result);
    result.displacement.reserve(m.nodes.size());
    for (std::size_t j = 0; j < x.size(); j+=3) {
        Vec3 u{x[j],x[j+1],x[j+2]};
        result.displacement.push_back(u);
        result.maxDisplacement = std::max(result.maxDisplacement, norm(u));
    }
    result.elementVonMises.reserve(m.elements.size());
    result.nodalVonMises.resize(m.nodes.size());
    result.nodalAxialStress.resize(m.nodes.size());
    ScalarField volume(m.nodes.size());
    for (const auto& t : m.elements) {
        const Shape s = gradients(m,t);
        const auto [vm,axial] = elementStress(t,s,result.displacement,mat);
        result.elementVonMises.push_back(vm);
        result.maxVonMises = std::max(result.maxVonMises,vm);
        for (auto id : t.n) {
            result.nodalVonMises[id] += vm*s.volume;
            result.nodalAxialStress[id] += axial*s.volume;
            volume[id] += s.volume;
        }
    }
    for (std::size_t i = 0; i < volume.size(); ++i) {
        result.nodalVonMises[i] /= volume[i];
        result.nodalAxialStress[i] /= volume[i];
    }
    result.safetyFactor = result.maxVonMises > 0 ? material.yieldStrength.si/result.maxVonMises
                                                : std::numeric_limits<double>::infinity();
    result.passed = result.safetyFactor >= options.targetSafetyFactor;
    return result;
}

Result solveBar(double length, double width, double height, const Material& material,
                double forceN, unsigned resolution, BarLoad load) {
    if (!(length > 0 && width > 0 && height > 0 && std::isfinite(length+width+height) &&
          resolution > 0 && resolution < maxBarNodes)) throw std::invalid_argument(invalidBar);
    auto divisions = [&](double size) {
        const double n = std::max(std::round(size/length * resolution),1.0);
        if (!(n < maxBarNodes)) throw std::invalid_argument(invalidBar);
        return static_cast<Index>(n);
    };
    const Index nx = resolution, ny = divisions(width), nz = divisions(height);
    const std::size_t count = std::size_t(nx+1)*(ny+1)*(nz+1);
    if (count > maxBarNodes) throw std::invalid_argument(invalidBar);
    TetMesh m;
    m.nodes.reserve(count);
    m.elements.reserve(nx*ny*nz*6);
    const Index dy = nx+1, dz = dy*(ny+1);
    for (Index z=0; z<=nz; ++z)
        for (Index y=0; y<=ny; ++y)
            for (Index x=0; x<=nx; ++x) {
                const Index i = z*dz + y*dy + x;
                m.nodes.push_back({length*x/nx,width*y/ny,height*z/nz});
                if (!x) m.taggedNodes[MinX].push_back(i);
                if (!y) m.taggedNodes[MinY].push_back(i);
                if (!z) m.taggedNodes[MinZ].push_back(i);
                if (x == nx) {
                    m.taggedNodes[End].push_back(i);
                    if (y < ny && z < nz) {
                        m.taggedFaces[End].push_back({i,i+dy,i+dy+dz});
                        m.taggedFaces[End].push_back({i,i+dy+dz,i+dz});
                    }
                } else if (y < ny && z < nz) {
                    // Six monotone paths through a cube, all sharing its body
                    // diagonal. Neighbouring cells agree on each face diagonal.
                    std::array<Index,3> step{1,dy,dz};
                    do {
                        m.elements.push_back({{i,i+step[0],i+step[0]+step[1],i+1+dy+dz}});
                    } while (std::next_permutation(step.begin(),step.end()));
                }
            }
    const bool cantilever = load == BarLoad::Cantilever;
    const auto conditions = cantilever
        ? std::vector<BoundaryCondition>{{Kind::FixXYZ,MinX}, {Kind::Force,End,{0,0,-1},forceN}}
        : std::vector<BoundaryCondition>{{Kind::FixX,MinX}, {Kind::FixY,MinY}, {Kind::FixZ,MinZ},
                                         {Kind::Force,End,{1,0,0},forceN}};
    auto result = solveLinearStatic(m,material,conditions);
    result.nx = nx;
    result.ny = ny;
    result.nz = nz;
    for (const auto id : m.taggedNodes.at(End)) {
        const auto u = result.displacement[id];
        result.endDisplacement += cantilever ? u.z : u.x;
    }
    result.endDisplacement /= static_cast<double>(m.taggedNodes.at(End).size());
    return result;
}
} // namespace cad::fea
