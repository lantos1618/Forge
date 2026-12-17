#include "cad/geom.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <numbers>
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
constexpr int circleSegments = 128;
constexpr double maxArcAngle = 2 * std::numbers::pi / circleSegments;
constexpr double tangentTolerance = 1e-10;
constexpr int convexSegments = 96, boreSegments = 48;
constexpr std::size_t maxRingPoints = 120; // leave room for both rings in a 256-vertex hull
constexpr auto emptyProfile = "Empty or degenerate extrusion";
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
        const double radius2 = b.radius*b.radius;
        const double gap2 = radius2 - cross*cross/len2;
        // Rounding a rectangle places the straight edges tangent to its
        // corner arcs. Resolve tangency before sqrt magnifies ulp noise
        // into a pair of distinct samples that collapse at Float32 precision.
        if (std::abs(gap2) <= roundoff*radius2) {
            if (unit(t)) events.push_back(a.a.x+u.x*t);
            return;
        }
        if (gap2 < 0) return;
        const double d = std::sqrt(gap2/len2);
        for (double s : {t-d,t+d}) if (unit(s)) events.push_back(a.a.x+u.x*s);
    } else {
        const double distance = std::hypot(offset.x,offset.y);
        if (distance == 0 || distance > a.radius+b.radius || distance < std::abs(a.radius-b.radius)) return;
        const double along = (distance*distance + a.radius*a.radius - b.radius*b.radius)/(2*distance);
        const double base = a.a.x + along * offset.x/distance;
        const double height2 = a.radius*a.radius-along*along;
        const double delta = height2<=roundoff*a.radius*a.radius ? 0. : std::sqrt(height2)*offset.y/distance;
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
// Both consumers use the same topology changes. Additional samples for
// drawing circular arcs must never affect the mass or inertia integrals.
struct Sweep {
    std::vector<double> events;
    double eps;
    Point origin;
};
Sweep sweep(const Profile& root) {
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
    const Point origin{std::midpoint(events.front(),events.back()),std::midpoint(ymin,ymax)};
    auto last = events.begin();
    for (double x : events) {
        if (x - *last > eps) *++last = x;
    }
    events.erase(last+1,events.end());
    return {std::move(events),eps,origin};
}
Integrals integrate(const Profile& root) {
    const auto [events,eps,origin] = sweep(root);
    Integrals result;
    result.origin = origin;
    for (std::size_t slab=1; slab<events.size(); ++slab) {
        const double a = events[slab-1], b = events[slab];
        auto cuts = slice(root,std::midpoint(a,b),eps);
        if (!cuts.empty()) {
            result.xmin = std::min(result.xmin,a);
            result.xmax = std::max(result.xmax,b);
            for (std::size_t i = 0; i < cuts.size(); ++i)
                result.boundary(cuts[i],a,b,i%2 ? 1. : -1.);
        }
    }
    if (!(result.area > 0) || !std::isfinite(result.area))
        throw std::domain_error(emptyProfile);
    return result;
}

namespace {
using Chain = std::vector<Point>;
using Pieces = std::vector<std::vector<Vec3>>;

// An extrusion is a union of vertical bands between consecutive sweep
// events. Approximate outside arcs with chords. Use *tangents* for the
// concave side of a bore, so a shaft of the nominal radius can rotate.
Chain boundary(const Crossing& cut, double a, double b, double eps, bool inward) {
    const auto& [center,unused,r] = *cut.edge;
    if (!r) return {{a,cut.height(a)},{b,cut.height(b)}};
    const auto angle = [&](double x) {
        const double dx=x-center.x;
        return std::asin(r-std::abs(dx)<=eps ? std::copysign(1.,dx) : dx/r);
    };
    const double start=angle(a), span=angle(b)-start;
    const double samples=span*(inward ? boreSegments : convexSegments)/(2*std::numbers::pi);
    const int n=std::max(1,int(std::ceil(samples-roundoff)));
    const double step=span/n;
    Chain points{{a,center.y+cut.side*r*std::cos(start)}};
    Point last{b,center.y+cut.side*r*std::cos(angle(b))};
    const double radius=inward ? r/std::cos(step/2) : r;
    for (int i=1; i<=(inward ? n : n-1); ++i) {
        const double t=start+step*(inward ? i-0.5 : i);
        const Point p{center.x+radius*std::sin(t),center.y+cut.side*radius*std::cos(t)};
        if (p.x-a<=eps) points.front().y=p.y;
        else if (b-p.x<=eps) last.y=p.y;
        else points.push_back(p);
    }
    points.push_back(last);
    return points;
}

double ordinate(const Chain& chain,double x) {
    auto it=std::lower_bound(chain.begin(),chain.end(),x,[](Point p,double v) { return p.x<v; });
    if (it==chain.end()) return chain.back().y;
    if (it==chain.begin() || it->x==x) return it->y;
    const auto p=*(it-1);
    return std::lerp(p.y,it->y,(x-p.x)/(it->x-p.x));
}

// The exact sweep guarantees an ordered pair of crossings. If chords and
// tangents would erase a thin wall, sample both curves at common stations.
struct Section { Point low, high; };
std::vector<Section> sections(const Crossing& lo,const Crossing& hi,double a,double b,double eps) {
    const auto low=boundary(lo,a,b,eps,lo.side>0);
    const auto high=boundary(hi,a,b,eps,hi.side<0);
    std::vector<double> xs;
    for (Point p : low) xs.push_back(p.x);
    for (Point p : high) xs.push_back(p.x);
    std::sort(xs.begin(),xs.end());
    std::vector<Section> result;
    bool thin=false;
    for (double x : xs) {
        if (!result.empty() && x-result.back().low.x<=eps) continue;
        const double y0=ordinate(low,x), y1=ordinate(high,x);
        result.push_back({{x,y0},{x,y1}});
        thin |= y1<y0-eps || (x>a && x<b && y1-y0<=eps);
    }
    const auto exact=[&](double x) {
        const auto y=[&](const Crossing& c) {
            const auto& [center,unused,r]=*c.edge;
            return r && r-std::abs(x-center.x)<=eps ? center.y : c.height(x);
        };
        return Section{{x,y(lo)},{x,y(hi)}};
    };
    if (thin) for (auto& s : result) s=exact(s.low.x);
    if (result.size()==2 && result.front().high.y-result.front().low.y<=eps &&
        result.back().high.y-result.back().low.y<=eps)
        result.insert(result.begin()+1,exact(std::midpoint(a,b)));
    // Near an intersection an ulp of X error can swap the two Y values.
    // Collapse that tip before passing it to the convexity test.
    for (auto& s : result) if (s.low.y>s.high.y)
        s.low.y=s.high.y=std::midpoint(s.low.y,s.high.y);
    return result;
}

struct Band {
    Chain low, high;
    // Widen an existing hull only if both ends meet and the two chains
    // still turn outwards. This cannot bridge a void at a fork or join.
    bool extend(Section left,Section right,double eps) {
        if (low.back().x!=left.low.x || std::abs(low.back().y-left.low.y)>eps ||
            std::abs(high.back().y-left.high.y)>eps) return false;
        const auto bend=[](const Chain& a,Point b) {
            const Point v=a.back()-a[a.size()-2], w=b-a.back();
            return cross2(v,w)/std::hypot(v.x+w.x,v.y+w.y);
        };
        const double lo=bend(low,right.low), hi=bend(high,right.high);
        if (lo < -eps || hi > eps) return false;
        if (lo<=eps) low.pop_back();
        if (hi>=-eps) high.pop_back();
        low.push_back(right.low);
        high.push_back(right.high);
        return true;
    }
};

void prism(Pieces& pieces,std::span<const Point> ring,double bottom,double top) {
    if (ring.size()>maxRingPoints) {
        // Split a large convex polygon along a diagonal. No change in
        // occupied volume, and no oversize input for a convex hull.
        const auto middle=ring.size()/2;
        prism(pieces,ring.first(middle+1),bottom,top);
        Chain rest(ring.begin()+middle,ring.end());
        rest.push_back(ring.front());
        prism(pieces,rest,bottom,top);
        return;
    }
    auto& vertices=pieces.emplace_back();
    vertices.reserve(2*ring.size());
    for (double z : {bottom,top})
        for (Point p : ring) vertices.push_back({p.x,p.y,z});
}

// A shared set of ordinates makes adjacent cap triangles meet exactly,
// including the point where a hole starts inside another interval.
struct Station {
    double x;
    std::vector<double> y;
    std::vector<std::size_t> left, right;

    std::span<const double> band(const std::vector<std::size_t>& indices, std::size_t i) const {
        return std::span{y}.subspan(indices[i],indices[i+1]-indices[i]+1);
    }
};

struct Tessellator {
    double bottom, top, eps;
    SurfaceMesh result{};

    void cap(Point a, Point b, Point c) {
        result.triangles.insert(result.triangles.end(),{
            {a.x,a.y,top},{b.x,b.y,top},{c.x,c.y,top},
            {a.x,a.y,bottom},{c.x,c.y,bottom},{b.x,b.y,bottom}});
    }
    // Boundary traversal keeps solid material to the left, even around holes.
    void wall(Point a, Point b) {
        const Vec3 lowA{a.x,a.y,bottom}, lowB{b.x,b.y,bottom};
        const Vec3 highA{a.x,a.y,top}, highB{b.x,b.y,top};
        result.triangles.insert(result.triangles.end(),{lowA,lowB,highB,lowA,highB,highA});
        result.edges.insert(result.edges.end(),{lowA,lowB,highA,highB});
    }
    // Orient the exact curve tangent with the boundary. Chord directions
    // would falsely turn every arc sample into a longitudinal crease.
    static Point tangent(const Crossing& c, Point p, bool upper) {
        const auto& [a,b,r] = *c.edge;
        Point t = r ? Point{c.side*(p.y-a.y),c.side*(a.x-p.x)} : (a.x < b.x ? b-a : a-b);
        const double scale = (upper ? -1. : 1.) / std::hypot(t.x,t.y);
        return {scale*t.x,scale*t.y};
    }
    Station join(double x, const Crossings& before, const Crossings& after) {
        Station s{x,{},{},{}};
        const auto next = [&](const Crossings& cuts, std::size_t index) {
            if (index == cuts.size()) return std::numeric_limits<double>::infinity();
            const auto& cut = cuts[index];
            const auto& [a,b,r] = *cut.edge;
            // An ulp of error in a circle extremum becomes a visible gap
            // after the square root. Keep coincident tips on the centreline.
            if (r && r-std::abs(x-a.x) <= eps) return a.y;
            return cut.height(x);
        };
        const auto direction = [&] { return int(s.left.size()%2)-int(s.right.size()%2); };
        while (s.left.size() < before.size() || s.right.size() < after.size()) {
            const double y = std::min(next(before,s.left.size()), next(after,s.right.size()));
            requireFinite(y);
            const Point here{x,y};
            Point first{};
            bool sharp = false;
            const auto note = [&](Point t) {
                if (!first.x && !first.y) first = t;
                else if (dot2(first,t) < 1-tangentTolerance) sharp = true;
            };
            // An X-normal wall exists only where the two sides disagree.
            if (const int d = direction()) {
                const Point previous{x,s.y.back()};
                if (d > 0) wall(previous,here);
                else wall(here,previous);
                note({0.,double(d)});
            }
            const auto consume = [&](const Crossings& cuts, std::vector<std::size_t>& indices) {
                while (indices.size() < cuts.size() && next(cuts,indices.size()) <= y+eps) {
                    note(tangent(cuts[indices.size()],here,indices.size()%2));
                    indices.push_back(s.y.size());
                }
            };
            consume(before,s.left);
            consume(after,s.right);
            if (const int d = direction()) note({0.,double(d)});
            if (sharp) result.edges.insert(result.edges.end(),{{x,y,bottom},{x,y,top}});
            s.y.push_back(y);
        }
        return s;
    }

    // Two fans sharing the diagonal from upper left to lower right retain
    // all split points from both neighbouring slabs, with no T-junctions.
    void strip(double a, std::span<const double> left, double b, std::span<const double> right) {
        const Point highA{a,left.back()}, lowB{b,right.front()};
        for (std::size_t j=1; j<left.size(); ++j) cap({a,left[j-1]},lowB,{a,left[j]});
        for (std::size_t j=1; j<right.size(); ++j) cap(highA,{b,right[j-1]},{b,right[j]});
        wall({a,left.front()},lowB);
        wall({b,right.back()},highA);
    }
    void slab(const Station& a, const Station& b, const Crossings& cuts) {
        std::vector<double> samples;
        for (std::size_t i=0; i<cuts.size(); i+=2) {
            const auto& lo = cuts[i];
            const auto& hi = cuts[i+1];
            auto left = a.band(a.right,i);
            const auto right = b.band(b.left,i);
            samples.clear();
            for (auto edge : {lo.edge,hi.edge}) if (const double r = edge->radius) {
                const double center = edge->a.x;
                const auto angle = [&](double x) { return std::asin(std::clamp((x-center)/r,-1.,1.)); };
                const double first = angle(a.x), arc = angle(b.x)-first;
                const int n = int(std::ceil(arc/maxArcAngle));
                for (int j=1; j<n; ++j) samples.push_back(center+r*std::sin(first+arc*j/n));
            }
            // A thin lens may close to a point at both ends of a single slab.
            if (left.size()==1 && right.size()==1) samples.push_back(std::midpoint(a.x,b.x));
            std::sort(samples.begin(),samples.end());
            double x = a.x;
            std::array<double,2> previous{};
            for (double u : samples) {
                if (u-x <= eps || b.x-u <= eps) continue;
                const std::array next{lo.height(u),hi.height(u)};
                strip(x,left,u,next);
                previous = next;
                left = previous;
                x = u;
            }
            strip(x,left,b.x,right);
        }
    }
};
} // namespace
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
SurfaceMesh Solid3D::mesh() const {
    const auto& profile = *shape_.profile_;
    const auto plan = sweep(profile);
    Tessellator builder{bottom().si,top().si,plan.eps};
    Crossings cuts;
    Station previous{};
    for (std::size_t i=0; i<plan.events.size(); ++i) {
        const double x = plan.events[i];
        Crossings next;
        if (i+1 < plan.events.size()) next = slice(profile,std::midpoint(x,plan.events[i+1]),plan.eps);
        auto current = builder.join(x,cuts,next);
        builder.slab(previous,current,cuts);
        previous = std::move(current);
        cuts = std::move(next);
    }
    if (builder.result.triangles.empty()) throw std::domain_error(emptyProfile);
    return std::move(builder.result);
}
std::vector<std::vector<Vec3>> Solid3D::convexPieces() const {
    const auto& profile=*shape_.profile_;
    const auto [events,eps,origin]=sweep(profile);
    std::vector<Band> bands;
    std::vector<std::size_t> active,next;
    for (std::size_t i=1; i<events.size(); ++i) {
        const double a=events[i-1], b=events[i];
        const auto cuts=slice(profile,std::midpoint(a,b),eps);
        next.clear();
        for (std::size_t k=0; k<cuts.size(); k+=2) {
            const auto spans=sections(cuts[k],cuts[k+1],a,b,eps);
            std::size_t index=bands.size();
            for (std::size_t j=1; j<spans.size(); ++j) {
                const auto left=spans[j-1], right=spans[j];
                if (j==1) {
                    for (auto id : active) if (bands[id].extend(left,right,eps)) { index=id; break; }
                } else if (!bands[index].extend(left,right,eps)) index=bands.size();
                if (index==bands.size()) bands.push_back({{left.low,right.low},{left.high,right.high}});
            }
            next.push_back(index);
        }
        active.swap(next);
    }
    Pieces pieces;
    for (auto& [low,high] : bands) {
        if (std::abs(low.back().y-high.back().y)<=eps) high.pop_back();
        auto end=high.rend();
        if (!high.empty() && std::abs(low.front().y-high.front().y)<=eps) --end;
        low.insert(low.end(),high.rbegin(),end);
        if (low.size()>=3) prism(pieces,low,bottom().si,top().si);
    }
    if (pieces.empty()) throw std::domain_error(emptyProfile);
    return pieces;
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
