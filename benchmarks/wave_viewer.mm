// Run with benchmarks/wave_viewer.mk. Use the same Workspace implementation so
// changes to Live scheduling, transport and panel updates affect this test.
#define main forgeApplicationMain
#import "App.mm"
#undef main

#include <charconv>
#include <cstdio>
#include <memory>
#include <set>

namespace wavebench {
constexpr CGFloat canvasWidth=1200, canvasHeight=770, panelOpacity=0.01;
constexpr double msPerSecond=1000, timeoutSeconds=20, percentile=0.95;
constexpr unsigned warmupSteps=10, outputSteps=100, rateWindow=10;
constexpr double endMs=2200; // dimensionless t=2.2 in the viewer's timebase
NSString *const example=@"examples/10-detonation-wave.ts";

[[noreturn]] void fail(NSString *error) {
    fprintf(stderr,"Wave viewer benchmark failed: %s\n",error.UTF8String);
    std::exit(EXIT_FAILURE);
}
double p95(std::vector<double> times) {
    if (times.empty()) fail(@"no timing samples");
    std::sort(times.begin(),times.end());
    return times[std::size_t(std::ceil(times.size()*percentile))-1];
}
unsigned indexFrom(const char *value) {
    unsigned result=0;
    const auto end=value+std::strlen(value);
    const auto parsed=std::from_chars(value,end,result);
    if (parsed.ec!=std::errc{} || parsed.ptr!=end) fail(@"invalid choice index");
    return result;
}
struct Sweep {
    std::vector<unsigned> choices;
    unsigned backend;
    unsigned beam;
    size_t index=0;
    NSDictionary *patch() const {
        return @{@"backend":@(backend), @"beam":@(beam), @"axialCells":@(choices.empty()?0:choices[index])};
    }
    void configure(NSArray *controls) {
        if (!choices.empty()) return;
        for (NSDictionary *control in controls) if ([control[field::key] isEqual:@"axialCells"])
            for (unsigned i=0;i<[control[field::options] count];++i) choices.push_back(i);
        if (choices.empty()) fail(@"axialCells choices unavailable");
    }
};
struct Run {
    unsigned advanced=0;
    bool warming=true, finished=false;
    double request=0;
    std::vector<double> solver, roundTrip, rendered, replies;
    std::set<double> renderedSamples;
    size_t presentations=0;
    NSArray *shape=nil;
    NSString *analysis=nil;

    void report(Viewport *view, const Sweep& sweep, double end, double stamp) {
        if (rendered.size()<2 || advanced!=outputSteps || replies.size()!=outputSteps+1 ||
            !(end>replies.front()) || stamp!=endMs || !analysis)
            fail(@"incomplete Live playback or missing Metal presentations");
        std::sort(rendered.begin(),rendered.end());
        std::vector<double> gaps;
        for (size_t i=1;i<rendered.size();++i)
            gaps.push_back(msPerSecond*(rendered[i]-rendered[i-1]));
        const double elapsed=end-replies.front(), units=stamp/msPerSecond;
        double slowestWindow=0;
        for (size_t i=rateWindow;i<replies.size();++i)
            slowestWindow=std::max(slowestWindow,replies[i]-replies[i-rateWindow]);
        auto report=@{@"choice":@(sweep.choices[sweep.index]), @"shape":shape, @"gpu":view.device.name,
            @"backend":@(sweep.backend), @"beam":@(sweep.beam), @"analysis":analysis,
            @"pixels":@[@(view.drawableSize.width),@(view.drawableSize.height)],
            @"msaa":@(view.sampleCount), @"wall_s":@(elapsed),
            @"sim_units":@(units), @"sim_units_per_s":@(units/elapsed), @"wall_s_per_unit":@(elapsed/units),
            @"min_10_step_units_per_s":@(units*rateWindow/outputSteps/slowestWindow),
            @"output_steps":@(advanced), @"simulation_fps":@(advanced/(replies.back()-replies.front())),
            @"solve_p95_ms":@(p95(solver)), @"roundtrip_p95_ms":@(p95(roundTrip)),
            @"clock":@"Metal queue completion", @"rendered_frames":@(rendered.size()),
            @"unique_rendered_samples":@(renderedSamples.size()),
            @"presentations":@(presentations), @"render_fps":@(rendered.size()/elapsed),
            @"render_gap_p95_ms":@(p95(gaps)),
            @"render_gap_max_ms":@(*std::max_element(gaps.begin(),gaps.end()))};
        NSData *json=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingSortedKeys error:nil];
        if (!json) fail(@"invalid timing data");
        printf("%.*s\n",int(json.length),static_cast<const char *>(json.bytes));
        fflush(stdout);
    }
};
} // namespace wavebench

@interface Viewport (MetalDelegate) <MTKViewDelegate>
@end
@interface BenchViewport : Viewport
@property(nonatomic,copy) void (^rendered)(double);
@end
@implementation BenchViewport
- (void)drawInMTKView:(MTKView *)view {
    if (!self.currentDrawable) return;
    [super drawInMTKView:view];
    // An occluded drawable gets a zero presentation timestamp. Append
    // a marker to the actual renderer's serial queue to time GPU completion
    // independently of WindowServer and without blocking Live playback.
    const auto callback=self.rendered;
    if (!callback) return;
    id<MTLCommandQueue> queue=[self valueForKey:@"queue"];
    id<MTLCommandBuffer> fence=[queue commandBuffer];
    if (!fence) wavebench::fail(@"unavailable viewport command queue");
    [fence addCompletedHandler:^(id<MTLCommandBuffer> command) {
        if (command.error) wavebench::fail(command.error.localizedDescription);
        const auto at=CACurrentMediaTime();
        dispatch_async(dispatch_get_main_queue(),^{callback(at);});
    }];
    [fence commit];
}
@end

