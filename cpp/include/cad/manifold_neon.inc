    // Two independent lanes per pack. No physical symmetry is assumed.
    // Only matching normal/neighbor pairs take the vectorized flux path.
    using V=float64x2_t;
    struct State {
        V rho,m[3],e;
        Gas lane(unsigned b) const { return {rho[b],{m[0][b],m[1][b],m[2][b]},e[b]}; }
        void set(unsigned b,Gas v) {
            rho[b]=v.density;
            for (unsigned a=0;a<3;a++) m[a][b]=v.momentum[a];
            e[b]=v.energy;
        }
    };
    struct Prim {
        V v[3],p,c;
        Primitive lane(unsigned b) const { return {{v[0][b],v[1][b],v[2][b]},p[b],c[b]}; }
    };
    struct Pack {
        State q,d;
        Prim w;
    };
    std::vector<Pack> packs;
    std::vector<unsigned> position;
    struct Interactions {
        std::vector<Pair> paired,solo;
        std::vector<std::pair<unsigned,Gas>> deferred;
        std::vector<Boundary> pairedWall,soloWall;
    };
    Interactions links[3];
    void pairCells(const Cells& cells) {
        const unsigned n=cells.size(),none=n;
        std::vector<unsigned> mate(n,none);
        // Search in local Y along the collector. Longer spacings favor
        // repeated runners, shorter ones fill the gaps in tailpipes.
        for (int step:{16,4,2,1}) for (const auto& [xyz,i]:cells) if (mate[i]==none) {
            auto other=xyz;
            other[1]+=step;
            const auto it=cells.find(other);
            if (it!=cells.end() && mate[it->second]==none) {
                mate[i]=it->second;
                mate[it->second]=i;
            }
        }
        // Otherwise the scalar cleanup can cost more than packing saves.
        const size_t unmatched=std::count(mate.begin(),mate.end(),none);
        if (unmatched>n/4) return;
        packs.reserve((n+unmatched)/2);
        position.resize(n);
        // An unused lane holds still air and has no faces, so it cannot
        // exceed the atmospheric floor of the global CFL speed bound.
        for (unsigned i=0;i<n;++i) if (mate[i]>i) {
            position[i]=2*packs.size();
            if (mate[i]!=none) position[mate[i]]=position[i]+1;
            packs.emplace_back();
            packs.back().q.set(1,atmosphere);
        }
        for (unsigned a=0;a<3;++a) {
            auto& list=links[a];
            std::vector<unsigned> next(n,none);
            for (auto [i,j]:interior[a]) next[i]=j;
            for (auto [i,j]:interior[a]) {
                const auto l=position[i],r=position[j];
                if (mate[i]!=none && mate[j]!=none && next[mate[i]]==mate[j] && !((l^r)&1)) {
                    if (!(l&1)) list.paired.push_back({l/2,r/2});
                } else list.solo.push_back({l,r});
            }
            // On each axis the original scalar sweep applies the negative
            // face before the positive face. Defer the left-hand update
            // when the cell's negative face belongs to the vector sweep.
            std::vector<bool> receives(packs.size());
            for (auto edge:list.paired) receives[edge.j]=true;
            for (auto [l,r]:list.solo) if (receives[l/2])
                list.deferred.push_back({l,{}});
            std::vector<int> wall(n);
            for (auto [i,s]:walls[a]) wall[i]|=s>0 ? 2 : 1;
            for (auto [i,s]:walls[a]) {
                unsigned l=position[i];
                if (mate[i]!=none && wall[mate[i]]==wall[i]) {
                    if (!(l&1)) list.pairedWall.push_back({l/2,s});
                } else list.soloWall.push_back({l,s});
            }
        }
    }
    void uploadPairs() {
        for (unsigned i=0;i<gas.size();++i) {
            auto j=position[i];
            packs[j/2].q.set(j%2,gas[i]);
        }
        for (auto& c:packs) c.d={};
        updatePairs<false>();
    }
    template<bool apply=true> void updatePairs() {
        V peak={0,0};
        uint64x2_t valid=vdupq_n_u64(~uint64_t(0));
        for (auto& c:packs) {
            auto& q=c.q;
            auto& w=c.w;
            if constexpr (apply) {
                q.rho+=c.d.rho;
                q.e+=c.d.e;
                for (unsigned a=0;a<3;++a) q.m[a]+=c.d.m[a];
                c.d={};
            }
            V inv=1./q.rho;
            for (unsigned a=0;a<3;++a) w.v[a]=q.m[a]*inv;
            const auto &v=w.v;
            w.p=(gamma-1)*(q.e-0.5*(q.m[0]*v[0]+q.m[1]*v[1]+q.m[2]*v[2]));
            valid&=vcgtzq_f64(q.rho)&vcgtzq_f64(w.p)&vcleq_f64(w.p,vdupq_n_f64(std::numeric_limits<double>::max()));
            w.c=vsqrtq_f64((gamma*w.p)/q.rho);
            V speed=vmaxq_f64(vabsq_f64(v[0]),vmaxq_f64(vabsq_f64(v[1]),vabsq_f64(v[2])));
            peak=vmaxq_f64(peak,w.c+speed);
        }
        if (!valid[0] || !valid[1]) throw std::runtime_error(invalidGas);
        speedBound=std::max(outside.sound,vmaxvq_f64(peak));
    }
    void downloadPairs() const {
        for (unsigned i=0;i<gas.size();++i) {
            auto j=position[i];
            gas[i]=packs[j/2].q.lane(j%2);
        }
    }
    Primitive pairedValue(unsigned i) const {
        const auto j=position[i];
        return packs[j/2].w.lane(j%2);
    }
    qev::Port pairedPort(const End& end) const {
        double pressure=0,density=0;
        for (auto i:end.cells) {
            auto j=position[i];
            pressure+=packs[j/2].w.p[j%2];
            density+=packs[j/2].q.rho[j%2];
        }
        return {pressure/end.cells.size(),pressure/(gasConstant*density),volume*end.cells.size()};
    }
    template<unsigned a> void pairedTransport(double ratio) {
        auto& list=links[a];
        size_t def=0;
        const auto count=list.deferred.size();
        for (auto [i,j]:list.solo) {
            Pack &l=packs[i/2],&r=packs[j/2];
            const auto flow=Domain::flux<a>(l.q.lane(i%2),r.q.lane(j%2),l.w.lane(i%2),r.w.lane(j%2),0,ambient)*ratio;
            if (def<count && list.deferred[def].first==i) list.deferred[def++].second=flow;
            else { auto left=l.d.lane(i%2); left-=flow; l.d.set(i%2,left); }
            auto right=r.d.lane(j%2); right+=flow; r.d.set(j%2,right);
        }
        for (auto [i,j]:list.paired) {
            Pack &l=packs[i],&r=packs[j];
            const V u=l.w.v[a],v=r.w.v[a];
            const V wave=vmaxq_f64(vabsq_f64(u)+l.w.c,vabsq_f64(v)+r.w.c);
            const V dl=u+wave,dr=v-wave;
            const V mass=(l.q.rho*dl+r.q.rho*dr)*(0.5*ratio);
            const V energy=(l.q.e*dl+r.q.e*dr+l.w.p*u+r.w.p*v)*(0.5*ratio);
            l.d.rho-=mass;
            r.d.rho+=mass;
            l.d.e-=energy;
            r.d.e+=energy;
            for (unsigned axis=0;axis<3;++axis) {
                const V lm=l.q.m[axis]*dl,rm=r.q.m[axis]*dr;
                V momentum=lm+rm;
                if (axis==a) momentum+=l.w.p+r.w.p-2*ambient;
                const auto amount=momentum*(0.5*ratio);
                l.d.m[axis]-=amount;
                r.d.m[axis]+=amount;
            }
        }
        for (const auto& [i,flow]:list.deferred) {
            auto& d=packs[i/2].d;
            auto left=d.lane(i%2); left-=flow; d.set(i%2,left);
        }
        for (auto [i,s]:list.pairedWall) {
            Pack& c=packs[i];
            const V u=c.w.v[a]*double(s);
            const V impact=c.q.rho*u*(c.w.c+vabsq_f64(u)+u);
            const V p=vmaxq_f64(Domain::minWallRatio*c.w.p,c.w.p+impact);
            c.d.m[a]-=(p-ambient)*double(s)*ratio;
        }
        for (auto [i,s]:list.soloWall) {
            Pack& c=packs[i/2];
            const auto p=c.w.lane(i%2);
            const double wall=Domain::wallPressure(c.q.lane(i%2),p,p.velocity[a]*s);
            c.d.m[a][i%2]-=(wall-ambient)*s*ratio;
        }
        for (auto [i,s]:open[a]) {
            const auto j=position[i];
            Pack& c=packs[j/2];
            const auto q=c.q.lane(j%2);
            const auto p=c.w.lane(j%2);
            const auto flow=s>0 ? Domain::flux<a>(q,atmosphere,p,outside,0,ambient)
                                : Domain::flux<a>(atmosphere,q,outside,p,0,ambient);
            const auto amount=flow*(s*ratio);
            auto d=c.d.lane(j%2); d-=amount; c.d.set(j%2,d);
            boundaryMass+=amount.density*volume;
            boundaryEnergy+=amount.energy*volume;
        }
    }
    void pairedAdvance(double h,const std::vector<Charge>& charges,Result& r) {
        const double ratio=h/spacing;
        pairedTransport<0>(ratio);
        pairedTransport<1>(ratio);
        pairedTransport<2>(ratio);
        for (size_t k=0;k<charges.size();++k) if (charges[k].area>0) {
            const auto& end=intake[k];
            const auto flow=Exhaust::exchange(h,r.mass[k],r.energy[k],charges[k].volume,charges[k].area,
                                               pairedPort(end),r.jetJ[k]);
            // Reuse the common valve transfer law. Synchronize the small
            // inlet stencil only. Full scalar state is needed on export.
            for (auto i:end.cells) {
                auto j=position[i];
                gas[i]=packs[j/2].q.lane(j%2);
                delta[i]=packs[j/2].d.lane(j%2);
            }
            Domain::transfer(flow,end.port.axis,end.cells,volume,gas,delta);
            for (auto i:end.cells) {
                auto j=position[i];
                packs[j/2].d.set(j%2,delta[i]);
            }
            r.mass[k]-=flow.mass;
            r.energy[k]-=flow.energy;
        }
        updatePairs();
    }
