    // Static topology and dynamic lists for the adaptive variants of all
    // three solvers. Only the tiny counter buffer is read at batch end.
    struct MeshBuffers {
        struct Block { unsigned first,count,offset,faces; };
        struct Aperture { int face[6]={-3,-3,-3,-3,-3,-3}; };
        struct FluxRegister { simd_float4 conserved; float energy; };
        static_assert(sizeof(FluxRegister)==32);
        struct Params {
            unsigned blocks,pinned,phase,period;
            float refine,coarsen;
        } params;
        struct Counters {
            unsigned fine,coarse,minimum,maximum,changes,through;
            unsigned slow,pad;
            uint64_t updates,coarseUpdates,skipped,pairs;
        };
        static_assert(sizeof(Block)==16 && sizeof(Aperture)==24 && sizeof(Params)==24 && sizeof(Counters)==64);
        AdaptiveMesh& mesh;
        id<MTLBuffer> blocks,apertures,split,work,jumps,counters;
        id<MTLBuffer> full,registers;
        unsigned threads;
        MeshBuffers(AdaptiveMesh& mesh,const Pipeline& pipeline,const std::vector<Links>& map):mesh(mesh) {
            params={unsigned(mesh.patches.size()),mesh.pinned,0,meshPeriod,float(refineJump),float(coarsenJump)};
            std::vector<Block> info;
            std::vector<Aperture> edges;
            for (unsigned k=0;k<mesh.patches.size();++k) {
                const auto [i,n]=mesh.patches[k];
                const unsigned offset=unsigned(edges.size());
                if (n>1) {
                    // Four lanes per parent. Each lane owns one aperture per
                    // direction. An internal wall can require a second strip.
                    unsigned counts[6]={};
                    edges.resize(offset+4);
                    for (unsigned f=0;f<6;++f) for (unsigned j=i;j<i+n;++j) {
                        const int other=map[j].face[f];
                        if (other>=0 && mesh.parent[other]==k) continue;
                        if (counts[f]>=4) edges.resize(offset+8);
                        edges[offset+counts[f]++].face[f]=other;
                    }
                }
                info.push_back({i,n,offset,unsigned(edges.size()-offset)});
            }
            if (edges.empty()) edges.emplace_back();
            blocks=pipeline.table(info);
            apertures=pipeline.table(edges);
            split=pipeline.table(mesh.split);
            work=pipeline.buffer(sizeof(unsigned)*(map.size()+(mesh.local ? mesh.patches.size() : 0)));
            jumps=pipeline.buffer(sizeof(float)*map.size());
            counters=pipeline.buffer(sizeof(Counters));
            if (mesh.local) {
                full=pipeline.table(mesh.full);
                registers=pipeline.buffer(4*sizeof(FluxRegister)*mesh.patches.size());
            }
            threads=std::min<NSUInteger>(512,pipeline.adapt.maxTotalThreadsPerThreadgroup)/32*32;
        }
        void upload() {
            std::memcpy(split.contents,mesh.split.data(),mesh.split.size()*sizeof(unsigned));
            auto* list=static_cast<unsigned*>(work.contents);
            unsigned fine=0,fastMerged=0,slow=0;
            for (unsigned k=0;k<mesh.patches.size();++k) {
                const auto [i,n]=mesh.patches[k];
                if (mesh.split[k]) for (unsigned j=i;j<i+n;++j) list[fine++]=j;
                else if (mesh.local && mesh.full[k]) list[mesh.parent.size()+slow++]=k;
                else list[mesh.parent.size()-1-fastMerged++]=k;
            }
            const unsigned coarse=fastMerged+slow;
            *static_cast<Counters*>(counters.contents)={fine,coarse,fine+coarse,fine+coarse,0,0,slow,0,0,0,0,0};
            if (mesh.local) {
                auto* slowTag=static_cast<float*>(jumps.contents);
                for (unsigned i=0;i<mesh.parent.size();++i) slowTag[i]=mesh.slow(i);
            }
        }
        void read() const {
            std::memcpy(mesh.split.data(),split.contents,mesh.split.size()*sizeof(unsigned));
        }
        void bind(id<MTLComputeCommandEncoder> encoder,bool first) {
            if (first) {
                params.phase=mesh.phase;
                auto& c=*static_cast<Counters*>(counters.contents);
                c.updates=c.through=c.changes=0;
                c.coarseUpdates=c.skipped=c.pairs=0;
                c.minimum=c.maximum=c.fine+c.coarse;
            }
            id<MTLBuffer> data[]={blocks,apertures,split,work,jumps,counters};
            for (unsigned j=0;j<std::size(data);++j) [encoder setBuffer:data[j] offset:0 atIndex:11+j];
            [encoder setBytes:&params length:sizeof(params) atIndex:17];
            if (mesh.local) {
                [encoder setBuffer:full offset:0 atIndex:18];
                [encoder setBuffer:registers offset:0 atIndex:19];
            }
        }
        void finish(Profile& stats,unsigned steps) {
            auto c=*static_cast<const Counters*>(counters.contents);
            if (c.through>steps || !c.minimum || c.maximum>stats.baseCells)
                throw std::runtime_error("Invalid adaptive exhaust cell count");
            stats.activeCells=c.fine+c.coarse;
            stats.fineCells=c.fine;
            stats.minCells=std::min(stats.minCells,c.minimum);
            stats.maxCells=std::max(stats.maxCells,c.maximum);
            stats.meshChanges+=c.changes;
            stats.activeCellSteps+=c.updates+uint64_t(steps-c.through)*stats.activeCells;
            stats.coarseCellSteps+=c.coarseUpdates+uint64_t(steps-c.through)*c.coarse;
            stats.skippedCoarseSteps+=c.skipped;
            stats.pairedSteps+=c.pairs;
            mesh.phase=(params.phase+steps)%meshPeriod;
        }
    };
    std::unique_ptr<MeshBuffers> lod;