@implementation Workspace (WaveViewerBenchmark)
- (void)benchmarkSweep:(std::shared_ptr<wavebench::Sweep>)sweep {
    using namespace wavebench;
    // An ordered window is required for CAMetalDrawable.presentedTime.
    // Avoid activation, shadow, pointer interception and Dock/UI changes.
    const auto frame=NSMakeRect(0,0,ui::sidebar+canvasWidth,canvasHeight);
    _window=[[NSPanel alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskNonactivatingPanel
                                        backing:NSBackingStoreBuffered defer:NO];
    _window.hasShadow=NO;
    _window.hidesOnDeactivate=NO;
    _window.ignoresMouseEvents=YES;
    _window.alphaValue=panelOpacity;
    _window.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,ui::sidebar,canvasHeight)];
    [_window.contentView addSubview:_scroll];
    _canvas=[[NSView alloc] initWithFrame:NSMakeRect(ui::sidebar,0,canvasWidth,canvasHeight)];
    [_window.contentView addSubview:_canvas];
    NSError *error=nil;
    _view=[[BenchViewport alloc] initWithFrame:_canvas.bounds error:&error];
    if (!_view) fail(error.localizedDescription);
    [_canvas addSubview:_view];
    [self addToolbar:_canvas];
    _expansion=[NSMutableDictionary dictionary];
    _first=YES;
    [_window center];
    [_window orderFrontRegardless];

    __block auto current=std::make_shared<Run>();
    const auto advance=_timeline.advance;
    _timeline.advance=^BOOL(double ms,double audioRate) {
        const double before=CACurrentMediaTime();
        if (!advance(ms,audioRate)) return NO;
        current->request=before;
        return YES;
    };
    const auto presented=_view.framePresented;
    _modelPath=[[NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent
        URLByAppendingPathComponent:example] URLByResolvingSymlinksInPath].path;
    __weak Workspace *owner=self;
    __block double lastActivity=CACurrentMediaTime();
    _session=[[ModelSession alloc] initWithModel:_modelPath receive:^(NSDictionary *scene) {
        const double now=CACurrentMediaTime();
        lastActivity=now;
        const auto run=current;
        if (scene[field::error]) fail(scene[field::error]);
        auto workspace=owner;
        auto player=workspace->_timeline;
        if (NSDictionary *motion=scene[field::motion]) {
            sweep->configure(scene[field::controls]);
            run->shape=motion[field::volume][field::shape];
            [workspace receive:scene];
            run->analysis=player.sample[field::analysis];
            if (!player.live || workspace->_slicePanel.hidden || !run->shape)
                fail(@"expected a visible Live volume");
            if (!run->warming) run->replies.push_back(CACurrentMediaTime());
            [player play];
            return;
        }
        const unsigned steps=[scene[field::steps] unsignedIntValue];
        const double stamp=[scene[field::sample][field::ms] doubleValue];
        run->advanced+=steps;
        if (run->warming) {
            const bool reset=run->advanced>=warmupSteps;
            if (reset) [player pause];
            [workspace receive:scene];
            if (reset) {
                run->warming=false;
                run->advanced=0;
                [workspace->_session restartStudy];
            }
            return;
        }
        if (steps) {
            run->replies.push_back(now);
            run->solver.push_back([scene[field::solveMs] doubleValue]);
            run->roundTrip.push_back(msPerSecond*(now-run->request));
        }
        // Each draw captures the corresponding solver sample. UI updates
        // coalesced by AppKit do not increment the completed frame count.
        workspace->_view.framePresented=^(double at) {
            presented(at);
            ++run->presentations;
        };
        ((BenchViewport *)workspace->_view).rendered=^(double at) {
            if (run->finished) return;
            run->rendered.push_back(at);
            run->renderedSamples.insert(stamp);
            if (stamp>=endMs) {
                run->finished=true;
                auto app=owner;
                run->report(app->_view,*sweep,at,stamp);
                if (++sweep->index<sweep->choices.size()) {
                    current=std::make_shared<Run>();
                    app->_view.framePresented=presented;
                    ((BenchViewport *)app->_view).rendered=nil;
                    [app->_session update:sweep->patch() reset:YES solved:YES];
                    return;
                }
                [app->_session stop];
                [app->_window orderOut:nil];
                [NSApp terminate:nil];
            }
        };
        if (stamp>=endMs) [player pause];
        [workspace receive:scene];
        if (workspace->_slicePanel.hidden) fail(@"missing or malformed field");
    }];
    [_session update:sweep->patch() reset:NO solved:YES];
    [NSTimer scheduledTimerWithTimeInterval:timeoutSeconds repeats:YES block:^(NSTimer *) {
        if (CACurrentMediaTime()-lastActivity>timeoutSeconds)
            fail([NSString stringWithFormat:@"timed out after %u steps, %zu completed frames",
                current->advanced,current->rendered.size()]);
    }];
}
@end

int main(int argc,char **argv) {
    @autoreleasepool {
        if (argc<4) wavebench::fail(@"pass a backend, beam and axialCells choice indices or all");
        auto sweep=std::make_shared<wavebench::Sweep>();
        sweep->backend=wavebench::indexFrom(argv[1]);
        sweep->beam=wavebench::indexFrom(argv[2]);
        if (argc!=4 || std::strcmp(argv[3],"all")!=0)
            for (int i=3;i<argc;++i) sweep->choices.push_back(wavebench::indexFrom(argv[i]));
        NSApplication *app=[NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) Workspace *workspace=[Workspace new];
        [workspace benchmarkSweep:sweep];
        [app run];
    }
}
