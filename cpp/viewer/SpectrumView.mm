#import "SpectrumView.h"
#include "Spectrogram.hpp"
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
constexpr double trackpadZoom=0.009, wheelZoom=0.16, wheelPan=22;
constexpr NSInteger seekClicks=1, resetClicks=2;
constexpr CGFloat dragThreshold=3;
const NSRect plotRect=NSMakeRect(plotX,plotY,plotWidth,plotHeight);
enum class Tab : NSInteger { Spectrogram, Spectrum };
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
NSString *const fineTick=@"%.3f", *const historyTitle=@"History", *const noRecording=@"No audio in this interval";
constexpr double fineWindowMs=10;
NSString *const clipProbe=@"%.1f Hz   ·   %.1f dBFS   ·   %.2f ms";
NSString *const probeFormat=@"%.1f Hz   ·   %.1f dBFS   ·   %.3f s";
NSString *const traceProbe=@"%.1f Hz   ·   %.1f dB/Hz", *const mowerProbe=@"Mower   %.1f dB/Hz";
NSString *const navigationHint=@"Scroll or pinch to zoom   ·   Drag to pan";
NSString *const spectrogramHint=@"Scroll to zoom   ·   ⌥ scroll for time   ·   Drag to pan";
NSString *const bakedHint=@"Click to seek   ·   Drag to pan   ·   Scroll to zoom (⌥ time)";
NSString *const resetLabel=@"Reset view", *const resetTip=@"Reset both axes, or double-click the plot";
NSString *const tooltip=@"Compare with the whole mower at roughly 2,880 rpm. Leena Ahonen / Work With Sounds, Werstas · CC BY 4.0";
NSString *const waiting=@"Press Play to analyse live audio", *const silent=@"No signal", *const unavailable=@"Unsupported audio format";
NSString *const liveTitle=@"Live", *const bakedTitle=@"Baked";
NSString *const peakFormat=@"%@    %.0f Hz peak", *const compareFormat=@"Mower    %d Hz peak";
NSString *const bakedStatus=@"%@   ·   %.1f ms";
NSString *const caption=@"Relative dB/Hz   ·   %.0f ms";
NSString *const units=@"Frequency (Hz)", *const intTick=@"%d", *const kTick=@"%gk", *const hzTick=@"%g";
NSString *const accessibility=@"Simulation audio analysis";
NSColor *forgeColor() {return [NSColor colorWithSRGBRed:0.28 green:0.91 blue:0.84 alpha:1];}
NSColor *referenceColor() {return [NSColor colorWithSRGBRed:1 green:0.74 blue:0.39 alpha:1];}

NSString *frequencyLabel(double hz) {
    return hz>=kilo ? [NSString stringWithFormat:kTick,hz/kilo] : [NSString stringWithFormat:hzTick,hz];
}

