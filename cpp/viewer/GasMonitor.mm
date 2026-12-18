#import "GasMonitor.h"
#import "Viewport.h"
#import "SpectrumView.h"
#import "AudioOutput.h"
#import "HousingDecoder.h"
#import "PlaybackControls.h"
#import <QuartzCore/QuartzCore.h>
#include "GasMicrophone.hpp"

using namespace viewer::audio;
namespace {
constexpr CGFloat rowHeight=36,controlHeight=24,y=6,pad=10,buttonWidth=28;
constexpr CGFloat selectorX=42,selectorWidth=147,readoutX=198,previewWidth=92,margin=6;
constexpr CGFloat coordPitch=74,axisWidth=14,boxWidth=56,fontSize=11;
constexpr double maxCoord=1.e6,deviceTimeout=1,previewTail=0.20;
constexpr NSInteger cameraIndex=0,firstChamber=1;
constexpr NSUInteger decimals=3;
using viewer::transport::audioIcon,viewer::transport::mutedIcon,viewer::transport::spectrumIcon;
using viewer::transport::enableSound,viewer::transport::muteSound,viewer::transport::spectrumTip;
NSString *const monitorName=@"Listening position", *const camera=@"Camera", *const attached=@"Chamber mic";
NSString *const named=@"%@ mic", *const atPoint=@"Point mic (mm)", *const jointName=@"name";
NSString *const chamberKey=@"chamber";
NSString *const listenLabel=@"Listen at 1×", *const listenTip=@"Listen to the recent pressure or wall motion at physical speed. Slow motion can shift sound below hearing.";
NSString *const cameraHelp=@"The listener follows the view. Pressure drives barrel and end-cap vibration where a housing is specified. The distance gain also applies to vents.";
NSString *const attachedHelp=@"Probe at the centre of the moving chamber. This solver reports one pressure for the whole charge.";
NSString *const pointHelp=@"Fixed world position in mm. Place it inside a cylinder or in a 3D air cell. Solid cells and unsolved space are silent.";
NSString *const sealed=@"No shell · try Chamber mic", *const exterior=@"Air boundary + pilot vent", *const estimate=@"Vent estimate";
NSString *const housingLabel=@"Housing vibration · amplified", *const mixed=@"Housing + vents", *const mixedAir=@"Housing + air + pilot vent";
NSString *const pressure=@"%.3f bar abs", *const compactPressure=@"%.4g bar abs", *const position=@"%@   ·   %.1f, %.1f, %.1f mm";
NSString *const unavailable=@"No gas", *const failed=@"Audio output unavailable";
NSString *const cameraSource=@"Exterior estimate", *const cellSource=@"Air cell", *const silent=@"No gas signal";
NSString *const previewLabel=@"%@ · 1×";
NSString *const mic=@"mic", *const installed=@"mic.fill", *const empty=@"";
NSArray<NSString *> *const coordinates=@[@"X",@"Y",@"Z"];
constexpr double mmPerM=1000;
using Tape=viewer::MechanismTape;

Recording render(const Tape& tape,const Probe& probe,simd_float3 eye,double scale) {
    if (tape.size()<2) return {};
    const double start=tape.time(0),end=tape.time(tape.size()-1);
    if (!(end>start)) return {};
    // Keep playback memory bounded even for a long capture at 0.0001×.
    const double rate=std::max(scale,(end-start)/maxAudioSeconds);
    GasSignal signal;
    auto result=std::make_shared<Track>();
    result->pcm.reserve(std::size_t((end-start)*sampleRate/rate));
    auto first=probe.read(tape.state(0),eye);
    first.gain=1;
    signal.reset(first,probe,tape.state(0));
    for (std::size_t i=1;i<tape.size();++i) {
        const auto dt=tape.time(i)-tape.time(i-1);
        auto next=probe.read(tape.state(i),eye);
        // Baked camera motion is applied at the output mixer on each tick.
        next.gain=1;
        signal.interval(result->pcm,next,tape.gas(i),dt,dt/rate,&tape.state(i));
    }
    if (result->pcm.empty()) return {};
    result->intervals.push_back({start*msPerSecond,end*msPerSecond,0,result->pcm.size()});
    return result;
}
}

