#pragma once
#import "StudyAudio.h"
#import "PlaybackControls.h"

namespace viewer::transport {
namespace mic {
inline constexpr CGFloat transientMicWidth=50;
inline NSString *const waveTitle=@"3D mic", *const waveLabel=@"3D camera mic · housing · 1×";
inline NSString *const shortWaveTitle=@"3D", *const probeLabel=@"3D camera mic · probe pressure · 1×";
inline NSString *const probeTip=@"3D camera mic · linear sound from the recorded air probe. Replay samples at the current camera position.";
inline NSString *const probeSignal=@"3D mic · air probe · %.2f ms delay";
inline NSString *const outletLabel=@"3D camera · both tailpipes · 1×";
inline NSString *const outletPressure=@"Tailpipe pressure · direct";
inline NSString *const outletTip=@"3D camera mic · separate waves from both outlets. Open the mic menu to change Live smoothing or replay the original sound.";
inline NSString *const outletSignal=@"3D camera · %.2f / %.2f ms · 1×";
inline NSString *const mixTitle=@"Mix", *const mixLabel=@"Camera mix · estimate";
inline NSString *const waveTip=@"3D camera mic · linear sound from housing vibration. Move the camera and replay to listen there.";
inline NSString *const gridTip=@"%@\n%zu cells · %.1f mm spacing · %.2f ms travel time. Audio only, uncalibrated.";
inline NSString *const waveSignal=@"3D mic · housing · %.2f ms delay", *const collectingWave=@"Collecting · housing audio";
inline NSString *const missingWave=@"3D mic unavailable at this position · zoom closer";
inline NSString *const roomLabel=@"Room mic · 1×", *const roomTitle=@"Room";
inline NSString *const roomTip=@"Virtual listening room · direct sound and wall reflections. Click to switch microphones or replay the sound.";
inline NSString *const physicalSource=@"%@ · 1× audio";
inline NSString *const micIcon=@"mic", *const installedIcon=@"mic.fill";
inline NSString *const cameraLabel=@"Camera", *const chamberLabel=@"Chamber mic", *const monitorLabel=@"Original monitor";
inline NSString *const cameraTip=@"Camera · external sound and housing vibration with distance gain. Spectrum shows the mix before gain.";
inline NSString *const housingMix=@"%@ + housing";
inline NSString *const chamberTip=@"Chamber mic · changing gas pressure at the centre of the uniform chamber";
inline NSString *const firstChamber=@"Cylinder 1 mic", *const bankCameraTip=@"Camera · exhaust mix with distance gain from the centre of the cylinder heads";
inline NSString *const monitorTip=@"Original monitor · exterior signal without distance gain";
inline NSString *const listenerMenu=@"Choose listening position";
}

// Keep microphone choices, their accessibility labels and the spectrum
// caption in sync. The player owns the listener and the actual audio data.
struct StudyMicrophone {
    using Listener=viewer::audio::StudyListener;
    Listener selected;
    bool oneShot, multiple, outlets, probe;

    NSMenu *menu(id target,SEL choose,bool spatial) const {
        using namespace mic;
        auto menu=[[NSMenu alloc] initWithTitle:listenerMenu];
        auto add=[&](Listener source,NSString *label) {
            auto item=[menu addItemWithTitle:label action:choose keyEquivalent:@""];
            item.tag=NSInteger(source);
            item.target=target;
            item.state=source==selected ? NSControlStateValueOn : NSControlStateValueOff;
        };
        if (outlets && spatial) add(Listener::Spatial,outletLabel);
        else add(Listener::Camera,oneShot ? mixLabel : cameraLabel);
        add(Listener::Chamber,multiple ? firstChamber : chamberLabel);
        add(Listener::Original,outlets && spatial ? outletPressure : monitorLabel);
        if (!(outlets && spatial)) {
            if (oneShot) add(Listener::Room,roomLabel);
            if (spatial) add(Listener::Spatial,probe ? probeLabel : waveLabel);
        }
        return menu;
    }

    void configure(NSButton *button,SpectrumView *spectrum,NSString *source,bool physical,
                   bool transient,bool housing) const {
        using namespace mic;
        const bool chamber=selected==Listener::Chamber;
        const bool room=selected==Listener::Room;
        const bool spatial=selected==Listener::Spatial;
        const bool mix=oneShot && selected==Listener::Camera;
        spectrum.listenerTime=transient || spatial;
        NSString *label=source, *tip=monitorTip;
        switch (selected) {
            case Listener::Camera:
                tip=multiple ? bankCameraTip : cameraTip;
                if (housing) label=[NSString stringWithFormat:housingMix,source ?: cameraLabel];
                break;
            case Listener::Chamber:
                label=multiple ? firstChamber : chamberLabel;
                tip=multiple ? firstChamber : chamberTip;
                break;
            case Listener::Original:
                if (outlets) tip=outletPressure;
                break;
            case Listener::Room:
                label=roomLabel;
                tip=roomTip;
                break;
            case Listener::Spatial:
                label=outlets ? outletLabel : probe ? probeLabel : waveLabel;
                tip=outlets ? outletTip : probe ? probeTip : waveTip;
                break;
        }
        spectrum.sourceLabel=physical && !room && !spatial ?
            [NSString stringWithFormat:physicalSource,label ?: cameraLabel] : label;
        button.image=symbol(chamber ? installedIcon : micIcon,tip);
        button.title=spatial ? (oneShot ? waveTitle : shortWaveTitle) : room ? roomTitle : mix ? mixTitle : @"";
        button.imagePosition=button.title.length ? NSNoImage : NSImageOnly;
        [button setFrameSize:NSMakeSize(oneShot ? transientMicWidth : buttonSize,buttonSize)];
        button.contentTintColor=chamber || room || spatial ? NSColor.systemTealColor : NSColor.labelColor;
        button.accessibilityLabel=button.toolTip=tip;
    }

    void describeOutlets(NSButton *button,SpectrumView *spectrum,const viewer::audio::OutletAudio& audio) const {
        using namespace mic;
        const auto *a=audio.path(0), *b=audio.path(1);
        if (!a || !b) return;
        const bool valid=a->cells() && b->cells();
        button.toolTip=valid ? outletTip : missingWave;
        spectrum.sourceLabel=valid ? [NSString stringWithFormat:outletSignal,a->delayMs(),b->delayMs()] : missingWave;
    }

    void describeWave(NSButton *button,SpectrumView *spectrum,const viewer::audio::CameraWave& wave) const {
        using namespace mic;
        if (!wave.cells()) {
            button.toolTip=missingWave;
            spectrum.sourceLabel=missingWave;
            return;
        }
        constexpr double mmPerMetre=1000;
        spectrum.sourceLabel=[NSString stringWithFormat:probe ? probeSignal : waveSignal,wave.delayMs()];
        button.toolTip=[NSString stringWithFormat:gridTip,probe ? probeTip : waveTip,
                        wave.cells(),wave.spacingMetres()*mmPerMetre,wave.delayMs()];
    }
};
}