double horizontal(NSPoint p) { return std::clamp((p.x-plotX)/plotWidth,0.,1.); }
double vertical(NSPoint p) { return std::clamp((p.y-plotY)/plotHeight,0.,1.); }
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
    Recording _clip;
    AudioNavigation _navigation;
    NSSegmentedControl *_tabs;
    NSBitmapImageRep *_pixels, *_ramp;
    NSButton *_compare, *_report;
    NSPanel *_comparison;
    BOOL _live, _review, _changed, _probing, _panning, _canSeek;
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
    return _tabs.selectedSegment==static_cast<NSInteger>(Tab::Spectrogram);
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
    _navigation.zoom(waterfall && !timeAxis ? vertical(_probe) : horizontal(_probe),factor,timeAxis);
    _changed=self.needsDisplay=YES;
}
- (void)magnifyWithEvent:(NSEvent *)event {
    [self zoom:1+event.magnification forEvent:event];
}
- (void)scrollWheel:(NSEvent *)event {
    const double dx=event.scrollingDeltaX, dy=event.scrollingDeltaY;
    if (std::abs(dx)>std::abs(dy)) {
        [self mouseMoved:event];
        _navigation.pan(dx*(event.hasPreciseScrollingDeltas ? 1 : wheelPan)/plotWidth,0,[self isSpectrogram]);
        _changed=self.needsDisplay=YES;
    } else {
        [self zoom:std::exp(dy*(event.hasPreciseScrollingDeltas ? trackpadZoom : wheelZoom)) forEvent:event];
    }
}
- (void)mouseDown:(NSEvent *)event {
    [self cancelSeek];
    [self mouseMoved:event];
    _drag=_probe;
    _panning=_probing;
    _canSeek=_panning && _clip && [self isSpectrogram] && event.clickCount==seekClicks;
    if (_panning && event.clickCount==resetClicks) [self resetView:nil];
}
- (void)mouseUp:(NSEvent *)event {
    _panning=NO;
    [self mouseMoved:event];
    if (_canSeek && _probing && std::hypot(_probe.x-_drag.x,_probe.y-_drag.y)<dragThreshold) {
        // Wait out a possible double-click reset without interrupting playback.
        _pendingSeekMs=_clip->timeAt(_navigation.time.at(horizontal(_probe))*_clip->pcm.size());
        [self performSelector:@selector(commitSeek:) withObject:nil afterDelay:NSEvent.doubleClickInterval];
    }
    _canSeek=NO;
}
- (void)mouseDragged:(NSEvent *)event {
    if (_panning) {
        [self mouseMoved:event];
        if (_canSeek && std::hypot(_probe.x-_drag.x,_probe.y-_drag.y)<dragThreshold) return;
        _canSeek=NO;
        _navigation.pan((_probe.x-_drag.x)/plotWidth,(_probe.y-_drag.y)/plotHeight,[self isSpectrogram]);
        _drag=_probe;
        _changed=self.needsDisplay=YES;
        return;
    }
    NSPoint p=[self.superview convertPoint:event.locationInWindow fromView:nil];
    [self placePanelAt:NSMakePoint(p.x-_drag.x*NSWidth(self.frame)/panelWidth,
                                    p.y-_drag.y*NSHeight(self.frame)/panelHeight)];
    _preferredOrigin=self.frame.origin;
    _placed=YES;
}
- (void)refresh:(id)sender {
    [self cancelSeek];
    _compare.hidden=_sourceLabel.length || [self isSpectrogram];
    _report.hidden=_sourceLabel.length || ![self isSpectrogram];
    _changed=self.needsDisplay=YES;
}
- (double)peakHz { return _fft ? _fft->peakHz : 0; }
- (void)resetLive:(BOOL)live {
    [self cancelSeek];
    if (live!=_live) _navigation.time={};
    _live=live;
    _review=NO;
    if (_fft) _fft->reset();
    if (_history) _history->reset();
    _clip.reset();
    _playheadMs=0;
    [self refresh:nil];
}
- (void)prepareAnalysis {
    if (!_fft) _fft=std::make_unique<Spectrum>();
    if (!_history) _history=std::make_unique<Spectrogram>();
}
- (void)appendPCM:(std::span<const float>)samples {
    if (!_live || samples.empty()) return;
    [self prepareAnalysis];
    const bool peakChanged=_fft->push(samples);
    if (_history->push(samples)) _changed=YES;
    if (peakChanged || (_changed && _compare.hidden)) self.needsDisplay=YES;
}
- (void)showRecording:(Recording)recording history:(BOOL)history {
    [self resetLive:NO];
    _review=history;
    if (!recording) return;
    [self prepareAnalysis];
    _clip=std::move(recording);
    _history->bake(_clip->pcm);
    _playheadMs=_clip->intervals.front().start;
    _fft->inspect(_clip->pcm,0);
}
- (void)seekToMs:(double)ms {
    if (!_clip || !std::isfinite(ms)) return;
    const auto centre=std::lround(_clip->frameAt(ms));
    if (centre<0) _fft->reset();
    else if (centre!=std::lround(_clip->frameAt(_playheadMs))) _fft->inspect(_clip->pcm,centre);
    _playheadMs=ms;
    self.needsDisplay=YES;
}
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    const auto &axis=_navigation.frequency;
    const bool compare=!_compare.hidden && _compare.state==NSControlStateValueOn;
    auto ink=NSColor.whiteColor, muted=[ink colorWithAlphaComponent:0.68];
    auto text=[](NSString *s,CGFloat x,CGFloat y,CGFloat size,NSColor *color,CGFloat anchor=0) {
        auto font=[NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightMedium];
        NSDictionary *style=@{NSFontAttributeName:font,NSForegroundColorAttributeName:color};
        [s drawAtPoint:NSMakePoint(x-anchor*[s sizeWithAttributes:style].width,y) withAttributes:style];
    };
    NSString *status=_live ? waiting : _review ? noRecording : unavailable;
    NSString *source=_sourceLabel.length ? _sourceLabel : _live ? liveTitle : _review ? historyTitle : bakedTitle;
    if (_fft && _fft->count) status=self.peakHz ?
        [NSString stringWithFormat:peakFormat,source,self.peakHz] : (_sourceLabel.length ? source : silent);
    if ([self isSpectrogram]) {
        const auto &time=_navigation.time;
        auto columnAt=[&](double u) { return size_t(std::lround(time.at(u)*(columns-1))); };
        if (_changed) {
            auto *pixels=_pixels.bitmapData;
            std::array<size_t,columns> source;
            for (size_t i=0;i<columns;++i) source[i]=columnAt((i+0.5)/columns);
            for (size_t j=0;j<rows;++j) {
                const FrequencyRow row(axis,rows-1-j);
                for (size_t i=0;i<columns;++i) {
                    const float db=_history ? _history->at(source[i],row) : quietDB;
                    const auto level=std::clamp((db-quietDB)/(loudDB-quietDB),0.f,1.f);
                    const auto &rgb=colors[std::lround(level*(paletteSize-1))];
                    std::memcpy(pixels,rgb.data(),channels);
                    pixels+=channels;
                }
            }
            _changed=NO;
        }
        [_pixels drawInRect:plotRect];
        [_ramp drawInRect:NSMakeRect(rampX,summaryY+buttonGap/2,rampWidth,rampHeight)];
        text([NSString stringWithFormat:dbFloor,quietDB],rampX-buttonGap,summaryY,small,muted,1);
        text([NSString stringWithFormat:dbLabel,loudDB],rampX+rampWidth+buttonGap,summaryY,small,muted);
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
            if (_clip) {
                const auto span=(_clip->endMs()-_clip->intervals.front().start)*time.span;
                tick=[NSString stringWithFormat:span<fineWindowMs ? fineTick : msTick,
                    _clip->timeAt(time.at(fraction)*_clip->pcm.size())];
            } else tick=[NSString stringWithFormat:timeTick,(time.at(fraction)-1)*historySeconds];
            text(tick,x,tickY,small,muted,0.5);
        }
        [[ink colorWithAlphaComponent:0.25] setStroke];
        grid.lineWidth=gridWeight;
        [grid stroke];
        const double playhead=_clip ? time.position(_clip->frameAt(_playheadMs)/_clip->pcm.size()) : -1;
        if (!_live && playhead>=0 && playhead<=1) {
            [forgeColor() setStroke];
            const CGFloat x=plotX+plotWidth*playhead;
            [NSBezierPath strokeLineFromPoint:NSMakePoint(x,plotY) toPoint:NSMakePoint(x,plotY+plotHeight)];
        }
        if (_probing && _history && _history->size()) {
            [muted setStroke];
            const double u=horizontal(_probe), v=vertical(_probe);
            const size_t column=columnAt(u);
            const FrequencyRow row(axis,std::min<size_t>(v*rows,rows-1));
            const double instant=_clip ? _clip->timeAt(time.at(u)*_clip->pcm.size()) : (time.at(u)-1)*historySeconds;
            [NSBezierPath strokeLineFromPoint:NSMakePoint(_probe.x,plotY) toPoint:NSMakePoint(_probe.x,plotY+plotHeight)];
            [NSBezierPath strokeLineFromPoint:NSMakePoint(plotX,_probe.y) toPoint:NSMakePoint(plotX+plotWidth,_probe.y)];
            if (column>=columns-_history->size())
                status=[NSString stringWithFormat:_live ? probeFormat : clipProbe,axis.hz(v),_history->at(column,row),instant];
        }
        text(status,inset,summaryY,summarySize,forgeColor());
        text(units,inset,captionY,small,muted);
        text(_live ? spectrogramHint : bakedHint,panelWidth/2,captionY,small,muted,0.5);
        text(_live ? relativeTime : clipTime,panelWidth-inset,captionY,small,muted,1);
        return;
    }
    text(navigationHint,hintX,captionY,small,muted,0.5);
    text([NSString stringWithFormat:caption,(_fft ? _fft->count : 0)*windowMS],inset,captionY,small,muted);
    text(units,panelWidth-inset,captionY,small,muted,1);
    auto grid=[NSBezierPath bezierPath];
    auto y=[](double db){return plotY+plotHeight*(1-db/floorDB);};
    for (int db=0;db>=floorDB;db-=gridDB) {
        [grid moveToPoint:NSMakePoint(plotX,y(db))];
        [grid lineToPoint:NSMakePoint(plotX+plotWidth,y(db))];
        text([NSString stringWithFormat:intTick,db],plotX-buttonGap,y(db)-small/2,small,muted,1);
    }
    for (double hz:axis.ticks(horizontalSpacing/plotWidth)) {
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
        const double db=plot(_fft->trace(axis),forgeColor(),traceWidth);
        if (_probing) status=[NSString stringWithFormat:traceProbe,axis.hz(u),db];
    }
    if (_clip) status=[NSString stringWithFormat:bakedStatus,status,_playheadMs];
    text(status,inset,summaryY,summarySize,forgeColor());
}
@end
