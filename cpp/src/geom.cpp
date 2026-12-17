#include "cad/geom.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <numeric>
#include <stdexcept>
#include <string_view>
#include <utility>
#include <vector>

namespace cad::geometry_detail {
namespace {
constexpr double metresPerMM = 0.001;
constexpr double roundoff = 64 * std::numeric_limits<double>::epsilon();
constexpr double gauss2 = 0.5773502691896257645;
constexpr auto rectangleKey = "rect";
constexpr auto roundingSourceError = "Round requires a plain rectangle before transforms or booleans";
constexpr auto roundingRadiusError = "Corner radius must be positive and fit both sides";
// Positive abscissae and weights of Gauss-Legendre order 16.
constexpr std::array<std::pair<double,double>, 8> gauss16{{
    {0.09501250983763744, 0.1894506104550685}, {0.2816035507792589, 0.1826034150449236},
    {0.4580167776572274, 0.1691565193950025},  {0.6178762444026438, 0.1495959888165767},
    {0.7554044083550030, 0.1246289712555339},  {0.8656312023878318, 0.09515851168249278},
    {0.9445750230732326, 0.06225352393864789}, {0.9894009349916499, 0.02715245941175409}
}};

void requireFinite(double value) {
    if (!std::isfinite(value)) throw std::invalid_argument("Nonfinite profile coordinate");
}
void requirePositive(double value) {
    requireFinite(value);
    if (value <= 0) throw std::invalid_argument("Expected positive length or density");
}
TagId feature(std::string_view kind, std::source_location site) {
    const std::string_view file(site.file_name());
    const auto name = file.substr(file.find_last_of("/\\") + 1);
    return childTag(childTag(childTag(tagId(name), site.line()), site.column()), tagId(kind));
}
} // namespace

enum class Op { primitive, add, cut, intersect, rectangle };
struct Point {
    double x, y;
    Point operator-(Point b) const { return {x-b.x,y-b.y}; }
};
double dot2(Point a, Point b) { return a.x*b.x + a.y*b.y; }
double cross2(Point a, Point b) { return a.x*b.y - a.y*b.x; }
// A zero radius denotes a straight segment. For a full circle a is the centre.
struct Edge { Point a, b; double radius{}; };
using Node = std::shared_ptr<const Profile>;
struct Profile {
    TagId tag;
    Op op = Op::primitive;
    std::vector<Edge> edges{};
    Node left{}, right{};
};

Node combine(Op op, Node a, Node b) {
    auto tag = childTag(childTag(a->tag, static_cast<TagId>(op)), b->tag);
    return std::make_shared<Profile>(Profile{tag, op, {}, a, b});
}
Node transform(const Node& source, double sx, double sy, double dx, double dy) {
    auto copy = std::make_shared<Profile>(*source);
    if (copy->op == Op::rectangle) copy->op = Op::primitive;
    for (auto& edge : copy->edges) {
        for (auto point : {&edge.a,&edge.b}) {
            point->x = sx * point->x + dx;
            point->y = sy * point->y + dy;
            requireFinite(point->x);
            requireFinite(point->y);
        }
    }
    if (copy->left) {
        copy->left = transform(copy->left,sx,sy,dx,dy);
        copy->right = transform(copy->right,sx,sy,dx,dy);
    }
    return copy;
}
bool contains(const Profile& n, TagId tag) {
    return n.tag == tag || (n.left && (contains(*n.left,tag) || contains(*n.right,tag)));
}
void gather(const Profile& node, std::vector<const Edge*>& edges) {
    for (const auto& edge : node.edges) edges.push_back(&edge);
    if (node.left) {
        gather(*node.left,edges);
        gather(*node.right,edges);
    }
}

// Subdivide at all x coordinates where the vertical order of edges can change.
// Coincident boundaries share their end events, so no special cut count is needed.
void intersections(const Edge& a, const Edge& b, std::vector<double>& events) {
    if (a.radius && !b.radius) return intersections(b,a,events);
    const Point offset = b.a - a.a;
    const auto unit = [](double t) { return t > 0 && t < 1; };
    if (!a.radius && !b.radius) {
        const Point u = a.b - a.a, v = b.b - b.a;
        const double det = cross2(u,v);
        if (det == 0) return;
        const double t = cross2(offset,v) / det, s = cross2(offset,u) / det;
        if (unit(t) && unit(s)) events.push_back(a.a.x + u.x*t);
    } else if (!a.radius) {
        const auto u = a.b - a.a;
        const double len2 = dot2(u,u);
        const double t = dot2(offset,u)/len2;
        const double cross = cross2(offset,u);
        const double gap2 = b.radius*b.radius - cross*cross/len2;
        if (gap2 < 0) return;
        const double d = std::sqrt(gap2/len2);
        for (double s : {t-d,t+d}) if (unit(s)) events.push_back(a.a.x+u.x*s);
    } else {
        const double distance = std::hypot(offset.x,offset.y);
        if (distance == 0 || distance > a.radius+b.radius || distance < std::abs(a.radius-b.radius)) return;
        const double along = (distance*distance + a.radius*a.radius - b.radius*b.radius)/(2*distance);
        const double base = a.a.x + along * offset.x/distance;
        const double delta = std::sqrt(std::max(0.,a.radius*a.radius-along*along))*offset.y/distance;
        events.push_back(base-delta);
        events.push_back(base+delta);
    }
}

struct Crossing {
    const Edge* edge;
    double y;
    int side = 0;
    double height(double x) const {
        const auto& [a,b,r] = *edge;
        const double dx = x-a.x;
        if (r) return a.y + side*std::sqrt(std::max(0.,r*r-dx*dx));
        return a.y + (b.y-a.y)*(dx/(b.x-a.x));
    }
};
using Crossings = std::vector<Crossing>;
Crossings slice(const Profile& node, double x, double eps) {
    if (!node.left) {
        Crossings out;
        for (const auto& edge : node.edges) {
            const auto& [a,b,r] = edge;
            if (r) {
                const double dx = x-a.x;
                if (std::abs(dx) >= r) continue;
                const double offset = std::sqrt(r*r-dx*dx);
                out.push_back({&edge,a.y-offset,-1});
                out.push_back({&edge,a.y+offset,1});
            } else if ((a.x < x) != (b.x < x)) {
                Crossing cut{&edge,0};
                cut.y = cut.height(x);
                out.push_back(cut);
            }
        }
        std::sort(out.begin(),out.end(),[](auto a, auto b) { return a.y < b.y; });
        return out;
    }
    auto left = slice(*node.left,x,eps);
    auto right = slice(*node.right,x,eps);
    Crossings out;
    std::size_t i = 0, j = 0;
    const auto filled = [&]() {
        const bool a = i%2, b = j%2;
        if (node.op == Op::add) return a || b;
        if (node.op == Op::cut) return a && !b;
        return a && b;
    };
    while (i < left.size() || j < right.size()) {
        const bool before = filled();
        const auto cut = j == right.size() || (i < left.size() && left[i].y <= right[j].y)
            ? left[i] : right[j];
        while (i < left.size() && left[i].y <= cut.y+eps) ++i;
        while (j < right.size() && right[j].y <= cut.y+eps) ++j;
        if (filled() != before) out.push_back(cut);
    }
    return out;
}

// Signed upper/lower boundary integrals over one slab. Use a local origin so
// translating a small part far from zero does not destroy the inertia terms.
struct Integrals {
    double area{}, x{}, y{}, xx{}, yy{}, xy{};
    Point origin{};
    double xmin = std::numeric_limits<double>::infinity(), xmax = -xmin, ymin = xmin, ymax = -xmin;
    void accumulate(double u, double v, double weight) {
        const double da = weight*v;
        area += da;
        x += da*u;
        y += da*v/2;
        xx += da*u*u;
        yy += da*v*v/3;
        xy += da*u*v/2;
    }
    void boundary(const Crossing& c, double a, double b, double sign) {
        const double ya = c.height(a), yb = c.height(b);
        ymin = std::min({ymin,ya,yb});
        ymax = std::max({ymax,ya,yb});
        const auto& [start,end,r] = *c.edge;
        if (!r) {
            const double mid = std::midpoint(a,b), half = (b-a)/2;
            for (double p : {-gauss2,gauss2}) {
                const double u = mid+half*p;
                accumulate(u-origin.x,c.height(u)-origin.y,sign*half);
            }
            return;
        }
        // Angular coordinates remove the square-root derivative at arc endpoints.
        const auto angle = [&](double u) { return std::asin(std::clamp((u-start.x)/r,-1.,1.)); };
        const double lo = angle(a), hi = angle(b);
        const double mid = std::midpoint(lo,hi), half = (hi-lo)/2;
        for (auto [point,weight] : gauss16) {
            for (double p : {-point,point}) {
                const double theta = mid+p*half, dy = r*std::cos(theta);
                accumulate((start.x-origin.x)+r*std::sin(theta), (start.y-origin.y)+c.side*dy,
                           sign*half*dy*weight);
            }
        }
    }
};
Integrals integrate(const Profile& root) {
    std::vector<const Edge*> edges;
    std::vector<double> events;
    gather(root,edges);
    double ymin = std::numeric_limits<double>::infinity(), ymax = -ymin;
    for (std::size_t i = 0; i < edges.size(); ++i) {
        const auto& [a,b,r] = *edges[i];
        ymin = std::min(ymin,r ? a.y-r : std::min(a.y,b.y));
        ymax = std::max(ymax,r ? a.y+r : std::max(a.y,b.y));
        if (r) events.insert(events.end(),{a.x-r,a.x,a.x+r});
        else events.insert(events.end(),{a.x,b.x});
        for (std::size_t j = 0; j < i; ++j) intersections(*edges[i],*edges[j],events);
    }
    std::sort(events.begin(),events.end());
    const double eps = (events.back()-events.front())*roundoff;
    Integrals result;
    result.origin = {std::midpoint(events.front(),events.back()),std::midpoint(ymin,ymax)};
    double a = events.front();
    for (double b : events) {
        if (b-a <= eps) continue;
        auto cuts = slice(root,std::midpoint(a,b),eps);
        if (!cuts.empty()) {
            result.xmin = std::min(result.xmin,a);
            result.xmax = std::max(result.xmax,b);
            for (std::size_t i = 0; i < cuts.size(); ++i)
                result.boundary(cuts[i],a,b,i%2 ? 1. : -1.);
        }
        a = b;
    }
    if (!(result.area > 0) || !std::isfinite(result.area))
        throw std::domain_error("Empty or degenerate extrusion");
    return result;
}
} // namespace cad::geometry_detail

