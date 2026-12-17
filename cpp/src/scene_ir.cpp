#include "scene_ir.hpp"
#include <bit>
#include <cmath>
#include <stdexcept>

namespace cad::ir {
namespace {
// Versioned little-endian wire format. Keep numeric values in sync with ts/src/IrEncoder.ts.
constexpr std::uint32_t signature = 0x01444143; // CAD, version 1
enum class Op : uint8_t {
    rect, circle, poly, at, flipX, flipY, symX, symY, symXY, grid, add, cut, intersect
};
enum class Constraint : uint8_t { fix, flush, coplanar };
enum class Connection : uint8_t { fixed, slide };
constexpr auto invalid = "Invalid or truncated CAD scene";
constexpr auto versionError = "Unsupported CAD scene version";
constexpr auto budgetError = "Scene exceeds native bridge capacity";
constexpr std::size_t maxDepth = 96, maxEdges = 8192, maxBodies = 128, maxLinks = 1024;
constexpr double mmPerMetre = 1000;
struct Profile { Shape2D shape; std::size_t edges; bool rectangular; };

class Reader {
    std::span<const uint8_t> bytes;
    std::size_t remainingEdges = maxEdges;
    template<class T> T integer() {
        if (bytes.size() < sizeof(T)) throw std::invalid_argument(invalid);
        T n{};
        for (std::size_t i = 0; i < sizeof(T); ++i) n |= T(bytes[i]) << (i * 8);
        bytes = bytes.subspan(sizeof(T));
        return n;
    }
    double number() {
        const double x = std::bit_cast<double>(integer<uint64_t>());
        if (!std::isfinite(x)) throw std::invalid_argument(invalid);
        return x;
    }
    Length length() { return Length{number()}; }
    uint32_t index() { return integer<uint32_t>(); }
    uint32_t count(std::size_t max) {
        const auto n = index();
        if (n > max) throw std::length_error(budgetError);
        return n;
    }
    Profile profile(std::size_t depth = 0) {
        if (depth >= maxDepth) throw std::length_error(budgetError);
        const auto op = static_cast<Op>(integer<uint8_t>());
        if (op > Op::intersect) throw std::invalid_argument(invalid);
        const auto tag = integer<TagId>();
        auto take = [&](std::size_t n) {
            if (n > remainingEdges) throw std::length_error(budgetError);
            remainingEdges -= n;
        };
        if (op == Op::rect) {
            take(4);
            const Length width = length(), height = length();
            return {b::rect(width,height).tagged(tag),4,true};
        }
        if (op == Op::circle) {
            take(1);
            return {b::circle(length()).tagged(tag),1,false};
        }
        if (op == Op::poly) {
            const auto n = count(remainingEdges);
            take(n);
            std::vector<b::PointMM> points;
            for (uint32_t i=0; i<n; ++i)
                points.push_back({number()*mmPerMetre,number()*mmPerMetre});
            return {b::poly(points).tagged(tag),n,false};
        }
        auto a = profile(depth+1);
        const auto copies = [&](std::size_t n) {
            if (!n || !a.edges) throw std::invalid_argument(invalid);
            // Check before multiplying, including on 32-bit targets.
            if (n-1 > remainingEdges/a.edges) throw std::length_error(budgetError);
            take((n-1)*a.edges);
            a.edges *= n;
            a.rectangular = false;
        };
        switch (op) {
            case Op::at: {
                const Length x = length(), y = length();
                a.shape = a.shape.at(x,y);
                break;
            }
            case Op::flipX: a.shape = a.shape.flipX(); break;
            case Op::flipY: a.shape = a.shape.flipY(); break;
            case Op::symX: copies(2); a.shape = a.shape.symX(); break;
            case Op::symY: copies(2); a.shape = a.shape.symY(); break;
            case Op::symXY: copies(4); a.shape = a.shape.symXY(); break;
            case Op::grid: {
                const std::size_t nx = count(maxEdges), ny = count(maxEdges);
                const Length x = length(), y = length();
                copies(nx*ny);
                a.shape = a.shape.grid(nx,ny,x,y);
                break;
            }
            case Op::add: case Op::cut: case Op::intersect: {
                const auto b = profile(depth+1);
                if (op == Op::add) a.shape = a.shape.add(b.shape);
                if (op == Op::cut) a.shape = a.shape.cut(b.shape);
                if (op == Op::intersect) a.shape = a.shape.intersect(b.shape);
                a.edges += b.edges;
                a.rectangular = false;
                break;
            }
            default: throw std::invalid_argument(invalid);
        }
        a.shape = a.shape.tagged(tag);
        return a;
    }
    Solid3D solid(std::vector<bool>& rectangular) {
        auto p = profile();
        rectangular.push_back(p.rectangular);
        const Length depth=length(), bottom=length();
        const Material m{Density{number()},Pressure{number()},number(),Pressure{number()},
                         number(),number(),number(),index()};
        return p.shape.extrude(depth).on(bottom).material(m);
    }
    void constrain(AssemblyBuilder& builder) {
        const auto op = static_cast<Constraint>(integer<uint8_t>());
        const auto a = index();
        if (op == Constraint::fix) return builder.constrain(Mate::fix(a));
        const auto ca = index();
        const auto fa = static_cast<Face>(integer<uint8_t>());
        const auto b = index(), cb = index();
        const auto fb = static_cast<Face>(integer<uint8_t>());
        if (op == Constraint::flush) builder.constrain(Mate::flush(a,fa,b,fb,ca,cb));
        else if (op == Constraint::coplanar) builder.constrain(Mate::coplanar(a,fa,b,fb,ca,cb));
        else throw std::invalid_argument(invalid);
    }
    void connect(AssemblyBuilder& builder) {
        const auto kind = static_cast<Connection>(integer<uint8_t>());
        const auto a = index(), b = index();
        if (kind == Connection::fixed) {
            builder.addJoint(Joint::fixed(a,b));
        } else if (kind == Connection::slide) {
            const SlideOptions options{
                static_cast<Axis>(integer<uint8_t>()),{length(),length()},Damping{number()},
                Spring{Stiffness{number()},length()}};
            builder.addJoint(Joint::slide(a,b,options));
        } else throw std::invalid_argument(invalid);
    }
public:
    explicit Reader(std::span<const uint8_t> data) : bytes(data) {}
    Scene read() {
        if (index() != signature) throw std::invalid_argument(versionError);
        const auto n = count(maxBodies);
        if (!n) throw std::invalid_argument(invalid);
        AssemblyBuilder builder;
        std::vector<std::vector<bool>> boxes(n);
        for (auto& children : boxes) {
            std::vector<Solid3D> solids;
            for (auto left=count(maxEdges); left>0; --left) solids.push_back(solid(children));
            builder.addGroup(std::move(solids));
        }
        for (auto left=count(maxLinks); left>0; --left) constrain(builder);
        for (auto left=count(maxLinks); left>0; --left) connect(builder);
        if (!bytes.empty()) throw std::invalid_argument(invalid);
        return {builder.build(),std::move(boxes)};
    }
};
}
Scene decode(std::span<const uint8_t> bytes) { return Reader(bytes).read(); }
}
