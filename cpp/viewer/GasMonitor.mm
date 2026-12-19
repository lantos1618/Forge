#import "GasMonitor.h"
#import "Viewport.h"
#import "SpectrumView.h"
#import "AudioOutput.h"
#import "HousingDecoder.h"
#import "PlaybackControls.h"
#import <QuartzCore/QuartzCore.h>
#include "GasMicrophone.hpp"
#include "ListeningRoom.hpp"
#include "ValveAudio.hpp"

using namespace viewer::audio;
namespace {
constexpr CGFloat rowHeight=36,controlHeight=24,y=6,pad=10;
constexpr CGFloat buttonWidth=viewer::transport::buttonSize, buttonY=(rowHeight-buttonWidth)/2;
constexpr CGFloat selectorX=42,selectorWidth=147,readoutGap=9,previewWidth=82,margin=6;
constexpr CGFloat readoutX=selectorX+selectorWidth+readoutGap;
constexpr CGFloat coordPitch=74,axisWidth=14,boxWidth=56,fontSize=11;
constexpr CGFloat valvePreviewWidth=72,hallWidth=56;
constexpr CGFloat widgetPad=12, widgetGap=4, widgetRowHeight=2*controlHeight+widgetGap+y;
constexpr CGFloat widgetMicY=controlHeight+widgetGap, widgetPointWidth=134, readingHeight=18;
constexpr double maxCoord=1.e6,deviceTimeout=1,deviceTail=0.20;
constexpr double originalSpeed=1;
constexpr NSTimeInterval cameraRefresh=1.0/30.0;
constexpr NSInteger cameraIndex=0,firstChamber=1;
constexpr NSUInteger decimals=3;
using viewer::transport::audioIcon,viewer::transport::mutedIcon,viewer::transport::spectrumIcon;
using viewer::transport::enableSound,viewer::transport::muteSound,viewer::transport::spectrumTip;
NSString *const monitorName=@"Listening position", *const camera=@"Camera", *const attached=@"Chamber mic";
NSString *const named=@"%@ mic", *const atPoint=@"Point mic (mm)", *const jointName=@"name";
NSString *const pointWidget=@"Point (mm)";
NSString *const chamberKey=@"chamber";
NSString *const listenLabel=@"Replay 1×", *const listenTip=@"Replay the recent pressure or wall motion once at physical speed. The motion and audio speed settings stay unchanged.";
NSString *const valveTip=@"Replay the last vent at 1× from the outside camera. Records up to 500 ms from the vent opening.";
NSString *const hallTitle=@"Hall 1×", *const hallSource=@"Vent · virtual hall";
NSString *const hallTip=@"Replay the same vent at 1× with reflections from an illustrative hall. The model and live microphone stay unchanged.";
NSString *const cameraHelp=@"The camera reads local pressure inside the solved 3D air grid. Solid cells are silent. Outside the grid the camera uses a distance-weighted listening estimate.";
NSString *const attachedHelp=@"Probe at the centre of the moving chamber. This solver reports one pressure for the whole charge.";
NSString *const pointHelp=@"Fixed world position in mm. Place it inside a cylinder or in a 3D air cell. Solid cells and unsolved space are silent.";
NSString *const sealed=@"No shell · try Chamber mic", *const exterior=@"Outside grid · vent estimate", *const estimate=@"Vent estimate";
NSString *const housingLabel=@"Housing vibration · amplified", *const mixed=@"Housing + vents", *const mixedAir=@"Grid edge + pilot + housing";
NSString *const cameraCell=@"3D air cell · %.4g bar abs", *const cameraCellSource=@"Camera · 3D air cell";
NSString *const solidCell=@"Solid", *const cameraSolid=@"Solid cell · silent";
NSString *const pressure=@"%.3f bar abs", *const compactPressure=@"%.4g bar abs", *const position=@"%@   ·   %.1f, %.1f, %.1f mm";
NSString *const unavailable=@"No gas", *const failed=@"Audio output unavailable";
NSString *const cameraSource=@"Exterior estimate", *const cellSource=@"Air cell", *const silent=@"No gas signal";
NSString *const previewLabel=@"%@ · 1× audio";
NSString *const mic=@"mic", *const installed=@"mic.fill", *const empty=@"";
NSArray<NSString *> *const coordinates=@[@"X",@"Y",@"Z"];
constexpr double mmPerM=1000;
using Tape=viewer::MechanismTape;
}

