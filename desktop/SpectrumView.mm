#import "SpectrumView.h"
#include "SampledSpectrum.hpp"
#include "MowerSpectrum.hpp"
#include <cstring>
#include <memory>

using namespace viewer::audio;
namespace {
constexpr CGFloat panelWidth=552, panelHeight=257, margin=16, panelGap=12, corner=10;
// Leave the camera toolbar and the expanded performance readout reachable.
constexpr CGFloat toolbarBottom=margin+40+panelGap, statsBottom=toolbarBottom+90+panelGap, statsRight=margin+276+panelGap;
constexpr CGFloat plotX=46, plotY=43, plotWidth=columns, plotHeight=rows, gridWeight=0.5;
constexpr CGFloat titleY=228, summaryY=204, tickY=24, captionY=6, inset=14;
constexpr CGFloat small=10, summarySize=11, traceWidth=1.4, tabsWidth=198;
constexpr CGFloat resetWidth=94, buttonHeight=22, compareWidth=142, buttonGap=6;
constexpr CGFloat panelScreenFraction=0.82;
constexpr CGFloat rampWidth=108, rampHeight=8, rampX=panelWidth-inset-rampWidth-53;
constexpr size_t timeDivisions=4, paletteSize=256, bitsPerChannel=8, channels=3;
constexpr CGFloat verticalSpacing=18, horizontalSpacing=46, markerRadius=2.5, hintX=298;
constexpr CGFloat shortTickGap=58, compactSummaryRight=rampX-32, sampleCentre=(panelWidth+tabsWidth-resetWidth)/2;
constexpr CGFloat messageTop=132, messageDetail=108;
constexpr CGFloat modeX=150, modeWidth=plotX+plotWidth-modeX, modeLabelRight=modeX-inset;
constexpr CGFloat modeTitleSize=13, modeTickHeight=7, modeRowHeight=40, modeMarkerWidth=2;
constexpr size_t maxModes=6;
constexpr double modeMargin=1.5;
constexpr double trackpadZoom=0.009, wheelZoom=0.16, wheelPan=22;
constexpr NSInteger seekClicks=1, resetClicks=2;
constexpr CGFloat dragThreshold=3;
constexpr CGFloat selectionOpacity=0.18, selectionStroke=1.5;
constexpr double fineWindowSeconds=0.1;
const NSRect plotRect=NSMakeRect(plotX,plotY,plotWidth,plotHeight);
enum class Tab : NSInteger { Spectrogram, Spectrum };
enum class Drag { Idle, Move, Pan, Select };
using RGB=std::array<unsigned char,channels>;
constexpr RGB gradient[]={{11,18,38},{39,42,97},{44,86,171},{22,157,193},{62,212,181},{248,218,95},{255,248,213}};
auto makeColors() {
    std::array<RGB,paletteSize> colors{};
    for (size_t i=0;i<paletteSize;++i) {
        const double progress=double(i)*(std::size(gradient)-1)/(paletteSize-1);
        const size_t base=std::min<size_t>(progress,std::size(gradient)-2);
        for (size_t c=0;c<channels;++c)
            colors[i][c]=std::lround(std::lerp(gradient[base][c],gradient[base+1][c],progress-base));
    }
    return colors;
}
const auto colors=makeColors();
constexpr int gridDB=15, kilo=1000;
constexpr double windowMS=double(msPerSecond)/sampleRate;
constexpr auto riff="RIFF", format="WAVEfmt ", dataTag="data";
constexpr size_t header=44, formatOffset=8, dataOffset=36, sizeOffset=40;
constexpr size_t codeOffset=20, channelsOffset=22, rateOffset=24, bitsOffset=34;
constexpr uint16_t linearPCM=1, mono=1, bits=16;
constexpr double pcmScale=32768;
NSString *const graph=@"Spectrogram", *const line=@"Spectrum", *const reference=@"Mower reference";
NSString *const showComparison=@"Compare runs…", *const reportName=@"engine-spectrogram", *const png=@"png";
NSString *const comparisonTitle=@"Forge  ·  Recorded mower, estimated exhaust and 3D air pressure  ·  ~2,880 rpm";
NSString *const comparisonTip=@"Compare estimated exhaust and 3D air pressure with the recorded mower at matched speed";
NSString *const chooseGraph=@"View frequency over time or inspect the spectrum";
NSString *const dbLabel=@"%.0f dBFS", *const dbFloor=@"%.0f", *const timeTick=@"%.2f", *const msTick=@"%.1f";
NSString *const relativeTime=@"Relative time (s)", *const clipTime=@"Sim time (ms)";
NSString *const soundTime=@"Audio (ms)";
NSString *const fineTick=@"%.3f", *const historyTitle=@"History", *const noRecording=@"No audio in this interval";
constexpr double fineWindowMs=10;
NSString *const clipProbe=@"%.1f Hz   ·   %.1f dBFS   ·   %.2f ms";
NSString *const probeFormat=@"%.1f Hz   ·   %.1f dBFS   ·   %.3f s";
NSString *const traceProbe=@"%.1f Hz   ·   %.1f dB/Hz", *const mowerProbe=@"Mower   %.1f dB/Hz";
NSString *const navigationHint=@"Scroll or pinch to zoom   ·   Drag to pan";
NSString *const spectrogramHint=@"Drag to zoom   ·   ⇧ drag to pan   ·   Pinch both axes";
NSString *const bakedHint=@"Click to seek   ·   Drag to zoom   ·   ⇧ drag to pan";
NSString *const zoomHelp=@"Drag a box to zoom time and frequency. Shift-drag to pan. Scroll for frequency, Option-scroll for time.";
NSString *const resetLabel=@"Reset view", *const resetTip=@"Reset both axes, or double-click the plot";
NSString *const tooltip=@"Compare with the whole mower at roughly 2,880 rpm. Leena Ahonen / Work With Sounds, Werstas · CC BY 4.0";
NSString *const waiting=@"Press Play to analyse live audio", *const silent=@"No signal", *const unavailable=@"Unsupported audio format";
NSString *const liveTitle=@"Live", *const bakedTitle=@"Baked";
NSString *const peakFormat=@"%@    %.0f Hz peak", *const compareFormat=@"Mower    %d Hz peak";
NSString *const bakedStatus=@"%@   ·   %.1f ms";
NSString *const caption=@"Relative dB/Hz   ·   %.0f ms";
NSString *const units=@"Frequency (Hz)", *const intTick=@"%d", *const kTick=@"%gk", *const hzTick=@"%g";
NSString *const accessibility=@"Simulation audio analysis";
NSString *const velocityTitle=@"Velocity", *const motionAccessibility=@"Motion frequency analysis";
NSString *const noSignalTitle=@"No time series", *const collectMotion=@"Play to collect more velocity samples.";
NSString *const collectAudio=@"Waiting for more audio samples";
NSString *const compactPeak=@"%@   ·   %@ peak bin", *const compactSilent=@"%@   ·   No signal";
NSString *const shortStatus=@"%zu samples   ·   %.3f ms", *const motionStatus=@"%zu resampled   ·   %.2f ms";
NSString *const scaledHz=@"%.3g Hz", *const scaledKHz=@"%.3g kHz";
NSString *const motionScale=@"m/s   ·   %@ limit";
NSString *const velocityPoint=@"%@   ·   %.1f dB rel.   ·   %.2f ms";
NSString *const compactPoint=@"%@   ·   %.1f dBFS   ·   %.3f ms";
NSString *const compactCaption=@"Relative dB   ·   %@ bins";
NSString *const compactHint=@"Scroll to zoom   ·   Drag to pan";
NSString *const compactScale=@"%@ bins", *const relativeDB=@"%.0f dB rel.";
NSString *const compactProbe=@"%@   ·   %.1f dB rel.";
NSString *const elapsedMS=@"Relative time (ms)";
NSString *const modeTitle=@"Approximate natural frequencies";
NSString *const modeCaption=@"%@   ·   No audio or amplitudes";
NSString *const modeDefault=@"Modal estimate", *const modeUnavailable=@"No valid natural frequencies were supplied.";
NSString *const modeNumber=@"Mode %zu", *const modeLimit=@"First %zu modes";
NSColor *forgeColor() {return [NSColor colorWithSRGBRed:0.28 green:0.91 blue:0.84 alpha:1];}
NSColor *referenceColor() {return [NSColor colorWithSRGBRed:1 green:0.74 blue:0.39 alpha:1];}

NSString *frequencyLabel(double hz) {
    return hz>=kilo ? [NSString stringWithFormat:kTick,hz/kilo] : [NSString stringWithFormat:hzTick,hz];
}
NSString *frequencyWithUnits(double hz) {
    return hz>=kilo ? [NSString stringWithFormat:scaledKHz,hz/kilo] : [NSString stringWithFormat:scaledHz,hz];
}

double horizontal(NSPoint p) { return std::clamp((p.x-plotX)/plotWidth,0.,1.); }
double vertical(NSPoint p) { return std::clamp((p.y-plotY)/plotHeight,0.,1.); }
NSRect selectionBox(NSPoint start,NSPoint point) {
    NSPoint end=NSMakePoint(plotX+horizontal(point)*plotWidth,plotY+vertical(point)*plotHeight);
    auto box=NSMakeRect(std::min(start.x,end.x),std::min(start.y,end.y),std::abs(start.x-end.x),std::abs(start.y-end.y));
    // A nearly horizontal or vertical stroke zooms just that axis.
    if (NSWidth(box)<dragThreshold && NSHeight(box)<dragThreshold) return NSZeroRect;
    if (NSWidth(box)<dragThreshold) { box.origin.x=plotX; box.size.width=plotWidth; }
    if (NSHeight(box)<dragThreshold) { box.origin.y=plotY; box.size.height=plotHeight; }
    return box;
}
bool fitsBeside(CGFloat canvasWidth,CGFloat transportWidth) {
    return canvasWidth>=transportWidth+panelWidth+panelGap+2*margin;
}
CGFloat fitScale(CGFloat width,CGFloat height) {
    return std::min({CGFloat(1),width/panelWidth,height/panelHeight});
}
}

