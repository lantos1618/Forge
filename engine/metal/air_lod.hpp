#pragma once

// Host-side restriction at the existing contact fence. The layout stays
// x-fastest for geometry, probes and snapshots. Children of a coarse leaf
// carry identical copies of its conserved state, including the density tail.
namespace cad::air {
class AirLod {
    static constexpr unsigned block=2, children=block*block*block;
    static constexpr unsigned protectedLayers=4, refreshPasses=16;
    static constexpr float pressureJump=0.12f, densityJump=0.12f, machJump=0.15f;
    std::size_t nextRefresh{};
    std::vector<unsigned char> merged;

    template<class G>
    static bool smooth(const G& a,const G& b) {
        const auto dv=a.q.xyz*a.inv-b.q.xyz*b.inv;
        const float limit=machJump*std::min(a.sound,b.sound);
        return std::abs(a.p-b.p)<=pressureJump*std::min(a.p,b.p)
            && std::abs(a.q.w-b.q.w)<=densityJump*std::min(a.q.w,b.q.w)
            && simd_dot(dv,dv)<=limit*limit;
    }

public:
    void dirty() { nextRefresh=0; }

    template<class G,class L>
    void update(State& state,std::span<const unsigned> fluidCells,
                const L* links,G* field,float* tail,simd_uint2* leaves,float gamma,double& maxWave) {
        if (state.transportSteps<nextRefresh) return;
        nextRefresh=state.transportSteps+refreshPasses;
        ++state.remeshes;
        const auto width=state.grid.width, depth=state.grid.depth, plane=width*width;
        const std::array<unsigned,children> offset{0,1,width,width+1,plane,plane+1,plane+width,plane+width+1};
        const unsigned stride[]={1,width,plane};
        merged.assign(plane*depth,0);
        unsigned count=0;
        // Check the halo too. Otherwise a uniform parent would never split
        // when an approaching wave first reached its neighbour.
        const auto eligible=[&](unsigned i) {
            if (!links[i].fluid) return false;
            const auto ref=field[i];
            for (auto delta:offset) {
                const unsigned j=i+delta;
                if (!links[j].fluid || links[j].inlet || !smooth(ref,field[j])) return false;
                for (int k:links[j].neighbor)
                    if (k<-1 || (k>=0 && !smooth(ref,field[k]))) return false;
            }
            return true;
        };
        // Align from each outside edge to avoid a one-sided seam at the jet.
        const auto span=width/2/block*block;
        const auto start=[&](unsigned n) { return n<span ? n : width-block-(n-span); };
        for (unsigned z=protectedLayers;z+block<=depth;z+=block)
            for (unsigned by=0;by<2*span;by+=block)
                for (unsigned bx=0;bx<2*span;bx+=block) {
                    const unsigned x=start(bx);
                    const unsigned y=start(by);
                    const auto i=z*plane+y*width+x;
                    if (!eligible(i)) continue;
                    simd_double4 q{};
                    double energy=0;
                    for (auto delta:offset) {
                        const auto& g=field[i+delta];
                        q+=simd_double4{g.q.x,g.q.y,g.q.z,double(g.q.w)+tail[i+delta]};
                        energy+=g.energy;
                    }
                    q/=double(children);
                    G mean{};
                    mean.q={float(q.x),float(q.y),float(q.z),float(q.w)};
                    mean.energy=float(energy/children);
                    mean.inv=1.f/mean.q.w;
                    const auto v=mean.q.xyz*mean.inv;
                    mean.p=float(state.ambient)+(gamma-1.f)*(mean.energy-0.5f*simd_dot(v,mean.q.xyz));
                    mean.sound=std::sqrt(gamma*mean.p*mean.inv);
                    maxWave=std::max(maxWave,double(mean.sound+simd_reduce_max(simd_abs(v))));
                    for (auto delta:offset) {
                        merged[i+delta]=1;
                        field[i+delta]=mean;
                        tail[i+delta]=float(q.w-mean.q.w);
                    }
                    leaves[count++]={i,0};
                }
        state.coarseCells=count;
        // One flux suffices on like-sized faces. Otherwise sum the four
        // finest fluxes in the shader so either side sees the same exchange.
        for (unsigned j=0;j<count;++j) {
            const unsigned i=leaves[j].x;
            for (unsigned face=0;face<6;++face) {
                const int k=links[i+(face%2)*stride[face/2]].neighbor[face];
                if (k>=0 && !merged[k]) leaves[j].y|=1u<<face;
            }
        }
        // A new volume average can move a directional maximum to a
        // different cell. Re-establish a conservative bound for the first
        // pass, then let the GPU recompute the per-axis maxima.
        for (auto i:fluidCells) if (!merged[i]) {
            leaves[count++]={i,0};
            const G& g=field[i];
            maxWave=std::max(maxWave,double(g.sound+simd_reduce_max(simd_abs(g.q.xyz))*g.inv));
        }
        state.leafCells=count;
    }
};
} // namespace cad::air
