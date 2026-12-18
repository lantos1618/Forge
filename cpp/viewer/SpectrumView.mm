#import "SpectrumView.h"
#include "Spectrogram.hpp"
#include "MowerSpectrum.hpp"
#include <cstring>
#include <memory>

using namespace viewer::audio;
namespace {
constexpr CGFloat panelWidth=540, panelHeight=257, leftMargin=16, bottomMargin=68, corner=10;
constexpr CGFloat plotX=38, plotY=43, plotWidth=480, plotHeight=150, gridWeight=0.5;
constexpr CGFloat titleY=228, summaryY=204, tickY=24, captionY=6, inset=14;
constexpr CGFloat small=10, summarySize=11, traceWidth=1.4, tabsWidth=198;
constexpr CGFloat rangeWidth=124, buttonHeight=22, compareWidth=142, buttonGap=6;
constexpr CGFloat panelScreenFraction=0.82;
constexpr CGFloat rampWidth=108, rampHeight=8, rampX=panelWidth-inset-rampWidth-53;
constexpr size_t timeDivisions=4, paletteSize=256, bitsPerChannel=8, channels=3;
constexpr int wideRows[]={20,60,200,600,2000,6000,20000};
constexpr int detailRows[]={0,150,300,450,600};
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
constexpr double windowMS=1000.0/sampleRate;
constexpr int detailTicks[]={0,100,200,300,400,500,600};
constexpr int wideTicks[]={20,50,100,200,500,1000,2000,5000,10000,20000};
constexpr auto riff="RIFF", format="WAVEfmt ", dataTag="data";
constexpr size_t header=44, formatOffset=8, dataOffset=36, sizeOffset=40;
constexpr size_t codeOffset=20, channelsOffset=22, rateOffset=24, bitsOffset=34;
constexpr uint16_t linearPCM=1, mono=1, bits=16;
constexpr double pcmScale=32768;
NSString *const graph=@"Spectrogram", *const line=@"Spectrum", *const reference=@"Mower reference";
NSString *const showComparison=@"Compare runs…", *const reportName=@"engine-spectrogram", *const png=@"png";
NSString *const comparisonTitle=@"Forge  ·  Recorded mower and two exhaust models  ·  ~2,880 rpm";
NSString *const comparisonTip=@"View the saved comparison with a real recording at matched speed";
NSString *const chooseGraph=@"View frequency over time or inspect the spectrum";
NSString *const dbLabel=@"%.0f dBFS", *const dbFloor=@"%.0f", *const timeTick=@"%.2f", *const msTick=@"%.0f";
NSString *const relativeTime=@"Audio time (s)", *const clipTime=@"Audio time (ms)";
NSString *const liveCaption=@"Frequency (Hz)     ·     Last %.1f s     ·     48 kHz mono";
NSString *const bakedCaption=@"Frequency (Hz)     ·     Baked audio     ·     48 kHz mono";
NSString *const probeFormat=@"%.0f Hz   ·   %.0f dBFS   ·   %.3f s";
NSString *const graphTip=@"Drag the plot to read a frequency and level. Drag the heading to move the panel.";
NSString *const tooltip=@"Compare with the whole mower at roughly 2,880 rpm. Leena Ahonen / Work With Sounds, Werstas · CC BY 4.0";
NSString *const detailLabel=@"600 Hz", *const wideLabel=@"20 kHz";
NSString *const bandTip=@"Choose low frequencies or the full logarithmic range";
NSString *const waiting=@"Press Play to analyse live audio", *const silent=@"No signal", *const unavailable=@"Unsupported audio format";
NSString *const liveTitle=@"Live", *const bakedTitle=@"Baked";
NSString *const peakFormat=@"%@    %.0f Hz peak", *const compareFormat=@"Mower    %d Hz peak";
NSString *const caption=@"Relative dB/Hz     ·     %.0f ms window     ·     48 kHz mono";
NSString *const units=@"Frequency (Hz)", *const intTick=@"%d", *const kTick=@"%dk";
NSString *const accessibility=@"Exhaust audio analysis";
NSColor *forgeColor() {return [NSColor colorWithSRGBRed:0.28 green:0.91 blue:0.84 alpha:1];}
NSColor *referenceColor() {return [NSColor colorWithSRGBRed:1 green:0.74 blue:0.39 alpha:1];}

// Forge's baked audio encoder emits a canonical little-endian mono PCM16
// header. Refuse other layouts instead of interpreting metadata as samples.
std::vector<float> decode(NSData *wav) {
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
}

@implementation SpectrumView {
    std::unique_ptr<Spectrum> _fft;
    std::unique_ptr<Spectrogram> _history;
    NSSegmentedControl *_range, *_tabs;
    NSBitmapImageRep *_pixels, *_ramp;
    NSButton *_compare, *_report;
    NSPanel *_comparison;
    BOOL _live, _changed, _probing;
    NSPoint _drag, _probe;
    double _clipMs, _playheadMs;
}
- (instancetype)initInCanvas:(NSView *)canvas {
    if (!(self=[super initWithFrame:NSMakeRect(leftMargin,bottomMargin,panelWidth,panelHeight)])) return nil;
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
    _range=[NSSegmentedControl segmentedControlWithLabels:@[detailLabel,wideLabel]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(refresh:)];
    _range.controlSize=NSControlSizeSmall;
    _range.frame=NSMakeRect(panelWidth-inset-rangeWidth,titleY-buttonGap/2,rangeWidth,buttonHeight);
    _range.segmentDistribution=NSSegmentDistributionFillEqually;
    _range.selectedSegment=static_cast<NSInteger>(Band::Wide);
    _range.toolTip=_range.accessibilityLabel=bandTip;
    [self addSubview:_range];
    _compare=[NSButton checkboxWithTitle:reference target:self action:@selector(refresh:)];
    _compare.frame=NSMakeRect(NSMinX(_range.frame)-compareWidth-buttonGap,titleY-buttonGap/2,compareWidth,buttonHeight);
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
    self.toolTip=graphTip;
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
- (void)mouseDown:(NSEvent *)event {
    _drag=_probe=[self convertPoint:event.locationInWindow fromView:nil];
    _probing=_compare.hidden && NSPointInRect(_drag,NSMakeRect(plotX,plotY,plotWidth,plotHeight));
    self.needsDisplay=YES;
}
- (void)mouseUp:(NSEvent *)event { _probing=NO; self.needsDisplay=YES; }
- (void)mouseDragged:(NSEvent *)event {
    if (_probing) {
        _probe=[self convertPoint:event.locationInWindow fromView:nil];
        self.needsDisplay=YES;
        return;
    }
    NSPoint p=[self.superview convertPoint:event.locationInWindow fromView:nil];
    [self setFrameOrigin:NSMakePoint(std::max<CGFloat>(0,std::min(p.x-_drag.x,NSWidth(self.superview.bounds)-panelWidth)),
        std::max(bottomMargin,std::min(p.y-_drag.y,NSHeight(self.superview.bounds)-panelHeight)))];
}
- (void)refresh:(id)sender {
    _compare.hidden=_tabs.selectedSegment==static_cast<NSInteger>(Tab::Spectrogram);
    _report.hidden=!_compare.hidden;
    _changed=self.needsDisplay=YES;
}
- (double)peakHz { return _fft ? _fft->peakHz : 0; }
- (void)resetLive:(BOOL)live {
    _live=live;
    if (_fft) _fft->reset();
    if (_history) _history->reset();
    _clipMs=_playheadMs=0;
    _changed=self.needsDisplay=YES;
}
- (void)appendPCM:(std::span<const float>)samples {
    if (!_fft) _fft=std::make_unique<Spectrum>();
    if (!_history) _history=std::make_unique<Spectrogram>();
    const bool peakChanged=_fft->push(samples);
    if (_live && _history->push(samples)) _changed=YES;
    if (peakChanged || (_changed && _compare.hidden)) self.needsDisplay=YES;
}
- (void)showWav:(NSData *)wav {
    [self resetLive:NO];
    auto samples=decode(wav);
    if (samples.empty()) return;
    [self appendPCM:samples];
    _clipMs=samples.size()*windowMS;
    _history->bake(samples);
    if (samples.size()<updateSamples) _fft->analyse();
}
- (void)seekToMs:(double)ms {
    _playheadMs=std::clamp(ms,0.,_clipMs);
    if (_compare.hidden) self.needsDisplay=YES;
}
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    const auto band=static_cast<Band>(_range.selectedSegment);
    const bool detail=band==Band::Detail, compare=_compare.state==NSControlStateValueOn;
    auto ink=NSColor.whiteColor, muted=[ink colorWithAlphaComponent:0.68];
    auto text=[](NSString *s,CGFloat x,CGFloat y,CGFloat size,NSColor *color,CGFloat anchor=0) {
        auto font=[NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightMedium];
        NSDictionary *style=@{NSFontAttributeName:font,NSForegroundColorAttributeName:color};
        [s drawAtPoint:NSMakePoint(x-anchor*[s sizeWithAttributes:style].width,y) withAttributes:style];
    };
    NSString *status=_live ? waiting : unavailable;
    if (_fft && _fft->count) status=self.peakHz ?
        [NSString stringWithFormat:peakFormat,_live ? liveTitle : bakedTitle,self.peakHz] : silent;
    if (_tabs.selectedSegment==static_cast<NSInteger>(Tab::Spectrogram)) {
        if (_changed) {
            auto *pixels=_pixels.bitmapData;
            for (size_t j=0;j<rows;++j) for (size_t i=0;i<columns;++i) {
                const float db=_history ? _history->at(i,rows-1-j,band) : quietDB;
                const auto level=std::clamp((db-quietDB)/(loudDB-quietDB),0.f,1.f);
                const auto &rgb=colors[std::lround(level*(paletteSize-1))];
                std::memcpy(pixels,rgb.data(),channels);
                pixels+=channels;
            }
            _changed=NO;
        }
        [_pixels drawInRect:NSMakeRect(plotX,plotY,plotWidth,plotHeight)];
        [_ramp drawInRect:NSMakeRect(rampX,summaryY+buttonGap/2,rampWidth,rampHeight)];
        text([NSString stringWithFormat:dbFloor,quietDB],rampX-buttonGap,summaryY,small,muted,1);
        text([NSString stringWithFormat:dbLabel,loudDB],rampX+rampWidth+buttonGap,summaryY,small,muted);
        auto grid=[NSBezierPath bezierPath];
        auto ticks=detail ? std::span<const int>(detailRows) : std::span<const int>(wideRows);
        for (int hz:ticks) {
            const CGFloat y=plotY+plotHeight*position(hz,band);
            [grid moveToPoint:NSMakePoint(plotX,y)];
            [grid lineToPoint:NSMakePoint(plotX+plotWidth,y)];
            text(hz>=kilo ? [NSString stringWithFormat:kTick,hz/kilo] : [NSString stringWithFormat:intTick,hz],plotX-buttonGap,y-small/2,small,muted,1);
        }
        for (size_t i=0;i<=timeDivisions;++i) {
            const double fraction=double(i)/timeDivisions;
            const CGFloat x=plotX+plotWidth*fraction;
            [grid moveToPoint:NSMakePoint(x,plotY)];
            [grid lineToPoint:NSMakePoint(x,plotY+plotHeight)];
            NSString *tick=_live ? [NSString stringWithFormat:timeTick,(fraction-1)*historySeconds]
                                 : [NSString stringWithFormat:msTick,fraction*_clipMs];
            text(tick,x,tickY,small,muted,0.5);
        }
        [[ink colorWithAlphaComponent:0.25] setStroke];
        grid.lineWidth=gridWeight;
        [grid stroke];
        [ink setStroke];
        if (!_live && _clipMs>0) {
            const CGFloat x=plotX+plotWidth*_playheadMs/_clipMs;
            [NSBezierPath strokeLineFromPoint:NSMakePoint(x,plotY) toPoint:NSMakePoint(x,plotY+plotHeight)];
        }
        if (_probing && _history && _history->size()) {
            const double u=std::clamp((_probe.x-plotX)/plotWidth,0.,1.);
            const double v=std::clamp((_probe.y-plotY)/plotHeight,0.,1.);
            const auto column=std::lround(u*(columns-1)),row=std::lround(v*(rows-1));
            const double time=_live ? (u-1)*historySeconds : u*_clipMs/msPerSecond;
            const CGFloat x=plotX+u*plotWidth, y=plotY+v*plotHeight;
            [NSBezierPath strokeLineFromPoint:NSMakePoint(x,plotY) toPoint:NSMakePoint(x,plotY+plotHeight)];
            [NSBezierPath strokeLineFromPoint:NSMakePoint(plotX,y) toPoint:NSMakePoint(plotX+plotWidth,y)];
            if (size_t(column)>=columns-_history->size())
                status=[NSString stringWithFormat:probeFormat,Spectrogram::frequency(row,band),_history->at(column,row,band),time];
        }
        text(status,inset,summaryY,summarySize,forgeColor());
        text(_live ? [NSString stringWithFormat:liveCaption,historySeconds] : bakedCaption,inset,captionY,small,muted);
        text(_live ? relativeTime : clipTime,panelWidth-inset,captionY,small,muted,1);
        return;
    }
    text(status,inset,summaryY,summarySize,forgeColor());
    if (compare) text([NSString stringWithFormat:compareFormat,mower::peakHz],panelWidth-inset,summaryY,summarySize,referenceColor(),1);
    text([NSString stringWithFormat:caption,(_fft ? _fft->count : 0)*windowMS],inset,captionY,small,muted);
    text(units,panelWidth-inset,captionY,small,muted,1);
    auto grid=[NSBezierPath bezierPath];
    auto y=[](double db){return plotY+plotHeight*(1-db/floorDB);};
    for (int db=0;db>=floorDB;db-=gridDB) {
        [grid moveToPoint:NSMakePoint(plotX,y(db))];
        [grid lineToPoint:NSMakePoint(plotX+plotWidth,y(db))];
        text([NSString stringWithFormat:intTick,db],plotX-buttonGap,y(db)-small/2,small,muted,1);
    }
    auto ticks=detail ? std::span<const int>(detailTicks) : std::span<const int>(wideTicks);
    for (int hz:ticks) {
        CGFloat x=plotX+position(hz,band)*plotWidth;
        [grid moveToPoint:NSMakePoint(x,plotY)];
        [grid lineToPoint:NSMakePoint(x,plotY+plotHeight)];
        text(hz>=kilo ? [NSString stringWithFormat:kTick,hz/kilo] : [NSString stringWithFormat:intTick,hz],x,tickY,small,muted,0.5);
    }
    [[ink colorWithAlphaComponent:0.23] setStroke];
    grid.lineWidth=gridWeight;
    [grid stroke];
    auto plot=[&](const auto &trace,NSColor *color,CGFloat weight) {
        auto path=[NSBezierPath bezierPath];
        for (size_t i=0;i<columns;++i) {
            if (trace[i]>0) continue;
            auto p=NSMakePoint(plotX+plotWidth*i/(columns-1),y(trace[i]));
            if (!path.elementCount) [path moveToPoint:p]; else [path lineToPoint:p];
        }
        [color setStroke];
        path.lineWidth=weight;
        path.lineJoinStyle=NSLineJoinStyleRound;
        [path stroke];
    };
    static_assert(mower::detail.size()==columns && mower::wide.size()==columns);
    if (compare) plot(detail ? mower::detail : mower::wide,referenceColor(),1);
    if (self.peakHz) plot(detail ? _fft->detail : _fft->wide,forgeColor(),traceWidth);
}
@end