@implementation GasMonitor {
    __weak Viewport *_view;
    __weak NSView *_panel;
    NSView *_row;
    NSButton *_speaker,*_wave,*_preview;
    NSPopUpButton *_pick;
    NSTextField *_value;
    NSMutableArray<NSTextField *> *_fields;
    NSView *_coords;
    SpectrumView *_spectrum;
    Probe _probe;
    GasSignal _signal;
    ChamberLog _log;
    History _history;
    Recording _recording,_previewTrack;
    const Tape *_displayedTape;
    float _auditionGain;
    std::shared_ptr<Queue> _queue;
    std::shared_ptr<Clip> _clip;
    AVAudioEngine *_output,*_audition;
    BOOL _enabled,_primed,_baked,_unavailable;
    double _scale,_clipStart,_deviceStart;
}
- (instancetype)initWithPanel:(NSView *)panel viewport:(Viewport *)view {
    if (!(self=[super init])) return nil;
    _view=view;
    _enabled=YES;
    _panel=panel;
    const auto width=NSWidth(panel.bounds);
    _row=[[NSView alloc] initWithFrame:NSMakeRect(0,0,width,rowHeight)];
    _row.hidden=YES;
    [panel addSubview:_row];
    auto button=[&](CGFloat x,NSString *icon,NSString *title,SEL action) {
        auto b=[NSButton buttonWithTitle:empty target:self action:action];
        b.bordered=NO;
        b.frame=NSMakeRect(x,y,buttonWidth,controlHeight);
        b.toolTip=b.accessibilityLabel=title;
        b.image=[NSImage imageWithSystemSymbolName:icon accessibilityDescription:title];
        [_row addSubview:b];
        return b;
    };
    _speaker=button(pad,audioIcon,muteSound,@selector(toggleSpeaker:));
    _wave=button(width-buttonWidth-pad,spectrumIcon,spectrumTip,@selector(toggleWave:));
    _pick=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(selectorX,y,selectorWidth,controlHeight) pullsDown:NO];
    _pick.controlSize=NSControlSizeSmall;
    _pick.accessibilityLabel=monitorName;
    _pick.target=self;
    _pick.action=@selector(selectMic:);
    [_row addSubview:_pick];
    _preview=[NSButton buttonWithTitle:listenLabel target:self action:@selector(listen:)];
    _preview.frame=NSMakeRect(NSMinX(_wave.frame)-previewWidth-margin,y,previewWidth,controlHeight);
    _preview.controlSize=NSControlSizeSmall;
    _preview.toolTip=listenTip;
    [_row addSubview:_preview];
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
- (NSArray<NSButton *> *)buttons { return _row.hidden ? @[] : @[_speaker,_wave,_preview]; }
- (void)pause {
    [_output stop];
    _output=nil;
    _queue.reset();
    _clip.reset();
}
- (void)reset {
    [self pause];
    [_audition stop];
    _audition=nil;
    _log.clear();
    _signal={};
    _history={};
    _recording.reset();
    _previewTrack.reset();
    _primed=_baked=NO;
    _displayedTape=nullptr;
    [_spectrum resetLive:YES];
}
- (void)clear {
    [self reset];
    if (!_row.hidden) [_view hideMicrophone];
    _row.hidden=_spectrum.hidden=YES;
    _probe={};
}
- (void)configure:(const cad::mechanism::Config&)config cylinders:(const std::vector<viewer::pressure::Cylinder>&)cylinders
           joints:(NSArray *)joints {
    if (cylinders.empty()) return;
    const auto top=NSHeight(_panel.bounds);
    [_panel setFrameSize:NSMakeSize(NSWidth(_panel.bounds),top+rowHeight)];
    [_row setFrameOrigin:NSMakePoint(0,top)];
    _row.hidden=NO;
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
    if (config.quickExhaust) _probe.pilot=config.quickExhaust->pilot;
    if (config.outlet) {
        const auto& port=*config.outlet;
        _probe.outlet=viewer::air::vector(port.origin)*mmPerM;
        point=_probe.outlet+viewer::air::vector(port.axis)*float(port.spacing*centreFraction*mmPerM);
    }
    for (NSUInteger i=0;i<_fields.count;++i) _fields[i].doubleValue=point[i];
    [_pick selectItemAtIndex:cameraIndex];
    [self selectMic:nil];
}
- (void)selectMic:(id)sender {
    const auto index=_pick.indexOfSelectedItem;
    const bool fixed=index==_pick.numberOfItems-1;
    _probe.listener=index==cameraIndex ? Listener::Camera : fixed ? Listener::Point : Listener::Attached;
    _pick.toolTip=index==cameraIndex ? cameraHelp : fixed ? pointHelp : attachedHelp;
    if (fixed) {
        for (NSUInteger i=0;i<_fields.count;++i) _probe.point[i]=_fields[i].floatValue;
    } else if (index>=firstChamber) _probe.bore=std::size_t(index-firstChamber);
    _coords.hidden=!fixed;
    const auto& first=_probe.bores.front();
    const bool shell=_probe.listener==Listener::Camera && _probe.bores.size()==1 && first.housing.valid() && _probe.pilot==noJoint;
    _preview.hidden=(!shell && _probe.listener!=Listener::Attached) || _baked;
    const auto left=fixed ? NSMaxX(_coords.frame) : readoutX;
    const auto right=_preview.hidden ? NSMinX(_wave.frame) : NSMinX(_preview.frame);
    _value.frame=NSMakeRect(left,(rowHeight-_value.frame.size.height)/2,right-left-margin,_value.frame.size.height);
    [self pause];
    [_audition stop];
    _audition=nil;
    _primed=NO;
    _recording.reset();
    _previewTrack.reset();
    _history={};
    [_spectrum resetLive:!_baked];
    [self updateButtons];
    if (sender && self.redisplay) self.redisplay();
}
- (void)updateButtons {
    auto title=_enabled ? muteSound : enableSound;
    _speaker.image=viewer::transport::symbol(_enabled ? audioIcon : mutedIcon,title);
    _speaker.toolTip=_speaker.accessibilityLabel=_unavailable ? failed : title;
    _speaker.contentTintColor=_enabled ? NSColor.systemTealColor : NSColor.labelColor;
    _wave.contentTintColor=_spectrum.hidden ? NSColor.labelColor : NSColor.systemTealColor;
}
- (void)toggleSpeaker:(id)sender {
    _enabled=!_enabled;
    _unavailable=NO;
    [self pause];
    [_audition stop];
    _audition=nil;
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
    const bool cameraMode=_probe.listener==Listener::Camera;
    const auto& b=_probe.bores[cameraMode ? 0 : _probe.bore];
    _previewTrack=_log.listen(b.cylinder.joint,cameraMode ? b.housing : Housing{});
    if (!_previewTrack) return;
    _spectrum.sourceLabel=[NSString stringWithFormat:previewLabel,_pick.titleOfSelectedItem];
    if (!_spectrum.hidden) [_spectrum showRecording:_previewTrack history:YES];
    [self playPreviewAt:0];
}
- (void)playPreviewAt:(double)ms {
    [self pause];
    [_audition stop];
    [_spectrum seekToMs:ms];
    auto clip=std::make_shared<Clip>(_previewTrack,ms,1);
    _audition=connectOutput(clip,nullptr,_auditionGain);
    if (!_audition) { [self outputFailed]; return; }
    __weak GasMonitor *owner=self;
    __weak AVAudioEngine *device=_audition;
    const auto duration=(_previewTrack->endMs()-ms)/msPerSecond+previewTail;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,int64_t(duration*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        GasMonitor *monitor=owner;
        if (!monitor || monitor->_audition!=device) return;
        [monitor->_audition stop];
        monitor->_audition=nil;
    });
}
- (void)layout {
    if (!_spectrum.hidden) [_spectrum positionAboveTransport:_panel.frame expanded:NO];
}
- (void)toggleWave:(id)sender {
    _spectrum.hidden=!_spectrum.hidden;
    [self layout];
    [self updateButtons];
    if (!_spectrum.hidden && _previewTrack) {
        [_spectrum showRecording:_previewTrack history:YES];
    } else if (!_spectrum.hidden && _baked) {
        [_spectrum showRecording:_recording history:NO];
        if (self.redisplay) self.redisplay();
    } else {
        [_spectrum resetLive:YES];
        if (!_spectrum.hidden) {
            if (auto r=_history.snapshot()) [_spectrum appendPCM:r->pcm];
        }
    }
}
- (void)advance:(const GasState&)state trace:(std::span<const GasSample>)trace
           time:(double)seconds interval:(double)dt wall:(double)wall {
    if (_row.hidden || _baked || !(dt>0)) return;
    _log.add(seconds-dt,trace);
    const auto r=_probe.read(state,_view.listenerPositionMM);
    if (!(wall>0)) {
        _signal.reset(r,_probe,state);
        _primed=YES;
        return;
    }
    std::vector<float> pcm;
    _signal.interval(pcm,r,trace,dt,std::min(wall,maxLiveChunk),&state);
    if (pcm.empty()) return;
    _history.append((seconds-dt)*msPerSecond,seconds*msPerSecond,pcm);
    _history.discardBefore((seconds-recentSeconds)*msPerSecond);
    if (_previewTrack && !_audition) {
        _previewTrack.reset();
        [_spectrum resetLive:YES];
    }
    if (!_spectrum.hidden) [_spectrum appendPCM:pcm];
    if (!_enabled || _audition || !r.connected()) return;
    if (!_output) {
        _queue=std::make_shared<Queue>();
        _output=connectOutput(nullptr,_queue);
        if (!_output) { [self outputFailed]; return; }
    }
    _queue->push(pcm);
}
- (double)replayTime:(double)fallback {
    if (!_clip || !_output.running) return fallback;
    const auto origin=_clip->hostStart(),now=mach_absolute_time();
    if (!origin) return CACurrentMediaTime()-_deviceStart<deviceTimeout ? _clipStart : fallback;
    return _clip->timeMs([AVAudioTime secondsForHostTime:now>origin ? now-origin : 0]*msPerSecond)/msPerSecond;
}
- (void)display:(const GasState&)state time:(double)time tape:(const Tape *)tape playing:(BOOL)playing scale:(double)scale {
    if (_row.hidden) return;
    if (_displayedTape!=tape) {
        _displayedTape=tape;
        _baked=bool(tape);
        [self selectMic:nil];
    }
    const auto eye=_view.listenerPositionMM;
    const auto r=_probe.read(state,eye);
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
        case Medium::Chamber:
            text=[NSString stringWithFormat:_coords.hidden ? pressure : compactPressure,r.pressure/viewer::pressure::paPerBar];
            label=r.medium==Medium::Air ? cellSource : _pick.titleOfSelectedItem;
            break;
        case Medium::Unavailable: break;
    }
    _value.stringValue=_unavailable ? failed : text;
    _value.toolTip=[NSString stringWithFormat:position,text,r.mm.x,r.mm.y,r.mm.z];
    _preview.enabled=_log.ready();
    if (!_previewTrack && ![_spectrum.sourceLabel isEqual:label]) _spectrum.sourceLabel=label;
    if (!_primed) {
        _signal.reset(r,_probe,state);
        _primed=YES;
        if (!time && !tape) {
            _log.clear();
            for (auto& b:_probe.bores) {
                const auto joint=b.cylinder.joint;
                const GasSample initial{0,joint,state.joints[joint].pressure};
                _log.add(0,{&initial,1});
            }
        }
    }
    if (!tape) return;
    if (_scale!=scale) { [self pause]; _recording.reset(); }
    _scale=scale;
    if (!_recording && (!_spectrum.hidden || (_enabled && playing))) {
        _recording=render(*tape,_probe,eye,scale);
        if (!_spectrum.hidden) [_spectrum showRecording:_recording history:NO];
    }
    const auto ms=time*msPerSecond;
    if (!_spectrum.hidden) [_spectrum seekToMs:ms];
    if (playing && _enabled && !_output && _recording) {
        _clipStart=time;
        _deviceStart=CACurrentMediaTime();
        _clip=std::make_shared<Clip>(_recording,ms,scale);
        _output=connectOutput(_clip,nullptr,r.gain);
        if (!_output) [self outputFailed];
    }
    if (_output) _output.mainMixerNode.outputVolume=r.gain;
}
@end