// Forge's baked audio encoder emits a canonical little-endian mono PCM16
// header. Refuse other layouts instead of interpreting metadata as samples.
std::vector<float> viewer::audio::decodeWav(NSData *wav) {
    if (wav.length<=header || (wav.length-header)%sizeof(int16_t)) return {};
    const auto *p=static_cast<const uint8_t *>(wav.bytes);
    auto read=[&]<typename T>(size_t at,T &v){std::memcpy(&v,p+at,sizeof(v));};
    uint16_t code,channels,depth;
    uint32_t hz,bytes;
    read(codeOffset,code); read(channelsOffset,channels); read(bitsOffset,depth);
    read(rateOffset,hz); read(sizeOffset,bytes);
    if (std::memcmp(p,riff,std::strlen(riff)) || std::memcmp(p+formatOffset,format,std::strlen(format)) ||
        std::memcmp(p+dataOffset,dataTag,std::strlen(dataTag)) || code!=linearPCM || channels!=mono ||
        hz!=sampleRate || depth!=bits || bytes!=wav.length-header) return {};
    std::vector<float> samples(bytes/sizeof(int16_t));
    for (size_t i=0;i<samples.size();++i) {
        int16_t sample;
        read(header+sizeof(sample)*i,sample);
        samples[i]=sample/pcmScale;
    }
    return samples;
}