@implementation GasMonitor {
    __weak Viewport *_view;
    __weak NSView *_panel;
    NSView *_row;
    NSButton *_speaker,*_wave,*_preview,*_hall,*_audioSpeed;
    NSPopUpButton *_pick;
    NSTextField *_value;
    NSMutableArray<NSTextField *> *_fields;
    NSView *_coords;
    SpectrumView *_spectrum;
    Probe _probe;
    GasTrack _syncedTrack,_physicalTrack;
    ValveAudio _valveAudio;
    ChamberLog _log;
    Recording _recording,_previewTrack;
    const Tape *_displayedTape;
    std::optional<Reading> _cameraReading;
    BOOL _cameraPending;
    float _auditionGain,_previewGain;
    std::shared_ptr<Queue> _queue;
    std::shared_ptr<Clip> _clip;
    AVAudioEngine *_output,*_audition;
    BOOL _enabled,_primed,_reviewing,_unavailable,_physical,_streaming;
    std::size_t _pendingFrames;
    double _scale,_clipStart,_deviceStart;
}
- (instancetype)initWithPanel:(NSView *)panel viewport:(Viewport *)view {
    if (!(self=[super init])) return nil;
    _view=view;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(cameraMoved:) name:ForgeListenerMoved object:view];
    _enabled=YES;
    _panel=panel;
    const auto width=NSWidth(panel.bounds);
    _row=[[NSView alloc] initWithFrame:NSMakeRect(0,0,width,rowHeight)];
    _row.hidden=YES;
    [panel addSubview:_row];
    _speaker=viewer::transport::button(_row,self,audioIcon,muteSound,@selector(toggleSpeaker:));
    _wave=viewer::transport::button(_row,self,spectrumIcon,spectrumTip,@selector(toggleWave:));
    [_speaker setFrameOrigin:NSMakePoint(pad,buttonY)];
    [_wave setFrameOrigin:NSMakePoint(width-buttonWidth-pad,buttonY)];
    _audioSpeed=viewer::transport::audioSpeedButton(_row,self,@selector(toggleAudioSpeed:));
    _pick=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(selectorX,y,selectorWidth,controlHeight) pullsDown:NO];
    _pick.controlSize=NSControlSizeSmall;
    _pick.accessibilityLabel=monitorName;
    _pick.target=self;
    _pick.action=@selector(selectMic:);
    [_row addSubview:_pick];
    _preview=[NSButton buttonWithTitle:listenLabel target:self action:@selector(listen:)];
    _preview.frame=NSMakeRect(0,y,previewWidth,controlHeight);
    _preview.controlSize=NSControlSizeSmall;
    _preview.toolTip=listenTip;
    [_row addSubview:_preview];
    _hall=[NSButton buttonWithTitle:hallTitle target:self action:@selector(listen:)];
    _hall.frame=NSMakeRect(0,y,hallWidth,controlHeight);
    _hall.controlSize=NSControlSizeSmall;
    _hall.toolTip=hallTip;
    [_row addSubview:_hall];
    _value=[NSTextField labelWithString:empty];
    _value.font=[NSFont monospacedDigitSystemFontOfSize:fontSize weight:NSFontWeightMedium];
    _value.lineBreakMode=NSLineBreakByTruncatingTail;
    [_row addSubview:_value];
    _coords=[[NSView alloc] initWithFrame:NSMakeRect(readoutX,y,coordPitch*coordinates.count,controlHeight)];
    [_row addSubview:_coords];
    _fields=[NSMutableArray array];
    for (NSString *axis in coordinates) {
        const CGFloat x=_fields.count*coordPitch;
        auto label=[NSTextField labelWithString:axis];
        label.frame=NSMakeRect(x,(controlHeight-label.frame.size.height)/2,axisWidth,label.frame.size.height);
        label.font=_value.font;
        [_coords addSubview:label];
        auto number=[[NSTextField alloc] initWithFrame:NSMakeRect(x+axisWidth,0,boxWidth,controlHeight)];
        auto format=[NSNumberFormatter new];
        format.numberStyle=NSNumberFormatterDecimalStyle;
        format.usesGroupingSeparator=NO;
        format.maximumFractionDigits=decimals;
        format.minimum=@(-maxCoord);
        format.maximum=@(maxCoord);
        number.formatter=format;
        number.font=_value.font;
        number.target=self;
        number.action=@selector(selectMic:);
        [(NSTextFieldCell *)number.cell setSendsActionOnEndEditing:YES];
        number.accessibilityLabel=axis;
        number.toolTip=pointHelp;
        [_fields addObject:number];
        [_coords addSubview:number];
    }
    _spectrum=[[SpectrumView alloc] initInCanvas:panel.superview];
    __weak GasMonitor *owner=self;
    _spectrum.seek=^(double ms) {
        GasMonitor *monitor=owner;
        if (monitor && monitor->_previewTrack) [monitor playPreviewAt:ms];
        else if (monitor.seek) monitor.seek(ms/msPerSecond);
    };
    return self;
}
- (NSArray<NSButton *> *)buttons { return _row.hidden ? @[] : @[_speaker,_audioSpeed,_wave,_preview,_hall]; }
- (NSArray<NSButton *> *)attachTransportTo:(NSView *)panel {
    NSArray *buttons=@[_speaker,_audioSpeed,_wave];
    if (_speaker.superview!=panel) {
        for (NSButton *button in buttons) {
            [panel addSubview:button];
            if (_row.hidden) button.hidden=YES;
        }
        if (!_row.hidden) [self layoutAtY:NSMinY(_row.frame) audio:!_speaker.hidden spectrum:!_wave.hidden];
    }
    return buttons;
}
- (BOOL)audible { return _enabled && !_row.hidden && !_speaker.hidden; }
// A spectrum can use the microphone independently of a playback device.
- (BOOL)physicalClock { return _speaker.hidden || _physical; }
- (void)setSpectrumVisible:(BOOL)visible {
    const BOOL hidden=!visible;
    if (_spectrum.hidden==hidden) return;
    _spectrum.hidden=hidden;
    if (_spectrumVisibilityChanged) _spectrumVisibilityChanged(visible);
}
- (void)layoutAtY:(CGFloat)top audio:(BOOL)audio spectrum:(BOOL)spectrum {
    const CGFloat width=NSWidth(_panel.bounds);
    const BOOL visible=audio || spectrum;
    const BOOL previousClock=self.physicalClock;
    _row.hidden=!visible;
    _wave.hidden=!spectrum;
    _speaker.hidden=_audioSpeed.hidden=!audio;
    if (!spectrum) {
        [self setSpectrumVisible:NO];
        _streaming=NO;
    }
    if (!audio) {
        [self pause];
        [_audition stop];
        _audition=nil;
        _previewTrack.reset();
    }
    if (previousClock!=self.physicalClock) {
        _recording.reset();
        _streaming=NO;
    }
    const BOOL inlineButtons=_speaker.superview==_row;
    const CGFloat height=width<viewer::transport::width
        ? widgetRowHeight+(inlineButtons ? rowHeight : 0) : rowHeight;
    [_panel setFrameSize:NSMakeSize(width,top+(visible ? height : 0))];
    if (!visible) {
        [_view hideMicrophone];
        _cameraReading.reset();
        return;
    }
    _row.frame=NSMakeRect(0,top,width,height);
    [self layoutReading];
    [self layout];
    [self updateButtons];
}
- (void)cameraMoved:(NSNotification *)note {
    // Orbit, pan and zoom can happen between solver updates or while paused.
    // Coalesce those requests and never re-enter the viewport's draw call.
    if (!_cameraReading || _cameraPending) return;
    _cameraPending=YES;
    __weak GasMonitor *owner=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,int64_t(cameraRefresh*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        GasMonitor *monitor=owner;
        if (!monitor) return;
        monitor->_cameraPending=NO;
        const auto& read=monitor->_cameraReading;
        if (read && !simd_all(read->mm==monitor->_view.listenerPositionMM) && monitor.redisplay) monitor.redisplay();
    });
}
- (void)pause {
    [_output stop];
    _output=nil;
    _queue.reset();
    _clip.reset();
    _pendingFrames=0;
    _valveAudio.pause();
}
- (void)reset {
    [self pause];
    [_audition stop];
    _audition=nil;
    _log.clear();
    _syncedTrack={};
    _physicalTrack={};
    _valveAudio={};
    _recording.reset();
    _previewTrack.reset();
    _primed=_reviewing=_streaming=NO;
    _displayedTape=nullptr;
    _cameraReading.reset();
    [_spectrum resetLive:YES];
}
- (void)clear {
    [self reset];
    if (!_row.hidden) {
        [_view hideMicrophone];
        [_panel setFrameSize:NSMakeSize(NSWidth(_panel.bounds),NSMinY(_row.frame))];
    }
    _speaker.hidden=_audioSpeed.hidden=_wave.hidden=YES;
    _row.hidden=YES;
    [self setSpectrumVisible:NO];
    _probe={};
}
- (void)configure:(const cad::mechanism::Config&)config cylinders:(const std::vector<viewer::pressure::Cylinder>&)cylinders
           joints:(NSArray *)joints {
    if (cylinders.empty()) return;
    [_pick removeAllItems];
    [_pick addItemWithTitle:camera];
    for (const auto& c:cylinders) {
        const auto initial=config.joints.at(c.joint).chamber->initialLength*mmPerM;
        _probe.bores.push_back({c,initial,readHousing(joints[c.joint][chamberKey])});
        NSString *name=joints[c.joint][jointName];
        [_pick addItemWithTitle:cylinders.size()==1 ? attached : [NSString stringWithFormat:named,name.capitalizedString]];
    }
    [_pick addItemWithTitle:atPoint];
    for (NSMenuItem *item in _pick.itemArray)
        item.image=[NSImage imageWithSystemSymbolName:item==_pick.itemArray.firstObject ? mic : installed accessibilityDescription:nil];
    const auto& first=_probe.bores.front();
    auto point=first.cylinder.base+first.cylinder.axis*float(first.initialMM*centreFraction);
    _probe.outlet=first.cylinder.base;
    _physical=config.quickExhaust.has_value();
    if (config.quickExhaust) _probe.pilot=config.quickExhaust->pilot;
    if (config.outlet) {
        const auto& port=*config.outlet;
        _probe.outlet=viewer::air::vector(port.origin)*mmPerM;
        point=_probe.outlet+viewer::air::vector(port.axis)*float(port.spacing*centreFraction*mmPerM);
    }
    for (NSUInteger i=0;i<_fields.count;++i) _fields[i].doubleValue=point[i];
    [_pick selectItemAtIndex:cameraIndex];
    [self layoutAtY:NSHeight(_panel.bounds) audio:YES spectrum:YES];
    [self selectMic:nil];
}
- (void)layoutReading {
    const BOOL standalone=_speaker.superview==_row;
    const bool shell=_probe.listener==Listener::Camera && _probe.bores.size()==1 &&
                     _probe.bores.front().housing.valid() && _probe.pilot==noJoint;
    const bool valve=_probe.listener==Listener::Camera && _probe.pilot!=noJoint;
    _preview.hidden=_speaker.hidden || (!valve && !shell && _probe.listener!=Listener::Attached) || _reviewing;
    _hall.hidden=_preview.hidden || !valve;
    _preview.toolTip=valve ? valveTip : listenTip;
    const CGFloat replayWidth=valve ? valvePreviewWidth : previewWidth;
    const CGFloat actionWidth=replayWidth+(_hall.hidden ? 0 : hallWidth+widgetGap);
    [_preview setFrameSize:NSMakeSize(replayWidth,controlHeight)];
    const CGFloat width=NSWidth(_row.bounds);
    NSMenuItem *point=_pick.lastItem;
    point.title=width<viewer::transport::width ? pointWidget : atPoint;
    if (width<viewer::transport::width) {
        const CGFloat inner=width-2*widgetPad, base=standalone ? rowHeight : 0;
        const CGFloat selector=base+widgetMicY, baseline=base+(controlHeight-readingHeight)/2;
        const CGFloat pickWidth=_coords.hidden ? inner-(_preview.hidden ? 0 : actionWidth+widgetGap) : widgetPointWidth;
        _pick.frame=NSMakeRect(widgetPad,selector,pickWidth,controlHeight);
        [_preview setFrameOrigin:NSMakePoint(width-widgetPad-actionWidth,selector)];
        [_hall setFrameOrigin:NSMakePoint(width-widgetPad-hallWidth,selector)];
        [_coords setFrameOrigin:NSMakePoint((width-NSWidth(_coords.bounds))/2,base)];
        _value.alignment=_coords.hidden ? NSTextAlignmentLeft : NSTextAlignmentRight;
        _value.frame=_coords.hidden ? NSMakeRect(widgetPad,baseline,inner,readingHeight)
            : NSMakeRect(NSMaxX(_pick.frame)+widgetGap,baseline+widgetMicY,inner-pickWidth-widgetGap,readingHeight);
        _value.textColor=NSColor.secondaryLabelColor;
        if (standalone) {
            [_wave setFrameOrigin:NSMakePoint(width-buttonWidth-pad,buttonY)];
            [_audioSpeed setFrameOrigin:NSMakePoint(pad+buttonWidth+margin,buttonY)];
        }
        return;
    }
    _value.textColor=NSColor.labelColor;
    _value.alignment=NSTextAlignmentLeft;
    _pick.frame=NSMakeRect(standalone && !_speaker.hidden ? selectorX : pad,y,selectorWidth,controlHeight);
    [_coords setFrameOrigin:NSMakePoint(NSMaxX(_pick.frame)+readoutGap,y)];
    CGFloat right=NSWidth(_row.bounds)-pad;
    if (standalone) {
        [_wave setFrameOrigin:NSMakePoint(width-buttonWidth-pad,buttonY)];
        if (!_wave.hidden) right=NSMinX(_wave.frame)-margin;
        if (!_audioSpeed.hidden) {
            right-=viewer::transport::audioSpeedWidth;
            [_audioSpeed setFrameOrigin:NSMakePoint(right,buttonY)];
        }
    }
    [_preview setFrameOrigin:NSMakePoint(right-actionWidth-margin,y)];
    [_hall setFrameOrigin:NSMakePoint(right-hallWidth-margin,y)];
    const CGFloat left=_coords.hidden ? NSMinX(_coords.frame) : NSMaxX(_coords.frame);
    if (!_preview.hidden) right=NSMinX(_preview.frame);
    _value.frame=NSMakeRect(left,(rowHeight-_value.frame.size.height)/2,right-left-margin,_value.frame.size.height);
}
- (void)selectMic:(id)sender {
    _cameraReading.reset();
    const auto index=_pick.indexOfSelectedItem;
    const bool fixed=index==_pick.numberOfItems-1;
    _probe.listener=index==cameraIndex ? Listener::Camera : fixed ? Listener::Point : Listener::Attached;
    _pick.toolTip=index==cameraIndex ? cameraHelp : fixed ? pointHelp : attachedHelp;
    if (fixed) {
        for (NSUInteger i=0;i<_fields.count;++i) _probe.point[i]=_fields[i].floatValue;
    } else if (index>=firstChamber) _probe.bore=std::size_t(index-firstChamber);
    _coords.hidden=!fixed;
    [self layoutReading];
    [self pause];
    [_audition stop];
    _audition=nil;
    _primed=_streaming=NO;
    _recording.reset();
    _previewTrack.reset();
    if (sender) {
        _syncedTrack={};
        _physicalTrack={};
        _valveAudio={};
    }
    [_spectrum resetLive:!_reviewing];
    [self updateButtons];
    if (sender && self.redisplay) self.redisplay();
}
- (void)updateButtons {
    auto title=_enabled ? muteSound : enableSound;
    _speaker.image=viewer::transport::symbol(_enabled ? audioIcon : mutedIcon,title);
    _speaker.toolTip=_speaker.accessibilityLabel=_unavailable ? failed : title;
    _speaker.contentTintColor=_enabled ? NSColor.systemTealColor : NSColor.labelColor;
    _wave.contentTintColor=_spectrum.hidden ? NSColor.labelColor : NSColor.systemTealColor;
    viewer::transport::setPhysicalAudio(_audioSpeed,_physical);
}
- (void)toggleAudioSpeed:(NSButton *)sender {
    _physical=sender.state==NSControlStateValueOn;
    [self pause];
    [_audition stop];
    _audition=nil;
    _previewTrack.reset();
    _recording.reset();
    _streaming=NO;
    [self updateButtons];
    if (self.redisplay) self.redisplay();
}
- (void)toggleSpeaker:(id)sender {
    _enabled=!_enabled;
    _unavailable=NO;
    [self pause];
    [_audition stop];
    _audition=nil;
    _previewTrack.reset();
    [self updateButtons];
    if (self.redisplay) self.redisplay();
}
- (void)outputFailed {
    _unavailable=YES;
    _enabled=NO;
    [self pause];
    [self updateButtons];
    _value.stringValue=failed;
}
- (void)listen:(id)sender {
    if (_preview.hidden) return;
    NSString *source=_pick.titleOfSelectedItem;
    if (!_hall.hidden) {
        const auto vent=_valveAudio.release();
        if (vent.empty()) return;
        const bool hall=sender==_hall;
        if (hall) source=hallSource;
        _previewTrack=recorded(hall ? ListeningHall{}.render(vent) : std::vector<float>(vent.begin(),vent.end()));
        _previewGain=1; // Live camera samples already include distance gain.
    } else {
        const bool cameraMode=_probe.listener==Listener::Camera;
        const auto& b=_probe.bores[cameraMode ? 0 : _probe.bore];
        _previewTrack=_log.listen(b.cylinder.joint,cameraMode ? b.housing : Housing{});
        _previewGain=_auditionGain;
    }
    if (!_previewTrack) return;
    _streaming=NO;
    _recording.reset();
    _spectrum.sourceLabel=[NSString stringWithFormat:previewLabel,source];
    if (!_spectrum.hidden) [_spectrum showRecording:_previewTrack history:YES];
    [self playPreviewAt:0];
}
- (void)playPreviewAt:(double)ms {
    if (_speaker.hidden || !_previewTrack) return;
    [self pause];
    [_audition stop];
    [_spectrum seekToMs:ms];
    auto clip=std::make_shared<Clip>(_previewTrack,ms,originalSpeed);
    _audition=connectOutput(clip,nullptr,_previewGain);
    if (!_audition) { [self outputFailed]; return; }
    __weak GasMonitor *owner=self;
    __weak AVAudioEngine *device=_audition;
    const auto duration=(_previewTrack->endMs()-ms)/msPerSecond+deviceTail;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,int64_t(duration*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        GasMonitor *monitor=owner;
        if (!monitor || monitor->_audition!=device) return;
        [monitor->_audition stop];
        monitor->_audition=nil;
    });
}
- (void)layout {
    if (!_spectrum.hidden) [_spectrum positionAboveTransport:(_spectrumAnchor ?: _panel).frame expanded:NO];
}
- (void)toggleWave:(id)sender {
    if (_wave.hidden) return;
    [self setSpectrumVisible:_spectrum.hidden];
    _streaming=NO;
    [self layout];
    [self updateButtons];
    if (_spectrum.hidden) return;
    if (_previewTrack) { [_spectrum showRecording:_previewTrack history:YES]; return; }
    if (_recording) [_spectrum showRecording:_recording history:!_reviewing];
    if (self.redisplay) self.redisplay();
}
- (void)advance:(const GasState&)state trace:(std::span<const GasSample>)trace
           time:(double)seconds interval:(double)dt wall:(double)wall {
    if (!(dt>0)) return;
    if (_row.hidden) {
        // Keep a paused recording on UI edits. Once the solver advances
        // without a mic, re-probe the retained tape instead of bridging a gap.
        if (_displayedTape) [self reset];
        return;
    }
    if (_reviewing) return;
    _log.add(seconds-dt,trace);
    const auto r=_probe.read(state,_view.listenerPositionMM);
    if (_cameraReading && !_cameraReading->sameSource(r)) {
        // Drop old queued vent or wall audio at a medium boundary. The
        // signal filters keep their fractional clock through the move.
        if (_cameraReading->medium!=r.medium) {
            if (_queue) [self pause];
            _valveAudio={};
        }
        _cameraReading=r;
    }
    // Pressure substeps drive both tracks. Never stretch a recording that
    // was already filtered at the other playback rate.
    const auto synced=_syncedTrack.advance(r,state,trace,seconds,dt,wall>0 ? std::min(wall,maxLiveChunk) : dt);
    const auto original=_physicalTrack.advance(r,state,trace,seconds,dt,dt);
    if (state.quickExhaust) {
        const auto exteriorPCM=r.medium==Medium::Exterior ? original : std::span<const float>{};
        if (_valveAudio.observe(state.quickExhaust->supplying,exteriorPCM,_queue.get())) {
            // A new live vent takes precedence over an earlier replay's tail.
            [_audition stop];
            _audition=nil;
        }
    }
    const auto pcm=self.physicalClock ? original : synced;
    _recording.reset();
    if (_previewTrack && !_audition) _previewTrack.reset();
    if (pcm.empty()) return;
    if (!_spectrum.hidden && _streaming) [_spectrum appendPCM:pcm];
    if (!(wall>0) || !self.audible || _audition || !r.connected()) return;
    if (!_output) {
        _queue=std::make_shared<Queue>();
        _output=connectOutput(nullptr,_queue);
        if (!_output) { [self outputFailed]; return; }
    }
    if (state.quickExhaust && (_physical || dt==wall)) {
        if (!_valveAudio.send(*_queue,pcm)) [self pause];
        return;
    }
    if (!_valveAudio.flush(*_queue) || !_queue->push(pcm)) { [self pause]; return; }
    if (_physical) {
        _pendingFrames+=pcm.size();
        if (_pendingFrames>=physicalBatch(dt/wall)) {
            _queue->flush();
            _pendingFrames=0;
        }
    }
}
- (double)replayTime:(double)fallback {
    if (!_clip || !_output.running) return fallback;
    const auto origin=_clip->hostStart(),now=mach_absolute_time();
    if (_physical) {
        // Let the device sleep once the clip has drained. Keep the clip
        // as a play-once marker while the slower visual clock continues.
        if (origin && now>origin && _recording &&
            [AVAudioTime secondsForHostTime:now-origin]>_recording->endMs()/msPerSecond-_clipStart+deviceTail) {
            [_output stop];
            _output=nil;
        }
        return fallback;
    }
    if (!origin) return CACurrentMediaTime()-_deviceStart<deviceTimeout ? _clipStart : fallback;
    return _clip->timeMs([AVAudioTime secondsForHostTime:now>origin ? now-origin : 0]*msPerSecond)/msPerSecond;
}
- (void)display:(const GasState&)state time:(double)time tape:(const Tape&)tape
           live:(BOOL)live playing:(BOOL)playing scale:(double)scale {
    if (_row.hidden) return;
    const BOOL reviewing=!live;
    if (_displayedTape!=&tape || _reviewing!=reviewing) {
        _displayedTape=&tape;
        _reviewing=reviewing;
        [self selectMic:nil];
    }
    const auto eye=_view.listenerPositionMM;
    const auto r=_probe.read(state,eye);
    double replayStart=time;
    const bool gridCamera=_probe.listener==Listener::Camera && state.air;
    if (gridCamera) {
        if (_cameraReading && _cameraReading->cell!=r.cell) {
            // A captured clip is valid at one cell only. Moving between
            // exterior viewpoints just updates the output distance gain.
            _recording.reset();
            if (live) {
                if (_queue && _cameraReading->medium!=r.medium) [self pause];
                // Sample the new baseline before the next advance so the
                // first pulse after a paused camera move survives.
                if (!playing) _primed=NO;
            } else if (_clip && _output) {
                // Audio may be far ahead of the picture in independent
                // 1× mode. Continue at the device cursor when re-probing.
                const auto start=_clip->hostStart(),now=mach_absolute_time();
                if (start) replayStart=_clip->timeMs([AVAudioTime secondsForHostTime:now>start ? now-start : 0]*msPerSecond)/msPerSecond;
                [self pause];
            }
        }
        _cameraReading=r;
    } else _cameraReading.reset();
    _auditionGain=r.gain;
    if (_probe.listener==Listener::Camera) [_view hideMicrophone];
    else [_view showMicrophoneAtMM:r.mm];
    NSString *text=unavailable,*label=silent;
    switch (r.medium) {
        case Medium::Sealed: text=sealed; break;
        case Medium::Housing: text=label=housingLabel; break;
        case Medium::Exterior:
            text=state.air ? exterior : estimate;
            label=cameraSource;
            for (const auto& b:_probe.bores) if (b.housing.valid()) {
                text=label=state.air ? mixedAir : mixed;
                break;
            }
            break;
        case Medium::Air:
            if (gridCamera) {
                text=[NSString stringWithFormat:cameraCell,r.pressure/viewer::pressure::paPerBar];
                label=cameraCellSource;
                break;
            }
            [[fallthrough]];
        case Medium::Chamber:
            text=[NSString stringWithFormat:_coords.hidden ? pressure : compactPressure,r.pressure/viewer::pressure::paPerBar];
            label=r.medium==Medium::Air ? cellSource : _pick.titleOfSelectedItem;
            break;
        case Medium::Solid: text=gridCamera ? cameraSolid : solidCell; break;
        case Medium::Unavailable: break;
    }
    _value.stringValue=(_unavailable && !_speaker.hidden) ? failed : text;
    _value.toolTip=[NSString stringWithFormat:position,text,r.mm.x,r.mm.y,r.mm.z];
    _hall.enabled=r.medium==Medium::Exterior && !_valveAudio.release().empty();
    _preview.enabled=_hall.hidden ? _log.ready() : _hall.enabled;
    if (self.physicalClock) label=[NSString stringWithFormat:previewLabel,label];
    if (!_previewTrack && ![_spectrum.sourceLabel isEqual:label]) _spectrum.sourceLabel=label;
    if (!_primed && live) {
        _syncedTrack.prime(r,_probe,state,time);
        _physicalTrack.prime(r,_probe,state,time);
        _primed=YES;
        if (!time) {
            _log.clear();
            for (auto& b:_probe.bores) {
                const auto joint=b.cylinder.joint;
                const GasSample initial{0,joint,state.joints[joint].pressure};
                _log.add(0,{&initial,1});
            }
        }
    }
    const auto ms=time*msPerSecond;
    const double speed=self.physicalClock ? originalSpeed : scale;
    if (live) {
        if (!playing && _queue) {
            _valveAudio.flush(*_queue);
            _queue->flush();
            _pendingFrames=0;
        }
        if (_spectrum.hidden || _previewTrack) return;
        auto& history=(self.physicalClock ? _physicalTrack : _syncedTrack).history;
        if (playing) {
            if (!_streaming) {
                _streaming=YES;
                _recording.reset();
                [_spectrum resetLive:YES];
                if (auto recent=history.snapshot()) [_spectrum appendPCM:recent->pcm];
            }
        } else {
            _streaming=NO;
            if (!_recording) {
                if (!gridCamera) _recording=history.snapshot();
                // A microphone selected after the run has no live PCM.
                // Resolve its signal from the retained pressure and air fields.
                if (!_recording) _recording=renderGasRecording(tape,_probe,eye,speed);
                [_spectrum showRecording:_recording history:YES];
            }
            [_spectrum seekToMs:ms];
        }
        return;
    }
    if (_scale!=speed) { [self pause]; _recording.reset(); }
    _scale=speed;
    if (!_recording && (!_spectrum.hidden || (self.audible && playing))) {
        _recording=renderGasRecording(tape,_probe,eye,speed);
        if (!_spectrum.hidden) [_spectrum showRecording:_recording history:NO];
    }
    if (!_spectrum.hidden) [_spectrum seekToMs:ms];
    if (playing && self.audible && !_clip && _recording) {
        _clipStart=replayStart;
        _deviceStart=CACurrentMediaTime();
        _clip=std::make_shared<Clip>(_recording,replayStart*msPerSecond,speed);
        if (replayStart*msPerSecond<_recording->endMs()) {
            _output=connectOutput(_clip,nullptr,r.gain);
            if (!_output) [self outputFailed];
        }
    }
    if (_output) _output.mainMixerNode.outputVolume=r.gain;
}
@end
