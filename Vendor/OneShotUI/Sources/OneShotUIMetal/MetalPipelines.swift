import Metal

/// Immutable GPU state shared by every renderer on a device. Text and image
/// caches remain per surface because they depend on its content.
struct MetalPipelines {
    let queue: any MTLCommandQueue
    let pipeline, glowPipeline, circlePipeline, radialPipeline, roundedPipeline, backdropPipeline,
        copyPipeline: any MTLRenderPipelineState
    let white: any MTLTexture
    @MainActor private static var byDevice: [UInt64: MetalPipelines] = [:]

    @MainActor static func shared(for device: any MTLDevice) throws -> MetalPipelines {
        if let shared = byDevice[device.registryID] { return shared }
        guard let queue = device.makeCommandQueue() else { throw MetalRenderer.RenderError.unavailable }
        let library = try device.makeLibrary(source: source, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "vertex_main")
        descriptor.fragmentFunction = library.makeFunction(name: "fragment_main")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.colorAttachments[0].isBlendingEnabled = true
        descriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.fragmentFunction = library.makeFunction(name: "fragment_glow")
        let glowPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.fragmentFunction = library.makeFunction(name: "fragment_rounded")
        let roundedPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.fragmentFunction = library.makeFunction(name: "fragment_circle")
        let circlePipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.fragmentFunction = library.makeFunction(name: "fragment_radial")
        let radialPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.colorAttachments[0].isBlendingEnabled = false
        descriptor.fragmentFunction = library.makeFunction(name: "fragment_backdrop")
        let backdropPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.fragmentFunction = library.makeFunction(name: "fragment_copy")
        let copyPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        let td = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        guard let white = device.makeTexture(descriptor: td) else { throw MetalRenderer.RenderError.unavailable }
        var pixel: UInt32 = .max
        white.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &pixel, bytesPerRow: 4)
        let shared = MetalPipelines(
            queue: queue, pipeline: pipeline, glowPipeline: glowPipeline, circlePipeline: circlePipeline,
            radialPipeline: radialPipeline,
            roundedPipeline: roundedPipeline, backdropPipeline: backdropPipeline, copyPipeline: copyPipeline,
            white: white)
        byDevice[device.registryID] = shared
        return shared
    }
    private static let source = """
        #include <metal_stdlib>
        using namespace metal;
        struct V { float2 position; float2 uv; float4 color; };
        struct O { float4 position [[position]]; float2 uv; float4 color; float2 point; };
        vertex O vertex_main(const device V *v [[buffer(0)]], constant float2 &size [[buffer(1)]], uint id [[vertex_id]]) {
            O o; o.position=float4(v[id].position.x/size.x*2-1,1-v[id].position.y/size.y*2,0,1);
            o.uv=v[id].uv; o.color=v[id].color; o.point=v[id].position; return o;
        }
        float clipCoverage(float2 point, constant float4 *clips, uint count) {
            float coverage=1.0;
            for (uint i=0;i<count;i++) {
                float4 rect=clips[i*2]; float radius=clips[i*2+1].x;
                float2 q=abs(point-(rect.xy+rect.zw*0.5))-rect.zw*0.5+radius;
                float d=length(max(q,0.0))+min(max(q.x,q.y),0.0)-radius;
                float aa=max(fwidth(d),0.35);
                coverage*=1.0-smoothstep(-aa*0.5,aa*0.5,d);
            }
            return coverage;
        }
        float roundedDistance(float2 point,float4 rect,float radius) {
            float2 q=abs(point-(rect.xy+rect.zw*0.5))-rect.zw*0.5+radius;
            return length(max(q,0.0))+min(max(q.x,q.y),0.0)-radius;
        }
        fragment float4 fragment_rounded(O in [[stage_in]], constant float4 &rect [[buffer(0)]],
                                         constant float4 &style [[buffer(3)]], constant float4 *clips [[buffer(1)]], constant uint &clipCount [[buffer(2)]]) {
            float d=roundedDistance(in.point,rect,style.x), aa=max(fwidth(d),0.35);
            float coverage=1.0-smoothstep(-aa*0.5,aa*0.5,d);
            if (style.y>0.0) {
                float4 inner=float4(rect.xy+style.y, max(float2(0.0),rect.zw-2.0*style.y));
                float innerD=roundedDistance(in.point,inner,max(0.0,style.x-style.y));
                coverage*=smoothstep(-aa*0.5,aa*0.5,innerD);
            }
            return in.color*coverage*clipCoverage(in.point,clips,clipCount);
        }
        fragment float4 fragment_main(O in [[stage_in]], texture2d<float> tex [[texture(0)]],
                                      constant float4 *clips [[buffer(1)]], constant uint &clipCount [[buffer(2)]]) {
            constexpr sampler s(mag_filter::linear,min_filter::linear,address::clamp_to_edge);
            return tex.sample(s,in.uv)*in.color*clipCoverage(in.point,clips,clipCount);
        }
        fragment float4 fragment_circle(O in [[stage_in]], constant float4 *clips [[buffer(1)]], constant uint &clipCount [[buffer(2)]]) {
            float d=length((in.uv-0.5)*2.0)-1.0;
            float aa=max(fwidth(d),0.00001);
            return in.color*(1.0-smoothstep(-aa*0.5,aa*0.5,d))*clipCoverage(in.point,clips,clipCount);
        }
        struct GradientStop { float4 position; float4 color; };
        bool radialProgress(float2 point,float4 geometry,thread float &result) {
            float2 delta=geometry.xy;float radius=geometry.z,dr=geometry.w;
            if (all(delta==float2(0.0)) && dr==0.0) return false;
            float scale=max(max(max(abs(point.x),abs(point.y)),max(abs(delta.x),abs(delta.y))),max(abs(radius),abs(dr)));
            if (!(scale>0.0) || !isfinite(scale)) return false;
            float2 p=point/scale,d=delta/scale;float r=radius/scale,rd=dr/scale;
            float distance=dot(d,d),change=rd*rd,a=distance-change,b=-2.0*(dot(p,d)+r*rd),c=dot(p,p)-r*r;
            float aTolerance=0.0000001*max(distance,change),bTolerance=0.0000002*(abs(p.x*d.x)+abs(p.y*d.y)+abs(r*rd));
            if (abs(a)<=aTolerance) {
                if (abs(b)<=bTolerance) return false;
                result=-c/b;return isfinite(result) && r+result*rd>=0.0;
            }
            float discriminant=b*b-4.0*a*c;
            if (!(discriminant>=0.0)) return false;
            float root=sqrt(discriminant),q=-0.5*(b+(b<0.0 ? -root:root));
            float first=q==0.0 ? -b/(2.0*a):q/a,second=q==0.0 ? first:c/q;
            bool firstOK=isfinite(first) && r+first*rd>=0.0,secondOK=isfinite(second) && r+second*rd>=0.0;
            if (!firstOK && !secondOK) return false;
            result=firstOK && secondOK ? max(first,second):(firstOK ? first:second);return true;
        }
        float2 radialLocation(float value) {
            if (value==0.0) return float2(0.0,-2048.0);
            int exponent=0;float significand=frexp(value,exponent);
            return float2(significand*2.0,float(exponent-1));
        }
        bool radialLocationLE(float2 a,float2 b) {
            if (a.x==0.0 || b.x==0.0) return a.x<=b.x;
            if ((a.x<0.0)!=(b.x<0.0)) return a.x<b.x;
            if (a.y!=b.y) return a.x>0.0 ? a.y<b.y:a.y>b.y;
            return a.x<=b.x;
        }
        float radialFraction(float2 value,float2 lower,float2 upper) {
            // Normalize this interval only; distant stops do not affect it.
            float exponent=max(value.y,max(lower.y,upper.y));
            float x=ldexp(value.x,int(value.y-exponent)),a=ldexp(lower.x,int(lower.y-exponent)),b=ldexp(upper.x,int(upper.y-exponent));
            float length=b-a;return length>0.0 ? clamp((x-a)/length,0.0,1.0):1.0;
        }
        fragment float4 fragment_radial(O in [[stage_in]],constant float4 &geometry [[buffer(0)]],
                                        constant float4 *clips [[buffer(1)]],constant uint &clipCount [[buffer(2)]],
                                        const device GradientStop *stops [[buffer(3)]],constant uint &stopCount [[buffer(4)]]) {
            float t=0.0;if (stopCount==0 || !radialProgress(in.uv,geometry,t)) return float4(0.0);
            float2 location=radialLocation(t);
            uint low=0,high=stopCount;
            // Upper bound chooses the last stop at an exact hard-duplicate location.
            while (low<high) { uint mid=low+(high-low)/2;if (radialLocationLE(stops[mid].position.xy,location)) low=mid+1;else high=mid; }
            float4 color;
            if (low==0) color=stops[0].color;
            else if (low==stopCount) color=stops[stopCount-1].color;
            else {
                GradientStop a=stops[low-1],b=stops[low];
                float fraction=radialFraction(location,a.position.xy,b.position.xy);
                color=mix(a.color,b.color,fraction);
            }
            return color*clipCoverage(in.point,clips,clipCount);
        }
        // Replace premultiplied scene RGBA, rather than accumulating it with
        // source-over blending. Physical fragment centers map 1:1 to the crop.
        fragment float4 fragment_backdrop(O in [[stage_in]], texture2d<float> original [[texture(0)]],
                                         texture2d<float> blurred [[texture(1)]],
                                         constant float4 &rect [[buffer(0)]], constant float4 &style [[buffer(3)]],
                                         constant float4 &crop [[buffer(4)]], constant float4 *clips [[buffer(1)]],
                                         constant uint &clipCount [[buffer(2)]]) {
            constexpr sampler s(filter::nearest,address::clamp_to_edge);
            float2 uv=(in.position.xy-crop.xy)/crop.zw;
            float d=roundedDistance(in.point,rect,style.x), aa=max(fwidth(d),0.35);
            float coverage=(1.0-smoothstep(-aa*0.5,aa*0.5,d))*clipCoverage(in.point,clips,clipCount);
            return mix(original.sample(s,uv),blurred.sample(s,uv),coverage*style.y);
        }
        fragment float4 fragment_copy(O in [[stage_in]], texture2d<float> tex [[texture(0)]]) {
            constexpr sampler s(filter::nearest,address::clamp_to_edge);
            return tex.sample(s,in.uv);
        }
        // Blur the transparent image's alpha, never a geometric badge behind it.
        fragment float4 fragment_glow(O in [[stage_in]], texture2d<float> tex [[texture(0)]],
                                      constant float4 &blurSettings [[buffer(0)]],
                                      constant float4 *clips [[buffer(1)]], constant uint &clipCount [[buffer(2)]]) {
            constexpr sampler s(mag_filter::linear,min_filter::linear,address::clamp_to_zero);
            float2 uv=in.uv*(1.0+2.0*blurSettings.xy)-blurSettings.xy;
            float alpha=0.0,weight=0.0;
            for (int y=-4;y<=4;y++) {
                for (int x=-4;x<=4;x++) {
                    float w=exp(-float(x*x+y*y)/8.0);
                    alpha+=tex.sample(s,uv+float2(x,y)*blurSettings.zw).a*w;
                    weight+=w;
                }
            }
            return in.color*(alpha/weight)*clipCoverage(in.point,clips,clipCount);
        }
        """
}
