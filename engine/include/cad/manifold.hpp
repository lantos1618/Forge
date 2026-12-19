#pragma once
#include "cad/exhaust.hpp"
#include <chrono>
#include <cstdint>
#include <limits>
#include <map>
#include <memory>
#include <numeric>
#include <span>
#if defined(__aarch64__) && defined(__ARM_NEON) && !defined(FORGE_PORTABLE_CPU)
#include <arm_neon.h>
#endif

namespace cad::air {

// A fixed network of hollow cylinders. Only the cells in the union of
// their bores occupy solver memory. A tee is shared air, with no special
// junction law. Port directions follow nominal flow, in world coordinates.
class Manifold {
public:
    enum class Backend { cpu,metal,automatic,v8Automatic };
    // Cumulative times. GPU execution overlaps the submitter's wait.
    struct Profile {
        uint64_t submissions{},substeps{};
        double gpuMs{},waitMs{},wallMs{};
        uint64_t v8Dispatches{},v8ParallelSubmissions{};
        unsigned v8Groups{};
        unsigned baseCells{},fineCells{},maxVolumeCells{},minCells{},maxCells{},activeCells{};
        uint64_t meshChanges{},activeCellSteps{};
        uint64_t coarseCellSteps{},skippedCoarseSteps{},pairedSteps{};
    };
    struct Tube { Vec3 a,b; double radius; };
    struct Port { Vec3 center,axis; double radius; };
    struct Charge { double mass,energy,volume,area; };
    struct Result {
        std::vector<double> mass,energy,jetJ,outletPa;
        std::vector<std::vector<double>> probes; // gauge Pa at open faces
        std::vector<std::vector<double>> volumeRates; // signed m³/s through the aperture
    };
    struct WebgpuGrid {
        static constexpr size_t linkWidth=7, cellWidth=8;
        static constexpr double referenceEnergy=250000.; // J/m³ at 1 bar, as in Metal
        std::vector<int32_t> links; // -x,+x,-y,+y,-z,+z,valve
        std::vector<float> ports; // local unit axis, area, start and count in indices
        std::vector<uint32_t> indices;
        std::vector<float> cells; // momentum, density, gauge energy and pressure, sound, 1/density
        double dx,volume,density;
    };
private:
    using Gas=Domain::Gas;
    using Primitive=Domain::Primitive;
    using Index=std::array<int,Domain::dimensions>;
    using Axes=std::array<Vec3,Domain::dimensions>;
    static constexpr double ambient=Exhaust::ambient, gamma=Exhaust::gamma;
    static constexpr double outputHz=48000, maxInterval=1, tolerance=1.e-9;
    static constexpr double maxCoordinate=1.e8, maxCandidates=8.e6;
    static constexpr size_t maxCells=300000, maxTubes=512, maxPorts=64;
    // One synchronous GPU submission per crank degree is expensive on
    // small grids. Auto never changes geometry or resolution.
    static constexpr size_t cpuCellLimit=2048;
    static constexpr auto badShape="Invalid manifold tubes, ports or grid spacing";
    static constexpr auto tooLarge="Exhaust grid exceeds the cell budget";
    static constexpr auto badPort="Pipe end is unresolved or disconnected on this exhaust grid";
    static constexpr auto badStep="Invalid manifold step, cylinder state or valve area";
    static constexpr auto badState="Invalid or incompatible exhaust manifold checkpoint";
    static constexpr auto invalidGas="Exhaust manifold left its physical domain";
    static constexpr Vec3 vertical{0,0,1}, transverse{0,1,0};
    static constexpr Gas atmosphere{ambient/(gasConstant*Exhaust::outsideK),{},ambient/(gamma-1)};
    const Primitive outside=Domain::unpack(atmosphere,gamma);
    struct Pair {unsigned i,j;};
    struct Boundary {unsigned i; int sign;};
    struct End {
        Port port;
        std::vector<unsigned> cells;
    };
    const double spacing,volume;
    std::vector<End> intake,mouth;
    std::array<std::vector<Pair>,Domain::dimensions> interior;
    std::array<std::vector<Boundary>,Domain::dimensions> walls,open;
    struct Groups {
        std::vector<double> sizes;
        std::array<std::vector<double>,Domain::dimensions> faces,wallFaces,openFaces;
        double minLength;
    };
    std::unique_ptr<Groups> groups;
    mutable std::vector<Gas> gas;
    std::vector<Gas> delta;
    std::vector<Primitive> primitive;
    double speedBound{}, boundaryMass{}, boundaryEnergy{};
    struct Device {
        virtual ~Device()=default;
        virtual void upload(const std::vector<Gas>&)=0;
        virtual void read(std::vector<Gas>&) const=0;
        virtual void solve(double,const std::vector<Charge>&,Result&,Profile&,double&,double&)=0;
        virtual std::vector<double> runV8(std::span<const double>,std::span<const double>,
            double,unsigned,Profile&,double&,double&)=0;
    };
    struct MetalGrid;
    static std::unique_ptr<Device> makeMetal(const Manifold&,unsigned);
    std::unique_ptr<Device> device;
    Profile stats;
    // Checkpoints carry the precise geometry, including port order. Two
    // different headers can easily have the same number of voxels.
    std::vector<double> geometry;
    static Vec3 unit(Vec3 p) {
        const auto length=norm(p);
        if (!(length>0 && std::isfinite(length))) throw std::invalid_argument(badShape);
        return p/length;
    }
    // Align the grid to the first valve and outlet. This keeps both banks
    // of a 90 degree V and their transverse branches axis-aligned.
    static Axes frame(const Port& first,const std::vector<Port>& outlets) {
        const Vec3 z=unit(first.axis);
        Vec3 y=outlets.empty() ? z : unit(outlets.front().axis);
        if (std::abs(dot(z,y))>Domain::poleLimit)
            y=std::abs(z.y)<Domain::poleLimit ? transverse : vertical;
        const Vec3 x=unit(cross(y,z));
        return {x,cross(z,x),z};
    }
    static Vec3 local(const Axes& basis,Vec3 p) {
        return {dot(basis[0],p),dot(basis[1],p),dot(basis[2],p)};
    }
    static Vec3 point(Index i) { return {double(i[0]),double(i[1]),double(i[2])}; }
    void remember(Vec3 a,Vec3 b,double radius) {
        if (!(std::isfinite(norm(a)+norm(b)+radius) && radius>=spacing))
            throw std::invalid_argument(badShape);
        geometry.insert(geometry.end(),{a.x,a.y,a.z,b.x,b.y,b.z,radius});
    }
    void ends(const Axes& basis,const std::vector<Port>& ports,std::vector<End>& ends) {
        for (const auto& p:ports) {
            remember(p.center,p.axis,p.radius);
            ends.push_back({{local(basis,p.center)/spacing,local(basis,unit(p.axis)),p.radius/spacing},{}});
        }
    }
    // All topology operations use cell units. Bound work per segment,
    // independent of the empty space separating different banks.
    struct Bore {
        Vec3 a,axis;
        double length,radius;
        bool contains(Vec3 p) const {
            const Vec3 d=p-a;
            const double along=dot(d,axis);
            if (along < -tolerance || along > length+tolerance) return false;
            const Vec3 radial=d-axis*along;
            return dot(radial,radial)<=radius*radius+tolerance;
        }
    };
    using Cells=std::map<Index,unsigned>;
    void raster(const Axes& axes,const std::vector<Tube>& tubes,Cells& cells,std::vector<Bore>& bores) {
        double budget=maxCandidates;
        for (const auto& tube:tubes) {
            remember(tube.a,tube.b,tube.radius);
            const auto a=local(axes,tube.a)/spacing, b=local(axes,tube.b)/spacing;
            const double radius=tube.radius/spacing;
            if (!(norm(a)+norm(b)+radius<=maxCoordinate)) throw std::invalid_argument(tooLarge);
            Bore bore{a,unit(b-a),norm(b-a),radius};
            bores.push_back(bore);
            Index lo,hi;
            double count=1;
            for (unsigned d=0;d<Domain::dimensions;++d) {
                lo[d]=int(std::floor(std::min(a[d],b[d])-radius));
                hi[d]=int(std::ceil(std::max(a[d],b[d])+radius));
                count*=hi[d]-lo[d]+1;
            }
            budget-=count;
            if (budget<0) throw std::invalid_argument(tooLarge);
            Index i;
            for (i[0]=lo[0];i[0]<=hi[0];++i[0])
                for (i[1]=lo[1];i[1]<=hi[1];++i[1])
                    for (i[2]=lo[2];i[2]<=hi[2];++i[2]) {
                        if (bore.contains(point(i))) cells.try_emplace(i,0);
                        if (cells.size()>maxCells) throw std::invalid_argument(tooLarge);
                    }
        }
        unsigned id=0;
        for (auto& cell:cells) cell.second=id++;
    }
    // Only a step through the circular end plane opens a face. For an
    // oblique cut several faces may touch the same inlet cell. Deposit
    // its share of enthalpy once, irrespective of staircase orientation.
    static bool crosses(const Port& end,Vec3 p,Vec3 d,bool exit) {
        const auto normal=exit ? end.axis : -end.axis;
        const double step=dot(normal,d), depth=dot(normal,end.center-p);
        if (step<=tolerance || depth < -tolerance || depth>=step-tolerance) return false;
        const Vec3 radial=p-end.center+d*(depth/step);
        return dot(radial,radial)<=end.radius*end.radius+tolerance;
    }
    void topology(const Cells& cells,const std::vector<Bore>& bores) {
        for (const auto& [xyz,i]:cells) {
            const auto p=point(xyz);
            for (unsigned a=0;a<Domain::dimensions;++a) for (int sign:{-1,1}) {
                Index next=xyz;
                next[a]+=sign;
                Vec3 d{};
                d[a]=sign;
                const auto neighbour=cells.find(next);
                // Avoid coupling two adjacent, separate pipes across a
                // missing face when the metal is thinner than one cell.
                if (neighbour!=cells.end() && std::any_of(bores.begin(),bores.end(),
                    [&](const Bore& bore){return bore.contains(p+d/2);})) {
                    if (sign>0) interior[a].push_back({i,neighbour->second});
                    continue;
                }
                const auto out=std::find_if(mouth.begin(),mouth.end(),
                    [&](const End& end){ return crosses(end.port,p,d,true); });
                if (out!=mouth.end()) {
                    out->cells.push_back(i);
                    open[a].push_back({i,sign});
                } else {
                    walls[a].push_back({i,sign});
                    for (auto& end:intake) if (crosses(end.port,p,d,false) &&
                        (end.cells.empty() || end.cells.back()!=i)) end.cells.push_back(i);
                }
            }
        }
        for (const auto& end:mouth) if (end.cells.empty()) throw std::invalid_argument(badPort);
        std::vector<bool> claimed(cells.size());
        for (const auto& end:intake) {
            if (end.cells.empty()) throw std::invalid_argument(badPort);
            for (auto i:end.cells) {
                if (claimed[i]) throw std::invalid_argument(badPort);
                claimed[i]=true;
            }
        }
    }
    // Build a reusable hierarchy without connecting adjacent bores through
    // a wall. Pinned cells never share a volume with another port or cell.
    std::vector<unsigned> partitions(const Cells& index,unsigned width,
                                     const std::vector<bool>& pinned={}) const {
        std::vector<Index> tile(index.size());
        for (const auto& [pos,i]:index)
            for (size_t a=0;a<pos.size();++a)
                tile[i][a]=int(std::floor(double(pos[a])/width));
        std::vector<unsigned> parent(index.size());
        std::iota(parent.begin(),parent.end(),0);
        auto root=[&](unsigned i) {
            while (i!=parent[i]) { parent[i]=parent[parent[i]]; i=parent[i]; }
            return i;
        };
        for (const auto& axis:interior) for (auto [i,j]:axis) {
            if (tile[i]!=tile[j] || (!pinned.empty() && (pinned[i]||pinned[j]))) continue;
            const auto x=root(i),y=root(j);
            parent[std::max(x,y)]=std::min(x,y);
        }
        for (unsigned i=0;i<index.size();++i) parent[i]=root(i);
        return parent;
    }
#include "manifold_adaptive.inc"
    // Each external face keeps its original orientation and area.
    size_t coarsen(const Cells& index,unsigned width) {
        groups=std::make_unique<Groups>();
        auto& g=*groups;
        geometry.push_back(width);
        const auto parent=partitions(index,width);
        std::vector<unsigned> group(index.size());
        for (unsigned i=0;i<index.size();++i) {
            const auto first=parent[i];
            if (first==i) {
                group[i]=g.sizes.size();
                g.sizes.push_back(0);
            } else group[i]=group[first];
            ++g.sizes[group[i]];
        }
        std::vector<double> surface(g.sizes.size());
        for (unsigned a=0;a<Domain::dimensions;++a) {
            std::map<std::pair<unsigned,unsigned>,unsigned> faces;
            for (auto [i,j]:interior[a]) if (group[i]!=group[j]) ++faces[{group[i],group[j]}];
            interior[a].clear();
            for (auto [pair,count]:faces) {
                auto [i,j]=pair;
                interior[a].push_back({i,j});
                g.faces[a].push_back(count);
                surface[i]+=count;
                surface[j]+=count;
            }
            auto mergeBoundary=[&](std::vector<Boundary>& edges,std::vector<double>& area) {
                std::map<std::pair<unsigned,int>,unsigned> boundaries;
                for (auto [i,sign]:edges) ++boundaries[{group[i],sign}];
                edges.clear();
                for (auto [pair,count]:boundaries) {
                    auto [i,sign]=pair;
                    edges.push_back({i,sign});
                    area.push_back(count);
                    surface[i]+=count;
                }
            };
            mergeBoundary(walls[a],g.wallFaces[a]);
            mergeBoundary(open[a],g.openFaces[a]);
        }
        // Repeated open faces weight the outlet microphone by aperture.
        for (auto& end:mouth) for (auto& i:end.cells) i=group[i];
        std::vector<bool> claimed(g.sizes.size());
        for (auto& end:intake) {
            for (auto& i:end.cells) i=group[i];
            auto& ids=end.cells;
            std::sort(ids.begin(),ids.end());
            ids.erase(std::unique(ids.begin(),ids.end()),ids.end());
            for (auto i:ids) {
                if (claimed[i]) throw std::invalid_argument("Coarse exhaust volume spans two valves");
                claimed[i]=true;
            }
        }
        // The CFL bound uses the smallest volume/surface ratio. For a
        // single cubic cell, 6 V / S reduces to the original spacing.
        g.minLength=std::numeric_limits<double>::max();
        for (size_t i=0;i<surface.size();++i)
            g.minLength=std::min(g.minLength,6*spacing*g.sizes[i]/surface[i]);
        return g.sizes.size();
    }
#if defined(__aarch64__) && defined(__ARM_NEON) && !defined(FORGE_PORTABLE_CPU)
#include "manifold_neon.inc"
#endif
    void readCells() const {
        if (device) device->read(gas);
#if defined(__aarch64__) && defined(__ARM_NEON) && !defined(FORGE_PORTABLE_CPU)
        else if (!packs.empty()) downloadPairs();
#endif
    }
    void requireWebgpuGrid() const {
        if (device || groups || mesh || intake.size()!=8 || mouth.size()!=2)
            throw std::invalid_argument("WebGPU requires a uniform CPU manifold with eight valves and two outlets");
    }
    Primitive sample(unsigned i) const {
#if defined(__aarch64__) && defined(__ARM_NEON) && !defined(FORGE_PORTABLE_CPU)
        if (!packs.empty()) return pairedValue(i);
#endif
        return primitive[i];
    }
    // Consume and clear each cell's flux while its state is in registers.
    // Construction and checkpoint restore only need the primitive variables.
    template<bool update=false> void refresh() {
#if defined(__aarch64__) && defined(__ARM_NEON) && !defined(FORGE_PORTABLE_CPU)
        if constexpr (!update) if (!packs.empty()) return uploadPairs();
#endif
        speedBound=outside.sound;
        size_t i=0;
#if defined(__aarch64__) && defined(__ARM_NEON) && !defined(FORGE_PORTABLE_CPU)
        if constexpr (update) {
            // Evaluate Domain::unpack for two independent cells at once.
            // Keep face accumulation order, double precision and the single
            // acoustic speed bound across both banks.
            float64x2_t peak={0,0};
            uint64x2_t valid=vdupq_n_u64(~uint64_t(0));
            for (;i+1<gas.size();i+=2) {
                auto& a=gas[i];
                auto& b=gas[i+1];
                a+=delta[i];
                b+=delta[i+1];
                delta[i]={};
                delta[i+1]={};
                const float64x2_t rho={a.density,b.density}, energy={a.energy,b.energy};
                const float64x2_t x={a.momentum.x,b.momentum.x},y={a.momentum.y,b.momentum.y},
                                  z={a.momentum.z,b.momentum.z};
                const auto inv=1./rho;
                const auto vx=x*inv,vy=y*inv,vz=z*inv;
                const auto p=(gamma-1)*(energy-0.5*(vx*x+vy*y+vz*z));
                valid&=vcgtzq_f64(rho) & vcgtzq_f64(p) & vcleq_f64(p,vdupq_n_f64(std::numeric_limits<double>::max()));
                const auto sound=vsqrtq_f64(gamma*p/rho);
                const auto speed=vmaxq_f64(vabsq_f64(vx),vmaxq_f64(vabsq_f64(vy),vabsq_f64(vz)));
                peak=vmaxq_f64(peak,speed+sound);
                primitive[i]={{vx[0],vy[0],vz[0]},p[0],sound[0]};
                primitive[i+1]={{vx[1],vy[1],vz[1]},p[1],sound[1]};
            }
            if (!valid[0] || !valid[1]) throw std::runtime_error(invalidGas);
            speedBound=std::max(speedBound,vmaxvq_f64(peak));
        }
#endif
        for (;i<gas.size();++i) {
            if constexpr (update) {
                gas[i]+=delta[i];
                delta[i]={};
            }
            const auto p=primitive[i]=Domain::unpack(gas[i],gamma);
            const auto v=p.velocity;
            const double fastest=std::max({std::abs(v.x),std::abs(v.y),std::abs(v.z)});
            speedBound=std::max(speedBound,fastest+p.sound);
        }
    }
    qev::Port port(const End& end) const {
#if defined(__aarch64__) && defined(__ARM_NEON) && !defined(FORGE_PORTABLE_CPU)
        if (!packs.empty()) return pairedPort(end);
#endif
        double pressure=0,density=0,count=0;
        for (auto i:end.cells) {
            const double size=groups ? groups->sizes[i] : 1;
            pressure+=primitive[i].pressure*size;
            density+=gas[i].density*size;
            count+=size;
        }
        return {pressure/count,pressure/(gasConstant*density),volume*count};
    }
    template<unsigned a,bool coarse,bool adaptive> void transport(double ratio) {
        size_t f=0;
        for (const auto& [i,j]:interior[a]) {
            if constexpr (adaptive) {
                const unsigned owner=mesh->parent[i];
                if (owner==mesh->parent[j] && !mesh->split[owner]) continue;
            }
            auto scale=coarse ? ratio*groups->faces[a][f++] : ratio;
            if constexpr (adaptive) {
                if (mesh->local && mesh->slow(i) && mesh->slow(j)) {
                    if (mesh->defer) continue;
                    scale+=mesh->held;
                }
            }
            const auto flow=Domain::flux<a>(gas[i],gas[j],primitive[i],primitive[j],0,ambient)*scale;
            delta[i]-=flow;
            delta[j]+=flow;
        }
        f=0;
        for (const auto& [i,sign]:walls[a]) {
            const auto& p=primitive[i];
            auto scale=coarse ? ratio*groups->wallFaces[a][f++] : ratio;
            if constexpr (adaptive) {
                if (mesh->local && mesh->slow(i)) {
                    if (mesh->defer) continue;
                    scale+=mesh->held;
                }
            }
            const double pressure=Domain::wallPressure(gas[i],p,p.velocity[a]*sign);
            delta[i].momentum[a]-=(pressure-ambient)*sign*scale;
        }
        f=0;
        for (const auto& [i,sign]:open[a]) {
            const auto flow=sign>0 ? Domain::flux<a>(gas[i],atmosphere,primitive[i],outside,0,ambient)
                                   : Domain::flux<a>(atmosphere,gas[i],outside,primitive[i],0,ambient);
            const auto scale=coarse ? ratio*groups->openFaces[a][f++] : ratio;
            const auto amount=flow*(sign*scale);
            delta[i]-=amount;
            boundaryMass+=amount.density*volume;
            boundaryEnergy+=amount.energy*volume;
        }
    }
    template<bool coarse,bool adaptive> void advance(double h,const std::vector<Charge>& charges,Result& r) {
#if defined(__aarch64__) && defined(__ARM_NEON) && !defined(FORGE_PORTABLE_CPU)
        if constexpr (!coarse) if (!packs.empty()) return pairedAdvance(h,charges,r);
#endif
        const double ratio=h/spacing;
        transport<0,coarse,adaptive>(ratio);
        transport<1,coarse,adaptive>(ratio);
        transport<2,coarse,adaptive>(ratio);
        if constexpr (adaptive) mergeDeltas();
        if constexpr (coarse)
            for (size_t i=0;i<gas.size();++i) delta[i]=delta[i]*(1/groups->sizes[i]);
        for (size_t k=0;k<charges.size();++k) if (charges[k].area>0) {
            const auto& end=intake[k];
            const auto inlet=port(end);
            const auto flow=Exhaust::exchange(h,r.mass[k],r.energy[k],charges[k].volume,charges[k].area,
                                               inlet,r.jetJ[k]);
            if constexpr (coarse) {
                Domain::transfer(flow,end.port.axis,end.cells,volume,gas,delta,groups->sizes);
            } else Domain::transfer(flow,end.port.axis,end.cells,volume,gas,delta);
            r.mass[k]-=flow.mass;
            r.energy[k]-=flow.energy;
        }
        refresh<true>();
    }
public:
    Manifold(double spacing,const std::vector<Tube>& tubes,const std::vector<Port>& inlets,
             const std::vector<Port>& outlets,Backend requested=Backend::cpu,unsigned groupWidth=1,
             unsigned v8Groups=0,bool adaptive=false,bool localTimeStepping=false)
             :spacing(spacing),volume(spacing*spacing*spacing) {
        if (!(volume>0 && std::isfinite(volume)) || tubes.empty() || tubes.size()>maxTubes ||
            inlets.empty() || inlets.size()>maxPorts || outlets.size()>maxPorts) throw std::invalid_argument(badShape);
        geometry={spacing,double(tubes.size()),double(inlets.size()),double(outlets.size())};
        const auto axes=frame(inlets.front(),outlets);
        ends(axes,inlets,intake);
        ends(axes,outlets,mouth);
        Cells index;
        std::vector<Bore> bores;
        raster(axes,tubes,index,bores);
        topology(index,bores);
        if (groupWidth!=1 && groupWidth!=4) throw std::invalid_argument("Expected exhaust group width 1 or 4");
        if (adaptive && groupWidth!=1) throw std::invalid_argument("Adaptive mesh requires a fine base grid");
        if (localTimeStepping && !adaptive) throw std::invalid_argument("Local time stepping requires an adaptive mesh");
        if (v8Groups>32) throw std::invalid_argument("Expected 0 (Auto) or 1 to 32 Metal groups");
        if (groupWidth>1 && requested==Backend::metal) throw std::invalid_argument("Coarse exhaust runs on CPU");
        const auto count=groupWidth>1 ? coarsen(index,groupWidth) : index.size();
        stats.baseCells=index.size();
        stats.minCells=stats.maxCells=stats.activeCells=count;
        stats.fineCells=groups ? std::count(groups->sizes.begin(),groups->sizes.end(),1.) : count;
        stats.maxVolumeCells=groups ? *std::max_element(groups->sizes.begin(),groups->sizes.end()) : 1;
        if (adaptive) buildMesh(index,localTimeStepping);
        gas.assign(count,atmosphere);
#if defined(__APPLE__) && !defined(FORGE_PORTABLE_CPU)
        if (requested==Backend::metal || (!groups &&
            (requested==Backend::v8Automatic || (requested==Backend::automatic && count>cpuCellLimit))))
            device=makeMetal(*this,v8Groups);
#endif
        if (!device) {
            if (requested==Backend::metal) throw std::runtime_error("Metal unavailable for 3D exhaust");
            delta.resize(count);
#if defined(__aarch64__) && defined(__ARM_NEON) && !defined(FORGE_PORTABLE_CPU)
            if (!groups && !mesh) pairCells(index);
            if (packs.empty())
#endif
                primitive.resize(count);
            refresh();
        }
    }
    Backend backend() const { return device ? Backend::metal : Backend::cpu; }
    Profile profile() const { return stats; }
    size_t cells() const { return stats.activeCells; }
    // Build once at handoff. Use the rasterizer's sparse faces in checkpoint
    // order, independent of the optional CPU vector packing.
    WebgpuGrid webgpuGrid() const {
        requireWebgpuGrid();
        readCells();
        WebgpuGrid grid;
        grid.dx=spacing;
        grid.volume=volume;
        grid.density=atmosphere.density;
        constexpr auto stride=WebgpuGrid::linkWidth;
        grid.links.assign(stride*gas.size(),-2); // solid wall
        for (size_t i=0;i<gas.size();++i) grid.links[stride*i+6]=-1;
        for (size_t a=0;a<Domain::dimensions;++a) {
            for (auto [i,j]:interior[a]) {
                grid.links[stride*i+2*a+1]=j;
                grid.links[stride*j+2*a]=i;
            }
            for (auto [i,sign]:open[a]) grid.links[stride*i+2*a+(sign>0)]=-1; // atmosphere
        }
        auto append=[&](const End& end) {
            const auto a=end.port.axis;
            const auto r=end.port.radius*spacing;
            grid.ports.insert(grid.ports.end(),{float(a.x),float(a.y),float(a.z),float(std::numbers::pi*r*r),
                float(grid.indices.size()),float(end.cells.size())});
            grid.indices.insert(grid.indices.end(),end.cells.begin(),end.cells.end());
        };
        for (size_t k=0;k<intake.size();++k) {
            for (unsigned i:intake[k].cells) grid.links[stride*i+6]=int32_t(k);
            append(intake[k]);
        }
        for (const auto& outlet:mouth) append(outlet);
        grid.cells.reserve(WebgpuGrid::cellWidth*gas.size());
        for (const auto& q:gas) {
            const float x=q.momentum.x,y=q.momentum.y,z=q.momentum.z,rho=q.density,inv=1.f/rho;
            const float energy=q.energy-WebgpuGrid::referenceEnergy;
            const float pressure=0.4f*(energy-0.5f*(x*(x*inv)+y*(y*inv)+z*(z*inv)));
            const float sound=std::sqrt(1.4f*(float(ambient)+pressure)*inv);
            if (!(rho>0 && sound>0 && std::isfinite(sound))) throw std::runtime_error(invalidGas);
            grid.cells.insert(grid.cells.end(),{x,y,z,rho,energy,pressure,sound,inv});
        }
        return grid;
    }
    // The two signed exports cover only the interval since the last
    // handoff. Validate every cell before replacing the last good state.
    void loadWebgpu(std::span<const float> cells,double exportMass,double exportEnergy) {
        requireWebgpuGrid();
        if (cells.size()!=gas.size()*WebgpuGrid::cellWidth ||
            !std::isfinite(boundaryMass+exportMass) || !std::isfinite(boundaryEnergy+exportEnergy) ||
            !std::all_of(cells.begin(),cells.end(),[](float v){return std::isfinite(v);}))
            throw std::invalid_argument(badState);
        std::vector<Gas> saved(gas.size());
        for (auto& q:saved) {
            q={cells[3],{cells[0],cells[1],cells[2]},WebgpuGrid::referenceEnergy+cells[4]};
            Domain::unpack(q,gamma); // Recompute primitives from the conserved fields.
            cells=cells.subspan(WebgpuGrid::cellWidth);
        }
        gas.swap(saved);
        boundaryMass+=exportMass;
        boundaryEnergy+=exportEnergy;
        std::fill(delta.begin(),delta.end(),Gas{});
        refresh();
    }
    // Explicit inspection only. Each row identifies a base voxel and the
    // actual volume that owns it. No interpolation across a split or wall.
    std::vector<double> adaptiveField() const {
        if (!mesh) throw std::invalid_argument("Select an adaptive manifold to inspect its grid");
        readCells();
        std::vector<double> rows;
        rows.reserve(7*gas.size());
        for (unsigned i=0;i<gas.size();++i) {
            const auto k=mesh->parent[i];
            const auto [first,count]=mesh->patches[k];
            const auto [x,y,z]=mesh->coordinates[i];
            const auto state=Domain::unpack(gas[i],gamma);
            rows.insert(rows.end(),{double(x),double(y),double(z),double(mesh->split[k] ? i : first),
                double(mesh->split[k] ? 1 : count),state.pressure,norm(state.velocity)});
        }
        return rows;
    }
    // One GPU submission advances through the requested time or crank
    // limit. A call can end earlier at a device work limit or a stall.
    std::vector<double> stepV8(std::span<const double> params,std::span<const double> state,
                               double durationMs,unsigned maxSteps) {
        if (!device || intake.size()!=8 || mouth.size()!=2 || params.size()!=28 || state.size()!=132 ||
            !(durationMs>=0 && durationMs<=1000) || !maxSteps || maxSteps>512)
            throw std::invalid_argument("Invalid Metal V8 batch or manifold");
        const auto start=std::chrono::steady_clock::now();
        auto result=device->runV8(params,state,durationMs,maxSteps,stats,boundaryMass,boundaryEnergy);
        stats.wallMs+=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count();
        return result;
    }
    // Net mass and energy in the pipes plus the signed atmospheric export.
    double accountedMass() const {
        readCells();
        double total=0;
        for (size_t i=0;i<gas.size();++i) total+=gas[i].density*(groups ? groups->sizes[i] : 1);
        return boundaryMass+total*volume;
    }
    double accountedEnergy() const {
        readCells();
        double total=0;
        for (size_t i=0;i<gas.size();++i) total+=gas[i].energy*(groups ? groups->sizes[i] : 1);
        return boundaryEnergy+total*volume;
    }
    Result step(double dt,const std::vector<Charge>& charges) {
        const auto start=std::chrono::steady_clock::now();
        if (!(dt>0 && dt<=maxInterval) || charges.size()!=intake.size()) throw std::invalid_argument(badStep);
        Result result;
        result.mass.reserve(charges.size());
        result.energy.reserve(charges.size());
        result.outletPa.reserve(charges.size());
        for (size_t k=0;k<charges.size();++k) {
            const auto [mass,energy,v,area]=charges[k];
            const double radius=intake[k].port.radius*spacing;
            if (!(mass>0 && energy>0 && v>0 && area>=0 && area<=std::numbers::pi*radius*radius*(1+tolerance)
                  && std::isfinite(mass+energy+v))) throw std::invalid_argument(badStep);
            result.mass.push_back(mass);
            result.energy.push_back(energy);
        }
        result.jetJ.resize(intake.size());
        const size_t samples=std::ceil(dt*outputHz);
        result.probes.resize(mouth.size());
        result.volumeRates.resize(mouth.size());
        for (size_t k=0;k<mouth.size();++k) {
            result.probes[k].resize(samples+1);
            result.volumeRates[k].resize(samples+1);
        }
        if (device) device->solve(dt,charges,result,stats,boundaryMass,boundaryEnergy);
        else if (groups) solveCpu<true>(dt,charges,result,samples);
        else if (mesh) solveCpu<false,true>(dt,charges,result,samples);
        else solveCpu<false>(dt,charges,result,samples);
        for (size_t k=0;k<intake.size();++k) {
            if (!(result.mass[k]>0 && result.energy[k]>0 && std::isfinite(result.mass[k]+result.energy[k])))
                throw std::runtime_error(invalidGas);
        }
        stats.wallMs+=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count();
        return result;
    }
private:
    template<bool coarse,bool adaptive=false> void solveCpu(double dt,const std::vector<Charge>& charges,Result& result,size_t samples) {
        const double length=coarse ? groups->minLength : spacing;
        for (size_t n=0;n<=samples;++n) {
            for (double left=n ? dt/samples : 0;left>0;) {
                const auto h=std::min(left,Domain::stableInterval(length,speedBound,0));
                if constexpr (adaptive) {
                    const auto coarseCount=stats.activeCells-stats.fineCells;
                    stats.coarseCellSteps+=coarseCount;
                    // A pair may span a microphone sample (ports stay fine).
                    // Always settle it before a remesh or return to the caller.
                    mesh->defer=mesh->local && mesh->slowCount && !mesh->held &&
                        mesh->phase+1<meshPeriod && (h<left || n<samples);
                    if (mesh->defer) {
                        ++stats.pairedSteps;
                        stats.skippedCoarseSteps+=mesh->slowCount;
                    }
                }
                advance<coarse,adaptive>(h,charges,result);
                ++stats.substeps;
                stats.activeCellSteps+=stats.activeCells;
                if constexpr (adaptive) {
                    mesh->held=mesh->defer ? h/spacing : 0.;
                    if (++mesh->phase==meshPeriod) { mesh->phase=0; adaptCpu(); }
                }
                left-=h;
            }
            for (size_t k=0;k<mouth.size();++k) {
                const auto& end=mouth[k];
                double gauge=0,speed=0;
                for (auto i:end.cells) {
                    const auto p=sample(i);
                    gauge+=p.pressure-ambient;
                    speed+=dot(p.velocity,end.port.axis);
                }
                const double radius=end.port.radius*spacing;
                result.probes[k][n]=gauge/end.cells.size();
                result.volumeRates[k][n]=speed/end.cells.size()*std::numbers::pi*radius*radius;
            }
        }
        for (const auto& inlet:intake) result.outletPa.push_back(port(inlet).pressure);
    }
public:
    std::vector<double> checkpoint() const {
        readCells();
        auto data=geometry;
        if (mesh) {
            data.push_back(mesh->phase);
            data.insert(data.end(),mesh->split.begin(),mesh->split.end());
        }
        data.reserve(data.size()+2+Domain::channels*gas.size());
        data.push_back(boundaryMass);
        data.push_back(boundaryEnergy);
        for (const auto& q:gas) data.insert(data.end(),{q.density,q.momentum.x,q.momentum.y,q.momentum.z,q.energy});
        return data;
    }
    void restore(const std::vector<double>& data) {
        if (data.size()!=geometry.size()+(mesh ? 1+mesh->split.size() : 0)+2+Domain::channels*gas.size() ||
            !std::equal(geometry.begin(),geometry.end(),data.begin()) ||
            !std::all_of(data.begin(),data.end(),[](double q){return std::isfinite(q);}))
            throw std::invalid_argument(badState);
        auto p=data.begin()+geometry.size();
        const auto savedMesh=p;
        if (mesh) p+=1+mesh->split.size();
        const auto mass=*p++,energy=*p++;
        std::vector<Gas> saved(gas.size());
        for (auto& q:saved) {
            q={*p++,{*p++,*p++,*p++},*p++};
            Domain::unpack(q,gamma);
        }
        if (mesh) restoreMesh(savedMesh,saved);
        gas.swap(saved);
        boundaryMass=mass;
        boundaryEnergy=energy;
        if (device) device->upload(gas);
        else {
            std::fill(delta.begin(),delta.end(),Gas{});
            refresh();
        }
    }
};
} // namespace cad::air