namespace cad {
using namespace geometry_detail;
Shape2D::Shape2D(Node profile) : profile_(std::move(profile)) {
    if (!profile_) throw std::invalid_argument("Missing profile");
}
Shape2D Shape2D::add(const Shape2D& rhs) const {
    return Shape2D(combine(Op::add,profile_,rhs.profile_));
}
Shape2D Shape2D::cut(const Shape2D& rhs) const {
    return Shape2D(combine(Op::cut,profile_,rhs.profile_));
}
Shape2D Shape2D::intersect(const Shape2D& rhs) const {
    return Shape2D(combine(Op::intersect,profile_,rhs.profile_));
}
Shape2D Shape2D::round(Length radius) const {
    if (profile_->op != Op::rectangle) throw std::invalid_argument(roundingSourceError);
    // Plain rectangles are centred, with the first edge starting at the lower left.
    const auto corner = profile_->edges.front().a;
    const Length width{-2*corner.x}, height{-2*corner.y};
    const Length dx = width - 2*radius, dy = height - 2*radius;
    if (!(radius.si > 0 && dx.si >= 0 && dy.si >= 0))
        throw std::invalid_argument(roundingRadiusError);
    // At the radius limit one or both pairs of circle centres coincide.
    auto shape = b::circle(radius);
    if (dx.si > 0 || dy.si > 0)
        shape = shape.grid(dx.si > 0 ? 2 : 1, dy.si > 0 ? 2 : 1, dx, dy);
    if (dx.si > 0) shape = shape.add(b::rect(dx,height));
    if (dy.si > 0) shape = shape.add(b::rect(width,dy));
    return shape.tagged(profile_->tag);
}
Shape2D Shape2D::at(Length x, Length y) const { return Shape2D(transform(profile_,1,1,x.si,y.si)); }
Shape2D Shape2D::flipX() const { return Shape2D(transform(profile_,-1,1,0,0)); }
Shape2D Shape2D::flipY() const { return Shape2D(transform(profile_,1,-1,0,0)); }
Shape2D Shape2D::symX() const { return add(flipX()); }
Shape2D Shape2D::symY() const { return add(flipY()); }
Shape2D Shape2D::symXY() const { return symX().symY(); }
Shape2D Shape2D::grid(std::size_t nx, std::size_t ny, Length spanX, Length spanY) const {
    if (!nx || !ny) throw std::invalid_argument("Grid requires positive counts");
    requireFinite(spanX.si);
    requireFinite(spanY.si);
    auto offset = [](std::size_t i, std::size_t n, Length span) {
        if (n == 1) return Length{};
        return span * (static_cast<double>(i) / static_cast<double>(n-1) - 0.5);
    };
    std::vector<Node> copies;
    for (std::size_t y=0; y<ny; ++y)
        for (std::size_t x=0; x<nx; ++x)
            copies.push_back(at(offset(x,nx,spanX),offset(y,ny,spanY)).profile_);
    // Pair adjacent copies so the tree height grows logarithmically.
    while (copies.size() > 1) {
        std::vector<Node> level;
        for (std::size_t i=0; i<copies.size(); i+=2) {
            level.push_back(i+1 < copies.size() ? combine(Op::add,copies[i],copies[i+1]) : copies[i]);
        }
        copies = std::move(level);
    }
    return Shape2D(copies.front()).tagged(childTag(profile_->tag,tagId("grid")));
}
Shape2D Shape2D::tagged(TagId id) const {
    auto copy = std::make_shared<Profile>(*profile_);
    copy->tag = id;
    return Shape2D(copy);
}
FeatureRef Shape2D::ref() const { return FeatureRef{profile_->tag}; }
Solid3D Shape2D::extrude(Length depth) const { return Solid3D(*this,depth); }

Shape2D b::rect(Length width, Length height, std::source_location site) {
    requirePositive(width.si);
    requirePositive(height.si);
    const double w=width.si/2, h=height.si/2;
    return Shape2D(std::make_shared<Profile>(Profile{feature(rectangleKey,site),Op::rectangle,{
        {{-w,-h},{w,-h}}, {{w,-h},{w,h}}, {{w,h},{-w,h}}, {{-w,h},{-w,-h}}
    }}));
}
Shape2D b::circle(Length radius, std::source_location site) {
    requirePositive(radius.si);
    return Shape2D(std::make_shared<Profile>(Profile{feature("circle",site),Op::primitive,{
        {{},{},radius.si}
    }}));
}
Shape2D b::poly(std::initializer_list<PointMM> vertices, std::source_location site) {
    return poly(std::span<const PointMM>{vertices}, site);
}
Shape2D b::poly(std::span<const PointMM> vertices, std::source_location site) {
    if (vertices.size()<3) throw std::invalid_argument("Polygon requires three vertices");
    std::vector<Edge> edges;
    auto previous = *(vertices.end()-1);
    for (const auto& next : vertices) {
        requireFinite(next.x);
        requireFinite(next.y);
        if (previous.x == next.x && previous.y == next.y)
            throw std::invalid_argument("Zero-length polygon edge");
        edges.push_back({{previous.x*metresPerMM,previous.y*metresPerMM},{next.x*metresPerMM,next.y*metresPerMM}});
        previous = next;
    }
    return Shape2D(std::make_shared<Profile>(Profile{feature("poly",site),Op::primitive,std::move(edges)}));
}
Solid3D::Solid3D(Shape2D shape, Length depth) : shape_(std::move(shape)), depth_(depth) {
    requirePositive(depth.si);
}
Solid3D Solid3D::material(const Material& mat) const {
    requirePositive(mat.density.si);
    Solid3D solid = *this;
    solid.material_ = mat;
    return solid;
}
Material Solid3D::material() const {
    if (!material_.density.si) throw std::logic_error("No material assigned");
    return material_;
}
Solid3D Solid3D::at(Length x, Length y, Length z) const {
    Solid3D solid = *this;
    solid.shape_ = shape_.at(x,y);
    return solid.on(base_+z);
}
Solid3D Solid3D::flipX() const {
    Solid3D solid = *this;
    solid.shape_ = shape_.flipX();
    return solid;
}
Solid3D Solid3D::on(Length z) const {
    requireFinite(z.si);
    Solid3D solid = *this;
    solid.base_ = z;
    return solid;
}
Length Solid3D::top() const { return base_+depth_; }
Length Solid3D::bottom() const { return base_; }
Bounds3 Solid3D::bounds() const {
    const auto s = integrate(*shape_.profile_);
    return {{s.xmin,s.ymin,base_.si},{s.xmax,s.ymax,top().si}};
}
MassProperties Solid3D::massProperties() const {
    const double density = material().density.si;
    const auto s = integrate(*shape_.profile_);
    const double volume = s.area * depth_.si, mass = density * volume;
    const double x = s.x/s.area, y = s.y/s.area;
    const double xx = s.xx/s.area - x*x, yy = s.yy/s.area - y*y;
    const double zz = depth_.si*depth_.si/12;
    return {mass, volume, {s.origin.x+x,s.origin.y+y,base_.si+depth_.si/2},
            {mass*(yy+zz),mass*(xx+zz),mass*(xx+yy)}, -mass*(s.xy/s.area-x*y)};
}
bool Solid3D::has(FeatureRef ref) const { return contains(*shape_.profile_,ref.tag); }
} // namespace cad