@implementation SpectrumView {
    NSRect _panelArea;
    NSPoint _preferredOrigin;
    BOOL _placed;
    std::unique_ptr<Spectrum> _fft;
    std::unique_ptr<Spectrogram> _history;
    std::unique_ptr<SampledSpectrum> _compact;
    std::vector<float> _startup;
    BOOL _motion;
    std::vector<double> _modes;
    NSString *_modeLabel;
    NSString *_unavailableReason;
    double _rangeStart,_rangeEnd;
    Recording _clip;
    AudioNavigation _navigation;
    NSSegmentedControl *_tabs;
    NSBitmapImageRep *_pixels, *_ramp;
    NSButton *_compare, *_report;
    NSPanel *_comparison;
    BOOL _live, _review, _changed, _probing, _canSeek;
    Drag _gesture;
    NSPoint _drag, _probe;
    double _playheadMs, _pendingSeekMs;
}
- (instancetype)initInCanvas:(NSView *)canvas {
    if (!(self=[super initWithFrame:NSMakeRect(margin,margin,panelWidth,panelHeight)])) return nil;
    self.hidden=YES;
    self.wantsLayer=YES;
    self.layer.cornerRadius=corner;
    self.layer.backgroundColor=[NSColor colorWithSRGBRed:0.095 green:0.121 blue:0.16 alpha:0.98].CGColor;
    self.accessibilityLabel=accessibility;
    self.autoresizingMask=NSViewMaxXMargin|NSViewMaxYMargin;
    [canvas addSubview:self];
    _tabs=[NSSegmentedControl segmentedControlWithLabels:@[graph,line]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(refresh:)];
    _tabs.controlSize=NSControlSizeSmall;
    _tabs.frame=NSMakeRect(inset,titleY-buttonGap/2,tabsWidth,buttonHeight);
    _tabs.selectedSegment=static_cast<NSInteger>(Tab::Spectrogram);
    _tabs.toolTip=_tabs.accessibilityLabel=chooseGraph;
    [self addSubview:_tabs];
    auto reset=[NSButton buttonWithTitle:resetLabel target:self action:@selector(resetView:)];
    reset.controlSize=NSControlSizeSmall;
    reset.frame=NSMakeRect(panelWidth-inset-resetWidth,titleY-buttonGap/2,resetWidth,buttonHeight);
    reset.toolTip=resetTip;
    reset.refusesFirstResponder=YES;
    [self addSubview:reset];
    _compare=[NSButton checkboxWithTitle:reference target:self action:@selector(refresh:)];
    _compare.frame=NSMakeRect(NSMinX(reset.frame)-compareWidth-buttonGap,titleY-buttonGap/2,compareWidth,buttonHeight);
    _compare.font=[NSFont systemFontOfSize:summarySize];
    _compare.state=NSControlStateValueOn;
    _compare.toolTip=tooltip;
    [self addSubview:_compare];
    _compare.hidden=YES;
    _report=[NSButton buttonWithTitle:showComparison target:self action:@selector(showReport:)];
    _report.frame=_compare.frame;
    _report.controlSize=NSControlSizeSmall;
    _report.toolTip=comparisonTip;
    _report.refusesFirstResponder=YES;
    [self addSubview:_report];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:plotRect
        options:NSTrackingActiveInKeyWindow|NSTrackingMouseMoved|NSTrackingMouseEnteredAndExited
        owner:self userInfo:nil]];
    auto bitmap=[](NSInteger w,NSInteger h) {
        return [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil pixelsWide:w pixelsHigh:h
            bitsPerSample:bitsPerChannel samplesPerPixel:channels hasAlpha:NO isPlanar:NO
            colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:w*channels bitsPerPixel:bitsPerChannel*channels];
    };
    _pixels=bitmap(columns,rows);
    _ramp=bitmap(paletteSize,1);
    std::memcpy(_ramp.bitmapData,colors.data(),sizeof(colors));
    return self;
}
- (CGFloat)transportXForWidth:(CGFloat)width expanded:(BOOL)expanded {
    const auto canvasWidth=NSWidth(self.superview.bounds);
    const bool beside=expanded && !self.hidden && fitsBeside(canvasWidth,width);
    return std::round((canvasWidth-width+(beside ? panelWidth+panelGap : 0))/2);
}
- (void)placePanelAt:(NSPoint)point {
    const CGFloat maxX=NSMaxX(_panelArea)-NSWidth(self.frame);
    const CGFloat maxY=NSMaxY(_panelArea)-NSHeight(self.frame);
    point.x=std::max(NSMinX(_panelArea),std::min(point.x,maxX));
    point.y=std::max(NSMinY(_panelArea),std::min(point.y,maxY));
    // Constrain manual dragging to the same space as initial placement.
    const auto below=NSHeight(self.superview.bounds)-statsBottom-NSHeight(self.frame);
    if (point.x<statsRight && point.y>below) {
        if (maxX<statsRight || (below>=NSMinY(_panelArea) && point.y-below<=statsRight-point.x))
            point.y=std::max(below,NSMinY(_panelArea));
        else point.x=statsRight;
    }
    [self setFrameOrigin:point];
}
- (void)positionAboveTransport:(NSRect)transport expanded:(BOOL)expanded {
    if (self.hidden) return;
    const auto size=self.superview.bounds.size;
    const bool beside=expanded && fitsBeside(size.width,NSWidth(transport));
    const auto bottom=beside ? NSMinY(transport) : NSMaxY(transport)+panelGap;
    const auto right=beside ? NSMinX(transport)-panelGap : size.width-margin;
    _panelArea=NSMakeRect(margin,bottom,right-margin,size.height-toolbarBottom-bottom);
    // Keep the full chart, axes and mouse coordinates in panel units. Only
    // shrink when neither the space below the stats nor to its right fits.
    const auto scale=std::max(fitScale(NSWidth(_panelArea),size.height-statsBottom-bottom),
                              fitScale(right-statsRight,NSHeight(_panelArea)));
    if (scale<=0) return;
    [self setFrameSize:NSMakeSize(std::floor(panelWidth*scale),std::floor(panelHeight*scale))];
    [self setBoundsSize:NSMakeSize(panelWidth,panelHeight)];
    const auto x=beside ? right-NSWidth(self.frame) : margin;
    [self placePanelAt:_placed ? _preferredOrigin : NSMakePoint(x,bottom)];
}
- (void)showReport:(id)sender {
    if (!_comparison) {
        auto url=[NSBundle.mainBundle URLForResource:reportName withExtension:png];
        auto image=url ? [[NSImage alloc] initWithContentsOfURL:url] : nil;
        if (!image) { NSBeep(); return; }
        auto screen=(self.window.screen ?: NSScreen.mainScreen).visibleFrame;
        CGFloat scale=panelScreenFraction*std::min(NSWidth(screen)/image.size.width,NSHeight(screen)/image.size.height);
        auto rect=NSMakeRect(0,0,image.size.width*scale,image.size.height*scale);
        _comparison=[[NSPanel alloc] initWithContentRect:rect
            styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable
            backing:NSBackingStoreBuffered defer:NO];
        _comparison.title=comparisonTitle;
        _comparison.releasedWhenClosed=NO;
        _comparison.contentAspectRatio=image.size;
        auto view=[[NSImageView alloc] initWithFrame:rect];
        view.image=image;
        view.imageScaling=NSImageScaleProportionallyUpOrDown;
        _comparison.contentView=view;
        [_comparison center];
    }
    [_comparison makeKeyAndOrderFront:nil];
}
- (BOOL)isSpectrogram {
    return _modes.empty() && _tabs.selectedSegment==static_cast<NSInteger>(Tab::Spectrogram);
}
- (void)cancelSeek {
    _canSeek=NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(commitSeek:) object:nil];
}
- (void)commitSeek:(id)sender {
    if (!_live && !self.hidden && [self isSpectrogram] && self.seek) self.seek(_pendingSeekMs);
}
- (void)resetView:(id)sender {
    [self cancelSeek];
    _gesture=Drag::Idle;
    _navigation.reset();
    _changed=self.needsDisplay=YES;
}
- (void)resetCursorRects {
    [super resetCursorRects];
    [self addCursorRect:plotRect cursor:NSCursor.crosshairCursor];
}
- (void)mouseMoved:(NSEvent *)event {
    _probe=[self convertPoint:event.locationInWindow fromView:nil];
    _probing=NSPointInRect(_probe,plotRect);
    self.needsDisplay=YES;
}
- (void)mouseEntered:(NSEvent *)event { [self mouseMoved:event]; }
- (void)mouseExited:(NSEvent *)event { _probing=NO; self.needsDisplay=YES; }
- (void)zoom:(double)factor forEvent:(NSEvent *)event {
    [self mouseMoved:event];
    const bool waterfall=[self isSpectrogram];
    const bool timeAxis=waterfall && ((event.modifierFlags & NSEventModifierFlagOption) || _probe.y<plotY);
    const auto x=_modes.empty() ? horizontal(_probe) : (_probe.x-modeX)/modeWidth;
    _navigation.zoom(waterfall && !timeAxis ? vertical(_probe) : x,factor,timeAxis);
    _changed=self.needsDisplay=YES;
}
- (void)magnifyWithEvent:(NSEvent *)event {
    if ([self isSpectrogram]) {
        [self mouseMoved:event];
        if (_probing) {
            _navigation.zoom(horizontal(_probe),1+event.magnification,true);
            _navigation.zoom(vertical(_probe),1+event.magnification,false);
            _changed=self.needsDisplay=YES;
            return;
        }
    }
    [self zoom:1+event.magnification forEvent:event];
}
- (void)scrollWheel:(NSEvent *)event {
    const double dx=event.scrollingDeltaX, dy=event.scrollingDeltaY;
    if (std::abs(dx)>std::abs(dy)) {
        [self mouseMoved:event];
        _navigation.pan(dx*(event.hasPreciseScrollingDeltas ? 1 : wheelPan)/(_modes.empty() ? plotWidth : modeWidth),0,[self isSpectrogram]);
        _changed=self.needsDisplay=YES;
    } else {
        [self zoom:std::exp(dy*(event.hasPreciseScrollingDeltas ? trackpadZoom : wheelZoom)) forEvent:event];
    }
}
- (void)mouseDown:(NSEvent *)event {
    [self cancelSeek];
    [self mouseMoved:event];
    _drag=_probe;
    if (!_probing) { _gesture=Drag::Move; return; }
    if (event.clickCount==resetClicks) { [self resetView:nil]; return; }
    _gesture=[self isSpectrogram] && !(event.modifierFlags & NSEventModifierFlagShift) ? Drag::Select : Drag::Pan;
    _canSeek=_gesture==Drag::Select && (_clip || _motion) && self.seek && event.clickCount==seekClicks;
}
- (void)mouseUp:(NSEvent *)event {
    const auto gesture=_gesture;
    _gesture=Drag::Idle;
    [self mouseMoved:event];
    if (gesture!=Drag::Select) return;
    const auto box=selectionBox(_drag,_probe);
    if (!NSIsEmptyRect(box)) {
        [self cancelSeek];
        _navigation.select((NSMinX(box)-plotX)/plotWidth,(NSMinY(box)-plotY)/plotHeight,
                           (NSMaxX(box)-plotX)/plotWidth,(NSMaxY(box)-plotY)/plotHeight);
        _changed=self.needsDisplay=YES;
        return;
    }
    if (_canSeek && _probing && std::hypot(_probe.x-_drag.x,_probe.y-_drag.y)<dragThreshold) {
        // Wait out a possible double-click reset without interrupting playback.
        const auto at=_navigation.time.at(horizontal(_probe));
        _pendingSeekMs=_motion ? std::lerp(_rangeStart,_rangeEnd,at) : _clip->timeAt(at*_clip->pcm.size());
        [self performSelector:@selector(commitSeek:) withObject:nil afterDelay:NSEvent.doubleClickInterval];
    }
    _canSeek=NO;
}
- (void)mouseDragged:(NSEvent *)event {
    if (_gesture==Drag::Select) {
        [self mouseMoved:event];
        if (!NSIsEmptyRect(selectionBox(_drag,_probe))) _canSeek=NO;
        return;
    }
    if (_gesture==Drag::Pan) {
        [self mouseMoved:event];
        _navigation.pan((_probe.x-_drag.x)/(_modes.empty() ? plotWidth : modeWidth),(_probe.y-_drag.y)/plotHeight,[self isSpectrogram]);
        _drag=_probe;
        _changed=self.needsDisplay=YES;
        return;
    }
    if (_gesture!=Drag::Move) return;
    NSPoint p=[self.superview convertPoint:event.locationInWindow fromView:nil];
    [self placePanelAt:NSMakePoint(p.x-_drag.x*NSWidth(self.frame)/panelWidth,
                                    p.y-_drag.y*NSHeight(self.frame)/panelHeight)];
    _preferredOrigin=self.frame.origin;
    _placed=YES;
    if (_moved) _moved();
}
- (void)refresh:(id)sender {
    [self cancelSeek];
    self.accessibilityHelp=[self isSpectrogram] ? zoomHelp : navigationHint;
    _tabs.hidden=!_modes.empty() || _unavailableReason!=nil;
    const BOOL referenceEnabled=!_sourceLabel.length && !_motion && !_tabs.hidden &&
        _startup.empty() && (!_clip || _clip->pcm.size()>compactLimit);
    _compare.hidden=!referenceEnabled || [self isSpectrogram];
    _report.hidden=!referenceEnabled || ![self isSpectrogram];
    _changed=self.needsDisplay=YES;
}
- (BOOL)compact { return _compact && _compact->ready(); }
- (double)peakHz { return [self compact] ? _compact->peakHz : _fft ? _fft->peakHz : 0; }
- (void)resetLive:(BOOL)live {
    [self cancelSeek];
    if (live!=_live) _navigation.time={};
    _live=live;
    _motion=NO;
    if (!_modes.empty()) _navigation.reset();
    _modes.clear();
    _modeLabel=nil;
    _unavailableReason=nil;
    _startup.clear();
    if (_compact) _compact->reset();
    _review=NO;
    if (_fft) _fft->reset();
    if (_history) _history->reset();
    _clip.reset();
    _playheadMs=0;
    self.accessibilityLabel=accessibility;
    [self refresh:nil];
}
- (void)prepareAnalysis {
    if (!_fft) _fft=std::make_unique<Spectrum>();
    if (!_history) _history=std::make_unique<Spectrogram>();
}
- (void)showUnavailable:(NSString *)reason {
    [self resetLive:NO];
    _unavailableReason=[reason copy] ?: noRecording;
    self.accessibilityLabel=_unavailableReason;
    [self refresh:nil];
}
- (void)showModes:(NSArray<NSNumber *> *)frequenciesHz label:(NSString *)label {
    const BOOL sameStudy=!_modes.empty() && [_modeLabel isEqualToString:label];
    const auto navigation=_navigation;
    [self resetLive:NO];
    for (NSNumber *value in frequenciesHz) {
        if (![value isKindOfClass:NSNumber.class]) continue;
        const double hz=value.doubleValue;
        if (hz>tickTolerance*kilo && hz<std::numeric_limits<float>::max()) _modes.push_back(hz);
    }
    if (_modes.empty()) {
        [self showUnavailable:modeUnavailable];
        return;
    }
    std::sort(_modes.begin(),_modes.end());
    _modeLabel=label.length ? [label copy] : modeDefault;
    _navigation=sameStudy ? navigation : AudioNavigation{};
    self.accessibilityLabel=modeTitle;
    [self refresh:nil];
}
- (void)showVelocity:(std::span<const double>)timesMs values:(std::span<const double>)velocities {
    auto series=sampleVelocity(timesMs,velocities);
    if (series.values.empty()) {
        [self showUnavailable:collectMotion];
        return;
    }
    if (!_motion) {
        [self resetLive:NO];
        _motion=YES;
        self.accessibilityLabel=motionAccessibility;
        [self refresh:nil];
    }
    _rangeStart=timesMs.front();
    _rangeEnd=timesMs.back();
    _playheadMs=std::clamp(_playheadMs,_rangeStart,_rangeEnd);
    if (!_compact) _compact=std::make_unique<SampledSpectrum>();
    _compact->compute(series.values,series.hz,true);
    // Preserve a pending click-to-seek while new samples arrive.
    _changed=self.needsDisplay=YES;
}
- (void)appendPCM:(std::span<const float>)samples {
    if (!_live || samples.empty()) return;
    if ((!_fft || !_fft->count) && _startup.size()+samples.size()<=compactLimit) {
        _startup.insert(_startup.end(),samples.begin(),samples.end());
        if (!_compact) _compact=std::make_unique<SampledSpectrum>();
        _compact->compute(_startup);
        [self refresh:nil];
        return;
    }
    [self prepareAnalysis];
    if (!_startup.empty()) {
        _fft->push(_startup);
        _history->push(_startup);
        _startup.clear();
        _compact->reset();
        [self refresh:nil];
    }
    const bool peakChanged=_fft->push(samples);
    if (!peakChanged && _fft->count<updateSamples) _fft->analyse();
    if (_history->push(samples)) _changed=YES;
    if (peakChanged || (_changed && _compare.hidden)) self.needsDisplay=YES;
}
- (void)showRecording:(Recording)recording history:(BOOL)history {
    [self resetLive:NO];
    _review=history;
    if (!recording) return;
    _clip=std::move(recording);
    _playheadMs=_clip->intervals.front().start;
    if (_clip->pcm.size()<=compactLimit) {
        if (!_compact) _compact=std::make_unique<SampledSpectrum>();
        _compact->compute(_clip->pcm);
        [self refresh:nil];
        return;
    }
    [self prepareAnalysis];
    _history->bake(_clip->pcm);
    _fft->inspect(_clip->pcm,0);
}
- (void)seekToMs:(double)ms {
    if (!std::isfinite(ms)) return;
    if (_motion || (_clip && _clip->pcm.size()<=compactLimit)) {
        _playheadMs=ms;
        self.needsDisplay=YES;
        return;
    }
    if (!_clip) return;
    const auto centre=std::lround(_clip->frameAt(ms));
    if (centre<0) _fft->reset();
    else if (centre!=std::lround(_clip->frameAt(_playheadMs))) _fft->inspect(_clip->pcm,centre);
    _playheadMs=ms;
    self.needsDisplay=YES;
}
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    auto axis=_navigation.frequency;
    const BOOL shortSeries=[self compact];
    if (shortSeries) {
        axis.minimum=_compact->resolution([self isSpectrogram]);
        axis.maximum=_compact->maxHz();
    }
    const bool compare=!_compare.hidden && _compare.state==NSControlStateValueOn;
    auto ink=NSColor.whiteColor, muted=[ink colorWithAlphaComponent:0.68];
    auto text=[](NSString *s,CGFloat x,CGFloat y,CGFloat size,NSColor *color,CGFloat anchor=0,CGFloat limit=panelWidth) {
        auto font=[NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightMedium];
        NSDictionary *style=@{NSFontAttributeName:font,NSForegroundColorAttributeName:color};
        const auto extent=[s sizeWithAttributes:style];
        if (extent.width>limit) {
            auto paragraph=[NSMutableParagraphStyle new];
            paragraph.lineBreakMode=NSLineBreakByTruncatingMiddle;
            [s drawInRect:NSMakeRect(x-anchor*limit,y,limit,extent.height)
                withAttributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:color,
                                 NSParagraphStyleAttributeName:paragraph}];
        } else [s drawAtPoint:NSMakePoint(x-anchor*extent.width,y) withAttributes:style];
    };
    if (_unavailableReason || (!shortSeries && (!_startup.empty() || (_clip && _clip->pcm.size()<minAnalysisFrames)))) {
        NSString *reason=_unavailableReason ?: collectAudio;
        text(noSignalTitle,panelWidth/2,messageTop,summarySize,ink,0.5);
        text(reason,panelWidth/2,messageDetail,summarySize,muted,0.5);
        return;
    }
    if (!_modes.empty()) {
        // A mode supplies a frequency but no response amplitude. Give
        // every mode its own row to keep even coincident modes readable.
        const auto count=std::min(_modes.size(),maxModes);
        axis.minimum=_modes.front()/modeMargin;
        axis.maximum=_modes[count-1]*modeMargin;
        text(modeTitle,inset,titleY,modeTitleSize,ink);
        text([NSString stringWithFormat:modeCaption,_modeLabel],inset,summaryY,summarySize,muted,0,panelWidth-2*inset);
        const auto step=std::min(modeRowHeight,plotHeight/count);
        const auto centre=NSMidY(plotRect);
        auto grid=[NSBezierPath bezierPath], marks=[NSBezierPath bezierPath];
        for (double hz:axis.ticks(shortTickGap/modeWidth)) {
            const auto x=modeX+axis.coordinate(hz)*modeWidth;
            [grid moveToPoint:NSMakePoint(x,plotY)];
            [grid lineToPoint:NSMakePoint(x,plotY+plotHeight)];
            text(frequencyLabel(hz),x,tickY,small,muted,0.5);
        }
        for (size_t i=0;i<count;++i) {
            const auto y=centre+step*((count-1)*0.5-i);
            text([NSString stringWithFormat:modeNumber,i+1],inset,y-summarySize/2,summarySize,ink);
            text(frequencyWithUnits(_modes[i]),modeLabelRight,y-summarySize/2,summarySize,forgeColor(),1);
            [grid moveToPoint:NSMakePoint(modeX,y)];
            [grid lineToPoint:NSMakePoint(modeX+modeWidth,y)];
            const auto position=axis.coordinate(_modes[i]);
            if (position<0 || position>1) continue;
            const auto x=modeX+position*modeWidth;
            [marks moveToPoint:NSMakePoint(x,y-modeTickHeight)];
            [marks lineToPoint:NSMakePoint(x,y+modeTickHeight)];
        }
        [[ink colorWithAlphaComponent:0.25] setStroke];
        grid.lineWidth=gridWeight;
        [grid stroke];
        [forgeColor() setStroke];
        marks.lineWidth=modeMarkerWidth;
        [marks stroke];
        if (_modes.size()>count) text([NSString stringWithFormat:modeLimit,count],inset,captionY,small,muted);
        text(navigationHint,panelWidth/2,captionY,small,muted,0.5);
        text(units,panelWidth-inset,captionY,small,muted,1);
        return;
    }
    NSString *status=_live ? waiting : _review ? noRecording : unavailable;
    NSString *source=_sourceLabel.length ? _sourceLabel : _motion ? velocityTitle : _live ? liveTitle : _review ? historyTitle : bakedTitle;
    if (shortSeries) {
        status=self.peakHz ? [NSString stringWithFormat:compactPeak,source,frequencyWithUnits(self.peakHz)]
                          : [NSString stringWithFormat:compactSilent,source];
        const auto span=_motion ? _rangeEnd-_rangeStart : _compact->frames()*windowMS;
        text([NSString stringWithFormat:_motion ? motionStatus : shortStatus,_compact->frames(),span],
             sampleCentre,titleY,small,muted,0.5);
    } else if (_fft && _fft->count) status=self.peakHz ?
        [NSString stringWithFormat:peakFormat,source,self.peakHz] : (_sourceLabel.length ? source : silent);
    if ([self isSpectrogram]) {
        const auto &time=_navigation.time;
        const double low=_motion ? floorDB : quietDB, high=_motion ? 0 : loudDB;
        auto instantAt=[&](double fraction) {
            const auto t=time.at(fraction);
            if (_motion) return std::lerp(_rangeStart,_rangeEnd,t);
            if (_clip) return _clip->timeAt(t*_clip->pcm.size());
            return (t-1)*(shortSeries ? _compact->frames()*windowMS : historySeconds);
        };
        auto columnAt=[&](double u) { return size_t(std::lround(time.at(u)*(columns-1))); };
        if (_changed) {
            auto *pixels=_pixels.bitmapData;
            std::array<size_t,columns> source;
            for (size_t i=0;i<columns;++i) source[i]=columnAt((i+0.5)/columns);
            for (size_t j=0;j<rows;++j) {
                const auto y=rows-1-j;
                const FrequencyRow row(axis,y);
                const auto &bins=shortSeries ? _compact->row(axis,y) : row.bins;
                for (size_t i=0;i<columns;++i) {
                    const float db=shortSeries ? _compact->at(source[i],bins) : _history ? _history->at(source[i],row) : quietDB;
                    const auto level=std::clamp((db-low)/(high-low),0.,1.);
                    const auto &rgb=colors[std::lround(level*(paletteSize-1))];
                    std::memcpy(pixels,rgb.data(),channels);
                    pixels+=channels;
                }
            }
            _changed=NO;
        }
        [_pixels drawInRect:plotRect];
        [_ramp drawInRect:NSMakeRect(rampX,summaryY+buttonGap/2,rampWidth,rampHeight)];
        text([NSString stringWithFormat:dbFloor,low],rampX-buttonGap,summaryY,small,muted,1);
        text([NSString stringWithFormat:_motion ? relativeDB : dbLabel,high],rampX+rampWidth+buttonGap,summaryY,small,muted);
        auto grid=[NSBezierPath bezierPath];
        for (double hz:axis.ticks(verticalSpacing/plotHeight)) {
            const CGFloat y=plotY+plotHeight*axis.coordinate(hz);
            [grid moveToPoint:NSMakePoint(plotX,y)];
            [grid lineToPoint:NSMakePoint(plotX+plotWidth,y)];
            text(frequencyLabel(hz),plotX-buttonGap,y-small/2,small,muted,1);
        }
        for (size_t i=0;i<=timeDivisions;++i) {
            const double fraction=double(i)/timeDivisions;
            const CGFloat x=plotX+plotWidth*fraction;
            [grid moveToPoint:NSMakePoint(x,plotY)];
            [grid lineToPoint:NSMakePoint(x,plotY+plotHeight)];
            NSString *tick;
            const auto span=instantAt(1)-instantAt(0);
            NSString *pattern=_live && !shortSeries ? (span<fineWindowSeconds ? fineTick : timeTick)
                                                     : span<fineWindowMs ? fineTick : msTick;
            tick=[NSString stringWithFormat:pattern,instantAt(fraction)];
            text(tick,x,tickY,small,muted,0.5);
        }
        [[ink colorWithAlphaComponent:0.25] setStroke];
        grid.lineWidth=gridWeight;
        [grid stroke];
        const double playhead=_motion ? time.position((_playheadMs-_rangeStart)/(_rangeEnd-_rangeStart)) :
            _clip ? time.position(_clip->frameAt(_playheadMs)/_clip->pcm.size()) : -1;
        if (!_live && playhead>=0 && playhead<=1) {
            [forgeColor() setStroke];
            const CGFloat x=plotX+plotWidth*playhead;
            [NSBezierPath strokeLineFromPoint:NSMakePoint(x,plotY) toPoint:NSMakePoint(x,plotY+plotHeight)];
        }
        const NSRect box=_gesture==Drag::Select ? selectionBox(_drag,_probe) : NSZeroRect;
        if (!NSIsEmptyRect(box)) {
            [[forgeColor() colorWithAlphaComponent:selectionOpacity] setFill];
            NSRectFillUsingOperation(box,NSCompositingOperationSourceOver);
            [forgeColor() setStroke];
            auto border=[NSBezierPath bezierPathWithRect:box];
            border.lineWidth=selectionStroke;
            [border stroke];
        } else if (_probing && (shortSeries || (_history && _history->size()))) {
            [muted setStroke];
            const double u=horizontal(_probe), v=vertical(_probe);
            const size_t column=columnAt(u);
            const auto y=std::min<size_t>(v*rows,rows-1);
            const double instant=instantAt(u);
            [NSBezierPath strokeLineFromPoint:NSMakePoint(_probe.x,plotY) toPoint:NSMakePoint(_probe.x,plotY+plotHeight)];
            [NSBezierPath strokeLineFromPoint:NSMakePoint(plotX,_probe.y) toPoint:NSMakePoint(plotX+plotWidth,_probe.y)];
            if (shortSeries)
                status=[NSString stringWithFormat:_motion ? velocityPoint : compactPoint,frequencyWithUnits(axis.hz(v)),
                         _compact->at(column,_compact->row(axis,y)),instant];
            else if (column>=columns-_history->size())
                status=[NSString stringWithFormat:_live ? probeFormat : clipProbe,axis.hz(v),_history->at(column,FrequencyRow(axis,y)),instant];
        }
        text(status,inset,summaryY,summarySize,forgeColor(),0,compactSummaryRight-inset);
        text(shortSeries ? [NSString stringWithFormat:compactScale,frequencyWithUnits(axis.minimum)] : units,inset,captionY,small,muted);
        text(!_live && self.seek ? bakedHint : spectrogramHint,panelWidth/2,captionY,small,muted,0.5);
        text(_live ? (shortSeries ? elapsedMS : relativeTime) : _listenerTime ? soundTime : clipTime,panelWidth-inset,captionY,small,muted,1);
        return;
    }
    text(_motion ? [NSString stringWithFormat:motionScale,frequencyWithUnits(axis.maximum)] : shortSeries ? compactHint : navigationHint,
         hintX,captionY,small,muted,0.5);
    text(shortSeries ? [NSString stringWithFormat:compactCaption,frequencyWithUnits(axis.minimum)] :
        [NSString stringWithFormat:caption,(_fft ? _fft->count : 0)*windowMS],inset,captionY,small,muted);
    text(units,panelWidth-inset,captionY,small,muted,1);
    auto grid=[NSBezierPath bezierPath];
    auto y=[](double db){return plotY+plotHeight*(1-db/floorDB);};
    for (int db=0;db>=floorDB;db-=gridDB) {
        [grid moveToPoint:NSMakePoint(plotX,y(db))];
        [grid lineToPoint:NSMakePoint(plotX+plotWidth,y(db))];
        text([NSString stringWithFormat:intTick,db],plotX-buttonGap,y(db)-small/2,small,muted,1);
    }
    for (double hz:axis.ticks((shortSeries ? shortTickGap : horizontalSpacing)/plotWidth)) {
        CGFloat x=plotX+axis.coordinate(hz)*plotWidth;
        [grid moveToPoint:NSMakePoint(x,plotY)];
        [grid lineToPoint:NSMakePoint(x,plotY+plotHeight)];
        text(frequencyLabel(hz),x,tickY,small,muted,0.5);
    }
    [[ink colorWithAlphaComponent:0.23] setStroke];
    grid.lineWidth=gridWeight;
    [grid stroke];
    const auto u=horizontal(_probe);
    if (_probing) {
        [ink setStroke];
        [NSBezierPath strokeLineFromPoint:NSMakePoint(_probe.x,plotY) toPoint:NSMakePoint(_probe.x,plotY+plotHeight)];
    }
    auto plot=[&](const Trace &trace,NSColor *color,CGFloat weight) {
        auto path=[NSBezierPath bezierPath];
        for (size_t i=0;i<columns;++i) {
            auto p=NSMakePoint(plotX+plotWidth*(i+0.5)/columns,y(trace[i]));
            if (!i) [path moveToPoint:p]; else [path lineToPoint:p];
        }
        [color setStroke];
        path.lineWidth=weight;
        path.lineJoinStyle=NSLineJoinStyleRound;
        [path stroke];
        const double db=trace[std::min<size_t>(u*columns,columns-1)];
        if (_probing) {
            [color setFill];
            const auto dot=NSMakeRect(_probe.x-markerRadius,y(db)-markerRadius,2*markerRadius,2*markerRadius);
            [[NSBezierPath bezierPathWithOvalInRect:dot] fill];
        }
        return db;
    };
    if (compare) {
        static const double scale=(mower::db.size()-1)/std::log1p(mower::maxHz/mower::pivotHz);
        const auto trace=projectTrace(mower::db,axis,[](double hz){return scale*std::log1p(hz/mower::pivotHz);});
        const double db=plot(trace,referenceColor(),1);
        auto label=_probing ? [NSString stringWithFormat:mowerProbe,db] : [NSString stringWithFormat:compareFormat,mower::peakHz];
        text(label,panelWidth-inset,summaryY,summarySize,referenceColor(),1);
    }
    if (self.peakHz) {
        const double db=plot(shortSeries ? _compact->trace(axis) : _fft->trace(axis),forgeColor(),traceWidth);
        if (_probing) status=shortSeries ? [NSString stringWithFormat:compactProbe,frequencyWithUnits(axis.hz(u)),db]
                                        : [NSString stringWithFormat:traceProbe,axis.hz(u),db];
    }
    if (_clip) status=[NSString stringWithFormat:bakedStatus,status,_playheadMs];
    text(status,inset,summaryY,summarySize,forgeColor(),0,(compare ? compactSummaryRight : panelWidth-inset)-inset);
}
@end
