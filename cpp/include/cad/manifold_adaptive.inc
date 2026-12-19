    // Two levels of the same sparse grid. Each connected part of a 2x2x2
    // block can split independently. A merged volume has one conserved
    // state replicated in its child slots so fine neighbours can use the
    // original aperture and checkpoints retain an unambiguous layout.
    static constexpr unsigned meshPeriod=8;
    static constexpr double refineJump=0.012,coarsenJump=0.004;
    struct Patch { unsigned first,count; };
    struct AdaptiveMesh {
        std::vector<Patch> patches;
        std::vector<unsigned> parent,split;
        std::vector<Index> coordinates;
        std::vector<double> sensor;
        // Coarse intervals cover two fine steps. Keep the impulse at
        // fine/coarse interfaces until both sides reach the same time.
        bool local{},defer{};
        double held{};
        std::vector<Gas> pending;
        std::vector<unsigned> full;
        unsigned slowCount{};
        bool slow(unsigned i) const { return full[parent[i]] && !split[parent[i]]; }
        unsigned pinned{},phase{};
    };
    std::unique_ptr<AdaptiveMesh> mesh;
    void meshCounts() {
        unsigned active=0,fine=0;
        for (unsigned k=0;k<mesh->patches.size();++k) {
            const auto n=mesh->patches[k].count;
            if (mesh->split[k]) { active+=n; fine+=n; }
            else ++active;
        }
        stats.fineCells=fine;
        stats.activeCells=active;
        stats.minCells=std::min(stats.minCells,active);
        stats.maxCells=std::max(stats.maxCells,active);
        if (mesh->local) {
            mesh->slowCount=0;
            for (unsigned k=mesh->pinned;k<mesh->patches.size();++k)
                mesh->slowCount+=mesh->full[k] && !mesh->split[k];
        }
    }
    void buildMesh(const Cells& index,bool local) {
        // Ports and open faces stay at base pitch, including oblique cuts.
        std::vector<bool> fixed(index.size());
        for (const auto& end:intake) for (auto i:end.cells) fixed[i]=true;
        for (const auto& end:mouth) for (auto i:end.cells) fixed[i]=true;
        auto ids=partitions(index,2,fixed);
        mesh=std::make_unique<AdaptiveMesh>();
        auto& m=*mesh;
        // Singleton cells come first. Their ordering never depends on the
        // active set, so the GPU always reduces outlet fluxes in port order.
        std::vector<unsigned> sizes(index.size()),perm(index.size());
        for (auto id:ids) ++sizes[id];
        for (bool single:{true,false}) for (unsigned i=0;i<ids.size();++i) {
            const auto n=sizes[i];
            if (!n || (n==1)!=single) continue;
            perm[i]=m.parent.size();
            m.parent.insert(m.parent.end(),n,m.patches.size());
            m.patches.push_back({perm[i],n});
            m.split.push_back(single);
            m.pinned+=single;
            stats.maxVolumeCells=std::max(stats.maxVolumeCells,n);
        }
        for (auto& id:ids) id=perm[id]++;
        m.coordinates.resize(index.size());
        for (const auto& [xyz,i]:index) m.coordinates[ids[i]]=xyz;
        for (auto& axis:interior) for (auto& f:axis) { f.i=ids[f.i]; f.j=ids[f.j]; }
        for (auto& axis:walls) for (auto& f:axis) f.i=ids[f.i];
        for (auto& axis:open) for (auto& f:axis) f.i=ids[f.i];
        for (auto& end:intake) for (auto& i:end.cells) i=ids[i];
        for (auto& end:mouth) for (auto& i:end.cells) i=ids[i];
        m.sensor.resize(m.patches.size());
        geometry.insert(geometry.end(),{-2.,double(meshPeriod),refineJump,coarsenJump});
        if (local) {
            geometry.push_back(2.); // incompatible with shared-time checkpoints
            m.local=true;
            m.pending.resize(m.patches.size());
            // A complete cube has twice the fine 6V/S length. Clipping
            // or missing internal faces reduce that bound. Keep those
            // volumes merged spatially but on the fast clock.
            m.full.resize(m.patches.size());
            for (const auto& axis:interior) for (auto [i,j]:axis)
                if (m.parent[i]==m.parent[j]) ++m.full[m.parent[i]];
            for (unsigned k=0;k<m.patches.size();++k)
                m.full[k]=m.patches[k].count==8 && m.full[k]==12;
        }
        meshCounts();
        stats.maxCells=stats.minCells=stats.activeCells;
    }
    void mergeDeltas() {
        // The external face impulses have already been accumulated with
        // equal and opposite signs. Divide their sum by the parent volume.
        for (unsigned k=mesh->pinned;k<mesh->patches.size();++k) if (!mesh->split[k]) {
            const auto [i,n]=mesh->patches[k];
            Gas sum{};
            for (unsigned j=i;j<i+n;++j) sum+=delta[j];
            if (mesh->defer && mesh->full[k]) {
                mesh->pending[k]=sum;
                sum={};
            } else if (mesh->held && mesh->full[k]) sum+=mesh->pending[k];
            std::fill_n(delta.begin()+i,n,sum*(1./n));
        }
    }
    void adaptCpu() {
        auto& m=*mesh;
        std::fill(m.sensor.begin(),m.sensor.end(),0.);
        for (const auto& axis:interior) for (auto [i,j]:axis) {
            const auto &a=primitive[i],&b=primitive[j];
            const auto v=a.velocity-b.velocity;
            const auto speed=std::max({std::abs(v.x),std::abs(v.y),std::abs(v.z)});
            const auto jump=std::max(std::abs(a.pressure-b.pressure)/std::min(a.pressure,b.pressure),
                                     speed/std::min(a.sound,b.sound));
            for (auto k:{m.parent[i],m.parent[j]}) m.sensor[k]=std::max(m.sensor[k],jump);
        }
        bool merged=false;
        for (unsigned k=m.pinned;k<m.patches.size();++k) {
            const unsigned split=m.sensor[k]>(m.split[k] ? coarsenJump : refineJump);
            if (split==m.split[k]) continue;
            ++stats.meshChanges;
            m.split[k]=split;
            if (split) continue;
            const auto [i,n]=m.patches[k];
            Gas mean{};
            for (unsigned j=i;j<i+n;++j) mean+=gas[j];
            std::fill_n(gas.begin()+i,n,mean*(1./n));
            merged=true;
        }
        if (merged) refresh();
        meshCounts();
    }
    void restoreMesh(std::vector<double>::const_iterator p,const std::vector<Gas>& saved) {
        const double phase=*p++;
        if (phase<0 || phase>=meshPeriod || phase!=std::floor(phase))
            throw std::invalid_argument(badState);
        for (unsigned k=0;k<mesh->patches.size();++k) {
            if (p[k]==1) continue;
            if (p[k]!=0 || k<mesh->pinned) throw std::invalid_argument(badState);
            const auto [i,n]=mesh->patches[k];
            for (unsigned j=i+1;j<i+n;++j) {
                auto& a=saved[i]; auto& b=saved[j];
                if (a.density!=b.density || a.energy!=b.energy ||
                    a.momentum.x!=b.momentum.x || a.momentum.y!=b.momentum.y ||
                    a.momentum.z!=b.momentum.z) throw std::invalid_argument(badState);
            }
        }
        mesh->phase=unsigned(phase);
        std::copy_n(p,mesh->split.size(),mesh->split.begin());
        meshCounts();
    }
