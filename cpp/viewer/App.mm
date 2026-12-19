#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "ModelSession.h"
#import "AssemblyTree.h"
#import "ProjectTree.h"
#import "CommandPalette.h"
#import "StudyPlayer.h"
#import "StudyReadouts.h"
#import "PerformancePanel.h"
#import "Schema.h"
#import "Viewport.h"
#import "SourceEditor.h"
#import "MechanismPlayer.h"
#import "PlaybackControls.h"
#import "PlaybackOptions.h"
#import "PlaybackWidgets.h"
#import "SpectrumView.h"
#import "PressureBar.h"
#import "GasMonitor.h"
#import "SlicePanel.h"
#include "CrankGesture.hpp"
#include <cmath>

// The window only knows the worker schema. Every part, control and optional
// motion result comes from the selected TypeScript factory.
namespace ui {
constexpr CGFloat width=1280, height=814, minWidth=920, minHeight=590;
constexpr CGFloat sidebar=276, pad=18, header=68, footer=36, panel=40, inset=16;
constexpr CGFloat sidebarMin=248, sidebarMax=640, gripHeight=36, gripWidth=2, splitLine=1;
constexpr CGFloat choiceGap=4, choicePad=20, choiceLine=25, choiceTop=23, choiceFont=12;
constexpr CGFloat nameWidth=131, entryX=151, suffixX=233, suffixWidth=29, headerActionY=19, headerStep=34;
constexpr CGFloat materialRow=20, materialFont=12;
constexpr CGFloat editorDefault=430, editorMin=330, editorMax=1000, dividerWidth=6;
constexpr CGFloat statusHeight=20, studyHeight=32;
constexpr CGFloat parameterRow=54, titleRow=39, toolbarWidth=viewer::transport::width, liveWidth=toolbarWidth;
constexpr CGFloat canvasMin=toolbarWidth+2*inset, splitMin=canvasMin+dividerWidth+editorMin;
constexpr CGFloat bakeHeader=55, bakeWidth=92, bakeButtonY=10, bakeTitleY=5, bakeStatusY=25;
constexpr CGFloat bakeLabelWidth=sidebar-2*pad-bakeWidth, bakeTextHeight=18, bakeStatusFont=11;
constexpr CGFloat toolbarPad=6, toolbarGap=8, cameraWidth=54, modeWidth=144, modeFont=13;
constexpr CGFloat toolbarSide=(toolbarWidth-modeWidth)/2, toolbarIcon=38, toolbarStep=44;
constexpr CGFloat toolbarButtonHeight=30, toolbarY=(panel-toolbarButtonHeight)/2;
constexpr CGFloat welcomeWidth=367, welcomeHeight=82, welcomeTop=44, welcomeBottom=17;
constexpr CGFloat fieldWidth=76, spacing=8, actionSize=28, radius=9;
constexpr CGFloat metricHeight=26, metricInset=2, metricFont=12, metricValueWidth=120;
constexpr CGFloat sectionTitleY=(titleRow-statusHeight+1)/2, sectionTitleFont=13;
constexpr CGFloat motionInset=14, motionTitleWidth=94, motionTitleHeight=19, motionTitleFont=13;
constexpr CGFloat motionReadoutX=motionInset+motionTitleWidth+3, motionReadoutHeight=18, motionReadoutFont=12;
NSString *const missingValue=@"—";
constexpr CGFloat stressLabelWidth=320, stressButtonWidth=94, legendWidth=75;
constexpr CGFloat widgetPad=12, widgetMotionHeight=52, widgetWireHeight=82, widgetLineHeight=19;
constexpr CGFloat wireButtonInset=5, wireButtonHeight=30, wireSummaryHeight=39, wireBottom=4;
constexpr CGFloat legendSpace=14, legendHeight=6, legendY=17, legendRadius=legendHeight/2;
constexpr CGFloat legendZeroWidth=13, legendGap=5, legendYieldWidth=38, legendTextHeight=17;
constexpr CGFloat legendFont=11, legendLabelY=11;
constexpr unsigned stressBlue=0x205be8, stressCyan=0x00c9d8, stressYellow=0xffdc40, stressRed=0xef3835;
constexpr double precision=1000, unbounded=1e12;
constexpr float mmPerMetre=1000;

constexpr auto sideColor=0x1d222b, background=0x151921, widget=0x252b35;
constexpr auto stroke=0x363d49, active=0x304865, accent=0x82c5ff;
constexpr auto text=0xf0f3f7, muted=0xa5b2c4, resolved=0x64d8c2, error=0xffaa8f;
NSString *const name=@"Forge", *const title=@"Forge   /   %@", *const demo=@"ts/examples/04-lever.ts";
NSString *const projectTitle=@"Forge   /   %@   /   %@", *const openProject=@"Open Project…";
NSString *const trustProject=@"Choose a project folder. Forge uses Node.js to run the TypeScript models you open.";
NSString *const noModel=@"Choose a design", *const chooseFile=@"Double-click a .ts model in Project or press Return.";
NSString *const badModel=@"Choose an existing .ts model inside the project.";
constexpr NSUInteger argumentProject=1, argumentModel=2;
NSString *const enclosure=@"ts/examples/02-enclosure.ts", *const leverTitle=@"Lever", *const enclosureTitle=@"Enclosure";
NSString *const flexure=@"ts/examples/03-flexure.ts", *const flexureTitle=@"Flexure", *const bending=@"Bend stress";
NSString *const arm=@"ts/examples/01-loaded-arm.ts", *const armTitle=@"Loaded arm";
NSString *const pneumatic=@"ts/examples/05-pneumatic.ts", *const pneumaticTitle=@"Air piston";
NSString *const valve=@"ts/examples/07-qev.ts", *const valveTitle=@"Quick exhaust valve";
NSString *const supplyKey=@"s", *const ventKey=@"v";
NSString *const engine=@"ts/examples/08-engine.ts", *const engineTitle=@"Four-stroke engine";
NSString *const v8=@"ts/examples/09-v8.ts", *const v8Title=@"Cross-plane V8";
NSString *const disk=@"ts/examples/06-burst-disk.ts", *const diskTitle=@"Burst disk";
NSString *const playbackTemplate=@"ts/templates/playback.ts", *const templateTitle=@"Playback template";
NSString *const waveExample=@"ts/examples/10-detonation-wave.ts", *const waveTitle=@"Detonation wave";
NSString *const code=@"Code";
NSString *const previewOK=@"Preview applied", *const previewLive=@"Preview applied · Live state kept";
NSString *const noPreview=@"Open a model to preview edits.", *const resizeCode=@"Drag to resize code. Double-click to reset.";
NSString *const resizeSidebar=@"Drag to resize the sidebar. Double-click to reset.";
NSString *const geometry=@"geometry";
NSString *const reviewExport=@"Return to the latest live frame to export, or bake to export an earlier pose.";
NSString *const drag=@"Drag a part", *const mechanism=@"mechanism";
NSString *const heat=@"Wire stress", *const zeroStress=@"0", *const yieldLabel=@"Yield";
NSString *const heatTip=@"Colour each coil by estimated von Mises stress from zero to material yield. R clears peak stress.";
NSString *const bendTip=@"Colour each flexure segment by estimated bending stress relative to material yield. R clears peak stress.";
NSString *const discrete=@"count", *const integerTip=@"Enter a whole number between %g and %g";
NSDictionary<NSString *,NSString *> *const countSuffixes=@{
    @"Pct":@" (%)", @"MilliNm":@" (mN·m)", @"Nm":@" (N·m)", @"Deg":@" (°)", @"Rpm":@" RPM"
};
NSString *const load=@"Resolving geometry…", *const opening=@"Open TypeScript model…", *const refresh=@"Reload from disk";
NSString *const trust=@"Open a trusted TypeScript model. Forge executes this file with Node.js.";
NSString *const ts=@"ts", *const reset=@"Reset dimensions", *const home=@"Fit visible parts   ⌘0";
NSString *const grid=@"Toggle grid   G", *const edges=@"Toggle feature edges   E", *const reveal=@"Show all parts";
NSString *const assembly=@"Assembly", *const dimensions=@"Parameters", *const inputs=@"Inputs";
NSString *const bakeTitle=@"Bake settings", *const bake=@"Bake", *const rebake=@"Bake again", *const baking=@"Baking…";
NSString *const bakeHelp=@"Compute a new recording from the current inputs. Edits made during a bake apply to the next one.";
NSString *const draft=@"No recording yet", *const ready=@"Recording up to date", *const previous=@"Showing previous bake";
NSString *const pending=@"Edits for next bake", *const computing=@"Computing recording";
NSString *const liveEditTip=@"Applies during the current run without restarting.";
NSString *const historyEditTip=@"Change this input to resume from the selected frame and replace later frames.";
NSString *const historySetupTip=@"Return to the latest frame to change setup and start a new run.";
NSString *const historyPreview=@"Restored selected frame · Edit applied";
NSString *const playbackControl=@"playback", *const initialPlayback=@"Default speed";
NSString *const liveLoadTip=@"Solve the load as you drag.";
NSString *const rebuildTip=@"Release to rebuild from the initial state. Playback resumes if running.";
NSString *const rebuildChoiceTip=@"Changing this rebuilds from the initial state. Playback resumes if running.";
NSString *const bakeEditTip=@"Changes apply to the next bake. The current recording stays available.";
NSString *const empty=@"No editable dimensions", *const separator=@"  /  ";
NSString *const status=@"%lu solids    ·    %.3f g", *const detail=@"%@    ·    %.3f g    ·    %.2f × %.2f × %.2f mm";
NSString *const hints=@"Drag to orbit     ⇧ drag to pan     Scroll or pinch to zoom";
NSString *const numeric=@"Enter a value between %g and %g %@", *const invalid=@"Enter a valid value within its range.";
NSString *const openIcon=@"folder", *const reloadIcon=@"arrow.clockwise", *const fitIcon=@"arrow.up.left.and.arrow.down.right";
NSString *const edgeIcon=@"cube", *const gridIcon=@"grid", *const resetIcon=@"arrow.counterclockwise";
NSString *const revealIcon=@"eye", *const exportTitle=@"Tools", *const toolsIcon=@"chevron.down";
NSString *const saveComplete=@"Saved %@", *const toolsHint=@"Select a solid for part tools";
NSString *const preparing=@"Preparing %@…", *const invalidTool=@"Invalid tool result";
NSString *const partSeparator=@"-";
NSString *const brandIcon=@"cube.transparent", *const stop=@"Quit Forge";
NSString *const file=@"File", *const edit=@"Edit", *const close=@"Close window", *const select=@"Select All";
NSString *const copy=@"Copy", *const paste=@"Paste", *const cut=@"Cut", *const undo=@"Undo";
NSString *const slash=@"-", *const emptyString=@"";
NSString *const fitKey=@"f", *const gridKey=@"g", *const edgeKey=@"e";
NSString *const hideKey=@"h", *const openKey=@"o", *const reloadKey=@"r", *const zeroKey=@"0", *const closeKey=@"w";
NSString *const quitKey=@"q", *const copyKey=@"c", *const pasteKey=@"v", *const cutKey=@"x", *const undoKey=@"z", *const allKey=@"a";
NSArray<NSString *> *const views=@[@"Iso",@"Top",@"Front",@"Right"];
constexpr CGFloat paletteX=161, modelLabelWidth=98;
NSString *const paletteMenu=@"Command Palette…", *const paletteKey=@"k", *const paletteTip=@"Search commands and files   ⌘K";
NSString *const findIcon=@"magnifyingglass", *const sourceIcon=@"chevron.left.forwardslash.chevron.right";
NSString *const cameraIcon=@"viewfinder", *const fileIcon=@"doc", *const inputsIcon=@"slider.horizontal.3";
NSString *const playIcon=@"play.circle", *const toolIcon=@"wrench.and.screwdriver", *const waveIcon=@"waveform";
NSString *const cameraGroup=@"Camera", *const viewGroup=@"View", *const simGroup=@"Simulation", *const exampleGroup=@"Example";
NSString *const sourceTitle=@"Edit model source code", *const projectRefresh=@"Refresh project files";
NSString *const fitAll=@"Fit visible parts", *const fitPart=@"Fit selection", *const gridTitle=@"Toggle grid";
NSString *const edgeTitle=@"Toggle feature edges", *const visibilityTitle=@"Toggle selected part visibility";
NSString *const cameraTitle=@"%@ view", *const modeTitle=@"Switch to %@", *const setInputTitle=@"Adjust %@";
NSString *const supplyTitle=@"Supply air", *const ventTitle=@"Vent pilot";
NSString *const codeShortcut=@"⌘E", *const modelShortcut=@"⌘O", *const folderShortcut=@"⇧⌘O";
NSString *const fitShortcut=@"⌘0", *const reloadShortcut=@"⌘R", *const keyGap=@"   ";
NSString *const unnamedView=@"%ld", *const settingDescription=@"%@   ·   %@";

BOOL hasBakeControls(NSArray *controls) {
    for (NSDictionary *spec in controls) if ([spec[field::bake] boolValue]) return YES;
    return NO;
}
BOOL showsBakeControls(NSArray *controls) {
    if (!hasBakeControls(controls)) return NO;
    for (NSDictionary *spec in controls) if ([spec[field::key] isEqual:field::runMode])
        return [spec[field::value] integerValue]==NSInteger(field::RunMode::Baked);
    return NO;
}
NSMutableDictionary<NSString *, NSNumber *> *settings(NSArray *controls, NSString *property) {
    auto values=[NSMutableDictionary dictionary];
    for (NSDictionary *spec in controls) {
        NSString *key=spec[field::key];
        if (![key isEqual:field::runMode]) values[key]=spec[property] ?: spec[field::value];
    }
    return values;
}

NSColor *color(unsigned rgb) {
    constexpr CGFloat divisor=255;
    return [NSColor colorWithRed:(rgb>>16)/divisor green:((rgb>>8)&255)/divisor blue:(rgb&255)/divisor alpha:1];
}
void fill(NSView *view, unsigned rgb, CGFloat rounding=0) {
    view.wantsLayer=YES;
    view.layer.backgroundColor=color(rgb).CGColor;
    view.layer.cornerRadius=rounding;
}
NSTextField *label(NSView *parent, NSString *title, NSRect frame, CGFloat size, unsigned rgb,
                   NSFontWeight weight=NSFontWeightRegular) {
    auto value=[NSTextField labelWithString:title];
    value.font=[NSFont systemFontOfSize:size weight:weight];
    value.textColor=color(rgb);
    value.frame=frame;
    value.lineBreakMode=NSLineBreakByTruncatingTail;
    [parent addSubview:value];
    return value;
}
NSImage *symbol(NSString *name, NSString *description, CGFloat size=14) {
    auto icon=[NSImage imageWithSystemSymbolName:name accessibilityDescription:description];
    return [icon imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]];
}
NSButton *button(NSView *parent, NSString *icon, NSString *tip, NSRect frame, id target, SEL action) {
    auto control=[NSButton buttonWithTitle:icon?emptyString:tip target:target action:action];
    if (icon) control.image=symbol(icon,tip);
    control.bordered=NO;
    control.frame=frame;
    control.font=[NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    control.contentTintColor=color(muted);
    control.toolTip=tip;
    control.refusesFirstResponder=YES;
    [parent addSubview:control];
    return control;
}
void highlight(NSButton *button, BOOL on) {
    fill(button,on?active:widget,6);
    button.contentTintColor=color(on?accent:text);
}
NSView *palette(NSView *parent, CGFloat width, BOOL top) {
    NSRect r=parent.bounds;
    auto p=[[NSView alloc] initWithFrame:NSMakeRect(std::round((r.size.width-width)/2),
        top ? r.size.height-panel-inset : inset, width, panel)];
    p.autoresizingMask=NSViewMinXMargin|NSViewMaxXMargin|(top?NSViewMinYMargin:NSViewMaxYMargin);
    fill(p,widget,radius);
    p.layer.shadowOpacity=0.16;
    p.layer.shadowRadius=6;
    p.layer.shadowOffset=CGSizeMake(0,-2);
    [parent addSubview:p];
    return p;
}
NSString *readable(NSString *key, BOOL integer) {
    if (!key.length) return key;
    if ([key isEqual:playbackControl]) return initialPlayback;
    // Discrete controls carry their display unit in the name. Dimensioned
    // controls show the worker's unit next to the value instead.
    NSString *unit=emptyString;
    if (integer) {
        NSString *match=nil;
        for (NSString *suffix in countSuffixes)
            if (suffix.length>match.length && suffix.length<key.length && [key hasSuffix:suffix]) match=suffix;
        if (match) {
            key=[key substringToIndex:key.length-match.length];
            unit=countSuffixes[match];
        }
    }
    auto s=[NSMutableString stringWithString:[[key substringToIndex:1] uppercaseString]];
    for (NSUInteger i=1;i<key.length;++i) {
        unichar c=[key characterAtIndex:i];
        if (c>='A' && c<='Z') [s appendString:@" "];
        [s appendString:[key substringWithRange:NSMakeRange(i,1)]];
    }
    return [s stringByAppendingString:unit];
}
}

@interface Sidebar : NSView
@end
@implementation Sidebar
- (BOOL)isFlipped { return YES; }
@end

@interface PaneDivider : NSView
@property(nonatomic) BOOL leading;
@property(nonatomic,copy) void (^resize)(CGFloat);
@end
@implementation PaneDivider {
    CGFloat _offset;
}
- (void)drawRect:(NSRect)dirty {
    using namespace ui;
    [color(stroke) setFill];
    NSRectFill(NSMakeRect(std::floor(NSMidX(self.bounds)),0,splitLine,NSHeight(self.bounds)));
    [color(muted) setFill];
    NSRectFill(NSMakeRect((NSWidth(self.bounds)-gripWidth)/2,(NSHeight(self.bounds)-gripHeight)/2,gripWidth,gripHeight));
}
- (void)resetCursorRects { [self addCursorRect:self.bounds cursor:NSCursor.resizeLeftRightCursor]; }
- (void)mouseDown:(NSEvent *)event {
    _offset=(_leading ? NSMinX(self.frame) : NSMaxX(self.frame))-event.locationInWindow.x;
    if (event.clickCount==2) _resize(_leading ? ui::sidebar : ui::editorDefault);
}
- (void)mouseDragged:(NSEvent *)event {
    const CGFloat edge=event.locationInWindow.x+_offset;
    _resize(_leading ? edge : NSWidth(self.superview.bounds)-edge);
}
@end

@interface ChoiceButton : NSButton
@end
@interface ChoiceGrid : Sidebar
@property(nonatomic) NSInteger selectedSegment;
@property(nonatomic) BOOL enabled;
@property(nonatomic,copy) void (^choose)(NSInteger);
- (instancetype)initWithLabels:(NSArray<NSString *> *)labels title:(NSString *)title;
- (CGFloat)layoutWidth:(CGFloat)width;
- (NSButton *)selectedButton;
- (void)move:(unichar)key from:(NSInteger)index;
@end
@implementation ChoiceButton
- (void)keyDown:(NSEvent *)event {
    NSString *keys=event.charactersIgnoringModifiers;
    if (keys.length==1) {
        const auto key=[keys characterAtIndex:0];
        if (key==NSLeftArrowFunctionKey || key==NSRightArrowFunctionKey ||
            key==NSUpArrowFunctionKey || key==NSDownArrowFunctionKey) {
            [(ChoiceGrid *)self.superview move:key from:self.tag];
            return;
        }
    }
    [super keyDown:event];
}
@end

// Keep one button per option so resize changes only its frame. A short row
// can fill the available width without changing indices or moving focus.
@implementation ChoiceGrid {
    CGFloat _minimum;
    NSInteger _columns;
}
- (instancetype)initWithLabels:(NSArray<NSString *> *)labels title:(NSString *)title {
    if (!(self=[super initWithFrame:NSZeroRect])) return nil;
    self.accessibilityLabel=title;
    _enabled=YES;
    for (NSString *option in labels) {
        auto b=[ChoiceButton buttonWithTitle:option target:self action:@selector(press:)];
        b.tag=self.subviews.count;
        b.bordered=NO;
        b.font=[NSFont systemFontOfSize:ui::choiceFont weight:NSFontWeightMedium];
        b.cell.wraps=YES;
        b.cell.lineBreakMode=NSLineBreakByWordWrapping;
        [b setButtonType:NSButtonTypePushOnPushOff];
        b.accessibilityLabel=[NSString stringWithFormat:ui::settingDescription,title,option];
        _minimum=std::max(_minimum,std::ceil([option sizeWithAttributes:@{NSFontAttributeName:b.font}].width)+ui::choicePad);
        [self addSubview:b];
    }
    self.selectedSegment=0;
    return self;
}
- (CGFloat)layoutWidth:(CGFloat)width {
    using namespace ui;
    const NSInteger count=self.subviews.count;
    _columns=std::clamp<NSInteger>(std::floor((width+choiceGap)/(_minimum+choiceGap)),1,count);
    CGFloat y=0;
    for (NSInteger start=0;start<count;start+=_columns) {
        const auto n=std::min(_columns,count-start);
        const CGFloat step=(width+choiceGap)/n;
        CGFloat height=choiceLine;
        if (_minimum>width) {
            NSButton *button=(NSButton *)self.subviews[start];
            height=std::max(height,std::ceil([button.cell cellSizeForBounds:NSMakeRect(0,0,width,CGFLOAT_MAX)].height)+choiceGap);
        }
        for (NSInteger i=0;i<n;++i) {
            const CGFloat x=std::round(i*step);
            self.subviews[start+i].frame=NSMakeRect(x,y,std::round((i+1)*step)-x-choiceGap,height);
        }
        y+=height+choiceGap;
    }
    self.frame=NSMakeRect(pad,choiceTop,width,y-choiceGap);
    return NSHeight(self.frame);
}
- (void)setEnabled:(BOOL)enabled {
    _enabled=enabled;
    for (NSButton *b in self.subviews) b.enabled=enabled;
}
- (void)setSelectedSegment:(NSInteger)index {
    _selectedSegment=index;
    for (NSButton *b in self.subviews) {
        const BOOL selected=b.tag==index;
        b.state=selected ? NSControlStateValueOn : NSControlStateValueOff;
        ui::highlight(b,selected);
    }
}
- (NSButton *)selectedButton {
    return _selectedSegment>=0 && _selectedSegment<(NSInteger)self.subviews.count
        ? (NSButton *)self.subviews[_selectedSegment] : nil;
}
- (void)press:(NSButton *)button {
    if (!_enabled) return;
    const BOOL changed=_selectedSegment!=button.tag;
    self.selectedSegment=button.tag;
    if (changed && _choose) _choose(button.tag);
}
- (void)move:(unichar)key from:(NSInteger)index {
    const auto delta=key==NSLeftArrowFunctionKey ? -1 : key==NSRightArrowFunctionKey ? 1
                  : key==NSUpArrowFunctionKey ? -_columns : _columns;
    const auto next=index+delta;
    if (!_enabled || next<0 || next>=(NSInteger)self.subviews.count) return;
    NSButton *button=(NSButton *)self.subviews[next];
    [self.window makeFirstResponder:button];
    [button scrollRectToVisible:button.bounds];
    [self press:button];
}
@end

@interface ParameterRow : Sidebar
@property(nonatomic,strong) ChoiceGrid *choices;
@end
@implementation ParameterRow
@end

@interface Workspace : NSObject<NSApplicationDelegate,NSMenuItemValidation,NSWindowDelegate>
@end
@implementation Workspace {
    NSWindow *_window;
    Viewport *_view;
    ModelSession *_session;
    NSString *_modelPath;
    NSDictionary *_scene;
    BOOL _first, _solved;
    NSTextField *_fileName, *_status, *_summary, *_material;
    NSScrollView *_scroll;
    ProjectTree *_project;
    CommandPalette *_commands;
    NSView *_welcome;
    NSView *_toolbar;
    NSSegmentedControl *_runMode;
    Sidebar *_tree;
    AssemblyTree *_assembly;
    NSString *_assemblyPath;
    NSMutableDictionary<NSString *,NSDictionary *> *_expansion;
    NSMutableArray<NSButton *> *_cameras;
    NSButton *_tools;
    NSMutableDictionary<NSNumber *,NSSlider *> *_sliders;
    NSMutableDictionary<NSNumber *,NSTextField *> *_fields;
    NSMutableDictionary<NSNumber *,ChoiceGrid *> *_choices;
    NSArray<NSDictionary *> *_metricSpecs;
    NSArray<NSTextField *> *_metricValues;
    BOOL _stressEnabled;
    // A recording, the submitted inputs and the editable inputs can all
    // differ while a bake is running. Only the recording belongs to _scene.
    NSMutableDictionary<NSString *, NSNumber *> *_draft;
    NSDictionary<NSString *, NSNumber *> *_baking;
    BOOL _switchingMode;
    NSButton *_bakeButton;
    NSTextField *_bakeStatus;
    NSView *_wirePanel, *_motionPanel, *_transportPanel;
    PlaybackWidgets *_leftWidgets, *_rightWidgets;
    NSTextField *_motionTitle, *_motionValue, *_legendZero, *_legendYield;
    CAGradientLayer *_stressLegend;
    NSButton *_heat;
    StudyPlayer *_timeline;
    NSDictionary *_reviewInputs;
    PerformancePanel *_performance;
    MechanismPlayer *_interaction;
    SlicePanel *_slicePanel;
    SourceEditor *_editor;
    NSView *_canvas, *_side;
    PaneDivider *_divider,*_sideDivider;
    CGFloat _editorWidth, _sideWidth;
    viewer::CrankGesture _crank;
    NSButton *_edgeButton, *_gridButton;

}

- (void)showCommands:(id)sender {
    using namespace ui;
    if (_commands.superview) { [_commands dismiss]; return; }
    if (_window.attachedSheet) return;
    if (!_window.keyWindow) [_window makeKeyAndOrderFront:nil];
    [_view cancelGrab];
    _commands=[CommandPalette new];
    __weak Workspace *owner=self;
    auto add=^(NSString *title, NSString *group, NSString *icon, NSString *key, void (^invoke)(Workspace *)) {
        [_commands addAction:title group:group icon:icon shortcut:key run:^{
            Workspace *app=owner;
            if (app) invoke(app);
        }];
    };
    if (_modelPath)
        add(sourceTitle,file,sourceIcon,codeShortcut,^(Workspace *w){ [w editSource:nil]; });
    add(opening,file,fileIcon,modelShortcut,^(Workspace *w){ [w openModel:nil]; });
    add(openProject,file,openIcon,folderShortcut,^(Workspace *w){ [w openProject:nil]; });
    if (_modelPath)
        add(refresh,file,reloadIcon,reloadShortcut,^(Workspace *w){ [w reload:w]; });
    if (_project.root)
        add(projectRefresh,file,reloadIcon,nil,^(Workspace *w){ [w->_project refresh:nil]; });

    // Reuse the active controller's actions and visibility. No simulated key
    // presses, and no second implementation of the solver state transitions.
    if (_runMode.enabled) {
        NSSegmentedControl *control=_runMode;
        for (NSInteger i=0;i<control.segmentCount;++i) {
            if (i==control.selectedSegment || ![control isEnabledForSegment:i]) continue;
            add([NSString stringWithFormat:modeTitle,[control labelForSegment:i]],simGroup,playIcon,nil,^(Workspace *w){
                if (control!=w->_runMode || !control.enabled || ![control isEnabledForSegment:i]) return;
                control.selectedSegment=i;
                [control sendAction:control.action to:control.target];
            });
        }
    }
    auto actionButton=^(NSButton *button, NSString *title, NSString *icon, NSString *key) {
        if (!button.enabled || button.hiddenOrHasHiddenAncestor || !title.length) return;
        add(title,simGroup,icon,key,^(Workspace *w){
            if (button.window==w->_window && button.enabled && !button.hiddenOrHasHiddenAncestor) [button performClick:nil];
        });
    };
    if (_bakeButton) actionButton(_bakeButton,_bakeButton.title,playIcon,nil);
    if (_interaction.active || !_timeline.hidden) {
        NSArray *transport=_interaction.active ? _interaction.transportButtons : _timeline.subviews;
        for (NSView *view in transport) {
            if (![view isKindOfClass:NSButton.class] || [view isKindOfClass:NSPopUpButton.class]) continue;
            NSButton *control=(NSButton *)view;
            auto parts=[control.toolTip componentsSeparatedByString:keyGap];
            NSString *title=control.title.length ? control.title : parts.firstObject;
            if ([title isEqual:viewer::transport::physicalRateTitle])
                title=control.state==NSControlStateValueOn ? viewer::transport::matchAudioSpeed : viewer::transport::playOriginalSpeed;
            NSString *icon=control.action==@selector(resetRun:) ? resetIcon : playIcon;
            actionButton(control,title,icon,parts.count>1 ? parts.lastObject : nil);
        }
    }
    if (_interaction.active) {
        if (_interaction.hasStress) actionButton(_heat,_heat.title,waveIcon,nil);
        if (_interaction.hasValve && _runMode.selectedSegment==NSInteger(field::RunMode::Live)) {
            add(supplyTitle,simGroup,playIcon,supplyKey.uppercaseString,^(Workspace *w){ [w->_interaction setSupply:YES]; });
            add(ventTitle,simGroup,playIcon,ventKey.uppercaseString,^(Workspace *w){ [w->_interaction setSupply:NO]; });
        }
    }
    if (_scene) {
        add(fitAll,cameraGroup,fitIcon,fitShortcut,^(Workspace *w){ [w fit:nil]; });
        if (_view.selection!=NSNotFound) {
            add(fitPart,cameraGroup,fitIcon,fitKey.uppercaseString,^(Workspace *w){ [w->_view fitSelection:YES]; });
            add(visibilityTitle,viewGroup,revealIcon,hideKey.uppercaseString,^(Workspace *w){
                if (w->_view.selection!=NSNotFound) [w visibility:[NSIndexSet indexSetWithIndex:w->_view.selection]];
            });
        }
        for (NSButton *camera in _cameras)
            add([NSString stringWithFormat:cameraTitle,camera.title],cameraGroup,cameraIcon,
                [NSString stringWithFormat:unnamedView,(long)camera.tag+1],^(Workspace *w){ [w orient:camera]; });
        add(gridTitle,viewGroup,gridIcon,gridKey.uppercaseString,^(Workspace *w){ [w toggleGrid:nil]; });
        add(edgeTitle,viewGroup,edgeIcon,edgeKey.uppercaseString,^(Workspace *w){ [w toggleEdges:nil]; });
        add(reveal,viewGroup,revealIcon,nil,^(Workspace *w){ [w showAll:nil]; });

        for (NSNumber *index in [_fields.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            NSTextField *entry=_fields[index];
            NSButton *choice=_choices[index].selectedButton;
            if (!entry.enabled) continue;
            NSString *value=choice ? choice.title : entry.stringValue;
            auto title=[NSString stringWithFormat:setInputTitle,entry.accessibilityLabel];
            auto detail=[NSString stringWithFormat:settingDescription,inputs,value];
            add(title,detail,inputsIcon,nil,^(Workspace *w){
                NSControl *control=choice ?: (NSControl *)entry;
                if (control.window!=w->_window || !control.enabled) return;
                [control scrollRectToVisible:control.bounds];
                [w->_window makeFirstResponder:control];
                if (!choice) [entry selectText:nil];
            });
        }
        for (NSDictionary *tool in _scene[field::tools]) {
            if ([tool[field::scope] isEqual:field::part] && _view.selection==NSNotFound) continue;
            add(tool[field::label],exportTitle,toolIcon,nil,^(Workspace *w){
                if (![w->_scene[field::tools] containsObject:tool]) return;
                auto item=[[NSMenuItem alloc] initWithTitle:tool[field::label] action:@selector(runTool:) keyEquivalent:emptyString];
                item.representedObject=tool;
                [w->_timeline pause];
                [w runTool:item];
            });
        }
    }
    for (NSMenuItem *menu in NSApp.mainMenu.itemArray) {
        for (NSMenuItem *item in menu.submenu.itemArray) {
            if (item.action!=@selector(example:)) continue;
            NSString *path=[NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:item.representedObject].path;
            if ([_project relativeFile:path]) continue;
            add(item.title,exampleGroup,edgeIcon,nil,^(Workspace *w){ [w example:item]; });
        }
    }

    ProjectTree *project=_project;
    _commands.openFile=^(NSString *relative, BOOL edit) {
        if (edit) [owner editRelative:relative];
        else [project openCommandFile:relative];
    };
    [_commands presentInWindow:_window];
    __weak CommandPalette *currentPalette=_commands;
    [project requestCommandFiles:^(NSArray<NSString *> *files) {
        CommandPalette *palette=currentPalette;
        if (!palette.superview) return;
        for (NSString *file in files) {
            const auto kind=![project isModelFile:file] ? PaletteFile::Asset :
                [file isEqual:project.activeFile] ? PaletteFile::Current : PaletteFile::Model;
            [palette addFile:file kind:kind];
        }
        [palette filesReady];
    }];
}

- (void)installMenu {
    using namespace ui;
    auto menu=[NSMenu new];
    auto add=[&](NSString *title) {
        auto item=[menu addItemWithTitle:title action:nil keyEquivalent:emptyString];
        item.submenu=[[NSMenu alloc] initWithTitle:title];
        return item.submenu;
    };
    [add(name) addItemWithTitle:stop action:@selector(terminate:) keyEquivalent:quitKey];
    auto document=add(file);
    auto folder=[document addItemWithTitle:openProject action:@selector(openProject:) keyEquivalent:openKey];
    folder.keyEquivalentModifierMask=NSEventModifierFlagCommand|NSEventModifierFlagShift;
    folder.target=self;
    [document addItemWithTitle:opening action:@selector(openModel:) keyEquivalent:openKey].target=self;
    [document addItemWithTitle:code action:@selector(editSource:) keyEquivalent:edgeKey].target=self;
    [document addItemWithTitle:refresh action:@selector(reload:) keyEquivalent:reloadKey].target=self;
    [document addItem:NSMenuItem.separatorItem];
    NSDictionary *examples=@{arm:armTitle,enclosure:enclosureTitle,flexure:flexureTitle,demo:leverTitle,
        pneumatic:pneumaticTitle,disk:diskTitle,valve:valveTitle,engine:engineTitle,v8:v8Title,
        waveExample:waveTitle,playbackTemplate:templateTitle};
    for (NSString *path in [examples.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        auto example=[document addItemWithTitle:examples[path]
                                         action:@selector(example:) keyEquivalent:emptyString];
        example.target=self;
        example.representedObject=path;
    }
    [document addItem:NSMenuItem.separatorItem];
    [document addItemWithTitle:home action:@selector(fit:) keyEquivalent:zeroKey].target=self;
    [document addItemWithTitle:ui::close action:@selector(performClose:) keyEquivalent:closeKey];
    auto editMenu=add(edit);
    [editMenu addItemWithTitle:paletteMenu action:@selector(showCommands:) keyEquivalent:paletteKey].target=self;
    [editMenu addItem:NSMenuItem.separatorItem];
    [editMenu addItemWithTitle:undo action:@selector(undo:) keyEquivalent:undoKey];
    [editMenu addItemWithTitle:cut action:@selector(cut:) keyEquivalent:cutKey];
    [editMenu addItemWithTitle:copy action:@selector(copy:) keyEquivalent:copyKey];
    [editMenu addItemWithTitle:paste action:@selector(paste:) keyEquivalent:pasteKey];
    [editMenu addItemWithTitle:ui::select action:@selector(selectAll:) keyEquivalent:allKey];
    NSApp.mainMenu=menu;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    using namespace ui;
    [self installMenu];
    _editorWidth=editorDefault;
    _sideWidth=sidebar;
    _expansion=[NSMutableDictionary dictionary];
    auto mask=NSWindowStyleMaskTitled|NSWindowStyleMaskResizable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskClosable;
    auto available=NSScreen.mainScreen.visibleFrame.size;
    auto frame=NSMakeRect(0,0,std::min(width,available.width*0.94),std::min(height,available.height*0.89));
    _window=[[NSWindow alloc] initWithContentRect:frame styleMask:mask backing:NSBackingStoreBuffered defer:NO];
    _window.minSize=NSMakeSize(minWidth,minHeight);
    _window.releasedWhenClosed=NO;
    _window.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _window.backgroundColor=color(background);
    NSView *root=_window.contentView;
    auto side=[[Sidebar alloc] initWithFrame:NSMakeRect(0,0,sidebar,frame.size.height)];
    _side=side;
    side.autoresizingMask=NSViewHeightSizable;
    fill(side,sideColor);
    [root addSubview:side];
    auto logo=[NSImageView imageViewWithImage:symbol(brandIcon,name,26)];
    logo.frame=NSMakeRect(pad,16,32,34);
    logo.contentTintColor=color(accent);
    [side addSubview:logo];
    label(side,name,NSMakeRect(60,13,modelLabelWidth,21),16,text,NSFontWeightSemibold);
    _fileName=label(side,emptyString,NSMakeRect(60,35,modelLabelWidth,19),12,muted);
    _fileName.autoresizingMask=NSViewWidthSizable;
    auto headerButton=[&](NSInteger column,NSString *icon,NSString *tip,SEL action){
        auto frame=NSMakeRect(paletteX+column*headerStep,headerActionY,actionSize,actionSize);
        button(side,icon,tip,frame,self,action).autoresizingMask=NSViewMinXMargin;
    };
    headerButton(0,findIcon,paletteTip,@selector(showCommands:));
    headerButton(1,openIcon,opening,@selector(openModel:));
    headerButton(2,reloadIcon,refresh,@selector(reload:));
    _scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,header,sidebar,frame.size.height-header-footer)];
    _scroll.drawsBackground=NO;
    _scroll.autoresizingMask=NSViewHeightSizable|NSViewWidthSizable;
    _scroll.hasVerticalScroller=YES;
    _scroll.scrollerStyle=NSScrollerStyleOverlay;
    [side addSubview:_scroll];
    __weak Workspace *owner=self;
    _project=[[ProjectTree alloc] initWithWidth:sidebar];
    _project.autoresizingMask=NSViewWidthSizable;
    [_project setFrameOrigin:NSMakePoint(0,header)];
    _project.chooseProject=^{ [owner openProject:nil]; };
    _project.openModel=^(NSString *relative){ [owner loadRelative:relative]; };
    _project.editSource=^(NSString *relative){ [owner editRelative:relative]; };
    _project.reportError=^(NSString *message){ [owner displayError:message]; };
    _project.heightChanged=^(CGFloat h){ [owner resizeProject:h]; };
    [side addSubview:_project];
    _summary=label(side,emptyString,NSMakeRect(pad,frame.size.height-footer+9,sidebar-2*pad,20),12,muted,NSFontWeightMedium);
    _summary.autoresizingMask=NSViewMinYMargin|NSViewWidthSizable;
    _material=label(side,emptyString,NSOffsetRect(_summary.frame,0,-materialRow),materialFont,accent,NSFontWeightMedium);
    _material.autoresizingMask=NSViewMinYMargin|NSViewWidthSizable;
    _material.hidden=YES;
    CGFloat area=frame.size.width-sidebar;
    auto canvas=[[NSView alloc] initWithFrame:NSMakeRect(sidebar,footer,area,frame.size.height-footer)];
    _canvas=canvas;
    [root addSubview:canvas];
    NSError *error=nil;
    _view=[[Viewport alloc] initWithFrame:canvas.bounds error:&error];
    if (!_view) {
        NSLog(@"%@", error);
        [[NSAlert alertWithError:error] runModal];
        [NSApp terminate:nil];
        return;
    }
    [canvas addSubview:_view];
    _welcome=[[NSView alloc] initWithFrame:NSMakeRect((area-welcomeWidth)/2,(canvas.bounds.size.height-welcomeHeight)/2,
                                                      welcomeWidth,welcomeHeight)];
    _welcome.autoresizingMask=NSViewMinXMargin|NSViewMaxXMargin|NSViewMinYMargin|NSViewMaxYMargin;
    fill(_welcome,widget,radius);
    label(_welcome,noModel,NSMakeRect(0,welcomeTop,welcomeWidth,22),16,text,NSFontWeightSemibold).alignment=NSTextAlignmentCenter;
    label(_welcome,chooseFile,NSMakeRect(0,welcomeBottom,welcomeWidth,20),13,muted).alignment=NSTextAlignmentCenter;
    _welcome.hidden=YES;
    [canvas addSubview:_welcome];
    _view.picked=^(NSInteger) { [owner refreshSelection]; };
    _view.orbited=^ { [owner markCamera:NSNotFound]; };
    _view.crankDrag=^(NSNumber *delta,NSTimeInterval time) { [owner dragCrank:delta at:time]; };
    [self addToolbar:canvas];
    _status=label(root,load,NSMakeRect(sidebar+pad,(footer-statusHeight)/2,area-2*pad,statusHeight),12,muted);
    _sideDivider=[PaneDivider new];
    _sideDivider.wantsLayer=YES;
    _sideDivider.leading=YES;
    _sideDivider.toolTip=ui::resizeSidebar;
    _sideDivider.resize=^(CGFloat value){
        Workspace *w=owner;
        if (!w) return;
        w->_sideWidth=std::round(value);
        [w layoutWorkspace];
        w->_sideWidth=NSWidth(w->_side.frame);
    };
    [root addSubview:_sideDivider];
    [self layoutWorkspace];
    _window.delegate=self;
    [_window center];
    [_window makeKeyAndOrderFront:nil];
    [_window makeFirstResponder:_view];
    [NSApp activate];
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        return [owner handleKey:e]?nil:e;
    }];
    NSArray<NSString *> *args=NSProcessInfo.processInfo.arguments;
    NSString *path=args.count>argumentProject && ![args[argumentProject] hasPrefix:slash]
        ? [NSURL fileURLWithPath:args[argumentProject]].absoluteURL.standardizedURL.path
        : [NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:demo].path;
    BOOL directory=NO;
    [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&directory];
    if (directory) {
        [self showProject:path];
        if (args.count>argumentModel && ![args[argumentModel] hasPrefix:slash]) [self loadRelative:args[argumentModel]];
    } else [self loadPath:path];
}

- (void)addToolbar:(NSView *)canvas {
    using namespace ui;
    _toolbar=palette(canvas,toolbarWidth,YES);
    _cameras=[NSMutableArray array];
    CGFloat x=toolbarPad;
    for (NSString *label in views) {
        auto item=button(_toolbar,nil,label,NSMakeRect(x,toolbarY,cameraWidth,toolbarButtonHeight),self,@selector(orient:));
        item.tag=_cameras.count;
        [_cameras addObject:item];
        x+=cameraWidth;
    }
    [self markCamera:0];
    auto tools=[[NSView alloc] initWithFrame:NSMakeRect(toolbarWidth-toolbarSide,0,toolbarSide,panel)];
    tools.autoresizingMask=NSViewMinXMargin;
    [_toolbar addSubview:tools];
    auto iconFrame=[](NSUInteger i) {
        return NSMakeRect(toolbarGap+i*toolbarStep,toolbarY,toolbarIcon,toolbarButtonHeight);
    };
    _edgeButton=button(tools,edgeIcon,edges,iconFrame(0),self,@selector(toggleEdges:));
    _gridButton=button(tools,gridIcon,grid,iconFrame(1),self,@selector(toggleGrid:));
    button(tools,fitIcon,home,iconFrame(2),self,@selector(fit:));
    const auto toolsX=NSMinX(iconFrame(3));
    _tools=button(tools,nil,exportTitle,NSMakeRect(toolsX,toolbarY,toolbarSide-toolsX-toolbarPad,toolbarButtonHeight),self,@selector(showTools:));
    _tools.image=symbol(toolsIcon,exportTitle,10);
    _tools.imagePosition=NSImageRight;
    _tools.enabled=NO;
    highlight(_tools,YES);
    highlight(_edgeButton,YES); highlight(_gridButton,YES);
    _transportPanel=palette(canvas,liveWidth,NO);
    _motionPanel=palette(canvas,liveWidth,NO);
    _transportPanel.hidden=_motionPanel.hidden=YES;
    _motionTitle=label(_motionPanel,drag,NSZeroRect,motionTitleFont,accent,NSFontWeightSemibold);
    _motionValue=label(_motionPanel,emptyString,NSZeroRect,motionReadoutFont,text);
    _motionValue.font=[NSFont monospacedDigitSystemFontOfSize:motionReadoutFont weight:NSFontWeightMedium];
    _interaction=[[MechanismPlayer alloc] initWithViewport:_view transport:_transportPanel readout:_motionValue title:_motionTitle];
    _wirePanel=palette(canvas,liveWidth,NO);
    _wirePanel.hidden=YES;
    _heat=button(_wirePanel,nil,heat,NSZeroRect,self,@selector(toggleWireStress:));
    _heat.toolTip=heatTip;
    _view.showStress=_stressEnabled=YES;
    highlight(_heat,_view.showStress);
    auto stresses=label(_wirePanel,emptyString,NSZeroRect,motionReadoutFont,text);
    stresses.font=_motionValue.font;
    _interaction.wireReadout=stresses;
    auto gasPanel=palette(canvas,liveWidth,NO);
    _interaction.pressureBar=[[PressureBar alloc] initWithPanel:gasPanel viewport:_view];
    auto legend=_stressLegend=[CAGradientLayer layer];
    legend.cornerRadius=legendRadius;
    legend.startPoint=CGPointMake(0,0.5);
    legend.endPoint=CGPointMake(1,0.5);
    legend.colors=@[(id)color(stressBlue).CGColor,(id)color(stressCyan).CGColor,
                    (id)color(stressYellow).CGColor,(id)color(stressRed).CGColor];
    [_wirePanel.layer addSublayer:legend];
    _legendZero=label(_wirePanel,zeroStress,NSZeroRect,legendFont,muted);
    _legendYield=label(_wirePanel,yieldLabel,NSZeroRect,legendFont,muted);
    [self sizeMotionWidget:NO stress:NO];
    _timeline=[[StudyPlayer alloc] initInCanvas:canvas];
    _timeline.viewport=_view;
    _performance=[[PerformancePanel alloc] initInCanvas:canvas];
    _leftWidgets=[[PlaybackWidgets alloc] initInCanvas:canvas right:NO];
    _rightWidgets=[[PlaybackWidgets alloc] initInCanvas:canvas right:YES];
    _slicePanel=[[SlicePanel alloc] initWithViewport:_view width:PlaybackWidgets.panelWidth];
    __weak PerformancePanel *stats=_performance;
    _view.framePresented=^(double timestamp){ [stats framePresented:timestamp]; };
    __weak Workspace *owner=self;
    _slicePanel.alignCamera=^(viewer::View direction) {
        Workspace *workspace=owner;
        if (workspace) [workspace orient:workspace->_cameras[static_cast<NSInteger>(direction)]];
    };
    _timeline.edit=^(NSInteger index,double value) { [owner setDimension:index value:value]; };
    _interaction.panelsChanged=^{ [owner layoutPlaybackPanels]; };
    _interaction.pressureBar.widgetSizeChanged=_interaction.panelsChanged;
    _interaction.pressureBar.monitor.spectrumVisibilityChanged=^(BOOL){ [owner layoutPlaybackPanels]; };
    _leftWidgets.resized=_rightWidgets.resized=_interaction.panelsChanged;
    _timeline.panelsChanged=_performance.resized=_interaction.panelsChanged;
    for (NSView *child in canvas.subviews) if ([child isKindOfClass:SpectrumView.class])
        ((SpectrumView *)child).moved=^{ [owner positionWidgets]; };
    _timeline.seek=^(NSDictionary *sample) { [owner displaySample:sample]; };
    _timeline.paused=^{ [owner endCrankDrag]; };
    _timeline.advance=^BOOL(double milliseconds,double audioRate) {
        Workspace *workspace=owner;
        if (!workspace) return NO;
        auto& crank=workspace->_crank;
        const double shaft=[workspace->_timeline.sample[field::angle] doubleValue];
        if (crank.held()) {
            const auto drive=crank.command(shaft,NSProcessInfo.processInfo.systemUptime);
            [workspace->_session setCrankTarget:@(drive.targetDeg) driveRpm:drive.rpm];
        }
        const BOOL accepted=[workspace->_session advanceMilliseconds:milliseconds audioRate:audioRate];
        if (accepted && crank.held()) crank.accepted(shaft);
        return accepted;
    };
    _timeline.restart=^{
        Workspace *workspace=owner;
        if (workspace) [workspace->_session restartStudy];
    };
    _timeline.resumeHere=^(NSNumber *checkpoint) {
        Workspace *workspace=owner;
        if (workspace) [workspace->_session restore:checkpoint values:@{}];
    };
}

- (void)endCrankDrag {
    if (_crank.held()) [_view cancelGrab];
}
- (void)dragCrank:(NSNumber *)delta at:(NSTimeInterval)time {
    if (!delta) {
        _crank.release();
        [_session setCrankTarget:nil driveRpm:0];
        return;
    }
    if (!_timeline.live || !_scene[field::crankHandle]) return;
    if (!_crank.held()) {
        if (_timeline.restoring) return;
        NSNumber *checkpoint=[_timeline beginRestorePlaying:YES];
        if (checkpoint) [_session restore:checkpoint values:@{}];
        else if (_timeline.reviewing) [_timeline goToLatest];
        _crank.begin(time);
        [_timeline play];
    } else _crank.move(delta.doubleValue,time);
}

// Recorded mechanisms own their capture state. Studies send mode changes
// to the worker. Only the active controller gets a spot in the toolbar.
- (void)updateRunMode {
    using namespace ui;
    [_runMode removeFromSuperview];
    _runMode=_interaction.active ? _interaction.runMode : _timeline.runMode.hidden ? nil : _timeline.runMode;
    const CGFloat width=_runMode ? toolbarWidth : toolbarWidth-modeWidth;
    [_toolbar setFrameSize:NSMakeSize(width,panel)];
    [_toolbar setFrameOrigin:NSMakePoint(std::round((NSWidth(_toolbar.superview.bounds)-width)/2),NSMinY(_toolbar.frame))];
    if (!_runMode) return;
    _runMode.font=[NSFont systemFontOfSize:modeFont weight:NSFontWeightSemibold];
    const auto height=_runMode.intrinsicContentSize.height;
    _runMode.frame=NSMakeRect(toolbarSide,std::round((panel-height)/2),modeWidth,height);
    [_toolbar addSubview:_runMode];
}

- (void)toggleWireStress:(NSButton *)sender {
    _view.showStress=_stressEnabled=!_stressEnabled;
    ui::highlight(sender,_view.showStress);
}
- (void)updatePanelMetrics:(NSDictionary *)sample {
    for (NSUInteger i=0;i<_metricValues.count;++i) {
        NSTextField *value=_metricValues[i];
        NSString *next=viewer::readouts::formattedValue(_metricSpecs[i],sample) ?: ui::missingValue;
        if (![value.stringValue isEqual:next]) value.stringValue=value.toolTip=next;
    }
}
- (void)displaySample:(NSDictionary *)sample {
    [_performance displayResolution:sample[field::resolution]];
    [_slicePanel displayData:sample[field::volumeData] peak:[sample[field::peakPressure] floatValue]];
    [self updatePanelMetrics:sample];
    if (_timeline.reviewing || _reviewInputs) {
        const BOOL wasInspecting=_reviewInputs!=nil;
        _reviewInputs=_timeline.reviewing ? sample[field::checkpoint][field::inputs] : nil;
        if (wasInspecting!=(_reviewInputs!=nil)) [self configureStudyControls];
        [self syncControls];
    }
    _status.textColor=ui::color(ui::muted);
    _view.showStudyVectors=_timeline.vectors;
    _view.studyVectors=sample[field::vectors];
    NSNumber *temperature=sample[field::temperature];
    const auto showGas=_timeline.gas || (_timeline.thermal && temperature);
    [_view applyStudyGas:showGas ? sample[field::gas] : nil temperatureK:_timeline.thermal ? temperature : nil
                chambers:showGas ? sample[field::chambers] : nil];
    NSString *readout=viewer::readouts::format(_scene[field::motion][field::readouts],sample);
    if (NSArray *poses=sample[field::poses]) {
        std::vector<simd_float4x4> transforms;
        transforms.reserve(poses.count);
        for (NSDictionary *pose in poses) {
            NSArray *q=pose[field::rotation], *t=pose[field::translation];
            auto m=simd_matrix4x4(simd_quaternion([q[1] floatValue],[q[2] floatValue],[q[3] floatValue],[q[0] floatValue]));
            const simd_float3 v={[t[0] floatValue],[t[1] floatValue],[t[2] floatValue]};
            m.columns[3]=simd_make_float4(v*ui::mmPerMetre,1);
            transforms.push_back(m);
        }
        [_view applyTransforms:transforms];
    } else if (NSDictionary *item=sample[field::replacement]) {
        NSArray *solids=_scene[field::parts];
        for (NSUInteger i=0;i<solids.count;++i) {
            if ([solids[i][field::path] isEqual:item[field::path]]) {
                [_view replacePart:item atIndex:i];
                break;
            }
        }
    } else if (NSArray *axis=_scene[field::motion][field::axis]) {
        const simd_float3 guide={[axis[0] floatValue],[axis[1] floatValue],[axis[2] floatValue]};
        [_view applySlideOffset:guide*[sample[field::mm] floatValue]];
    }
    _status.stringValue=readout ?: ui::emptyString;
    _status.toolTip=_status.stringValue;
}

- (BOOL)handleKey:(NSEvent *)e {
    using namespace ui;
    if (_window.keyWindow && _commands.superview) return [_commands handleKey:e];
    if (!_window.keyWindow || [_project ownsFocus:_window.firstResponder] || [_window.firstResponder isKindOfClass:NSTextView.class] ||
        [_window.firstResponder isKindOfClass:ChoiceButton.class] ||
        e.modifierFlags & (NSEventModifierFlagCommand|NSEventModifierFlagControl|NSEventModifierFlagOption)) return NO;
    if ([_timeline handleKey:e]) return YES;
    if ([_interaction handleKey:e]) return YES;
    auto k=e.charactersIgnoringModifiers.lowercaseString;
    if (e.keyCode==53) { [_view cancelGrab]; _view.selection=NSNotFound; [self refreshSelection]; }
    else if (_interaction.hasValve && ([k isEqual:supplyKey] || [k isEqual:ventKey]))
        [_interaction setSupply:[k isEqual:supplyKey]];
    else if ([k isEqual:fitKey]) [_view fitSelection:YES];
    else if ([k isEqual:gridKey]) [self toggleGrid:nil];
    else if ([k isEqual:edgeKey]) [self toggleEdges:nil];
    else if ([k isEqual:hideKey] && _view.selection!=NSNotFound) [self visibility:[NSIndexSet indexSetWithIndex:_view.selection]];
    else if (k.length==1 && k.integerValue>=1 && k.integerValue<=(NSInteger)views.count)
        [self orient:_cameras[k.integerValue-1]];
    else return NO;
    return YES;
}
- (void)markCamera:(NSInteger)selected {
    [_slicePanel matchCamera:selected];
    for (NSButton *b in _cameras) ui::highlight(b,b.tag==selected);
}
- (void)orient:(NSButton *)sender {
    [self markCamera:sender.tag];
    [_view orient:static_cast<viewer::View>(sender.tag)];
}
- (void)fit:(id)sender { [_view fitSelection:NO]; }
- (void)toggleEdges:(id)sender { _view.showEdges=!_view.showEdges; ui::highlight(_edgeButton,_view.showEdges); }
- (void)toggleGrid:(id)sender { _view.showGrid=!_view.showGrid; ui::highlight(_gridButton,_view.showGrid); }
- (void)example:(NSMenuItem *)item {
    auto example=[NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:item.representedObject];
    [self loadPath:example.path];
}
- (SourceEditor *)currentEditor { return [_editor.path isEqual:_modelPath] ? _editor : nil; }
- (void)windowDidResize:(NSNotification *)note { [self layoutWorkspace]; }
- (void)layoutWorkspace {
    using namespace ui;
    const NSSize size=_window.contentView.bounds.size;
    const CGFloat room=size.width-(_editor ? splitMin : canvasMin);
    const BOOL hideSidebar=room<sidebarMin;
    _side.hidden=_sideDivider.hidden=hideSidebar;
    const CGFloat left=hideSidebar ? 0 : std::clamp(_sideWidth ?: sidebar,sidebarMin,std::min(sidebarMax,room));
    if (_side && !_side.hidden && NSWidth(_side.frame)!=left) {
        [_side setFrameSize:NSMakeSize(left,size.height)];
        [self layoutSidebar];
    }
    _sideDivider.frame=NSMakeRect(left,0,dividerWidth,size.height);
    CGFloat right=size.width;
    if (_editor) {
        const CGFloat limit=std::max(editorMin,std::min(editorMax,size.width-left-canvasMin-dividerWidth));
        const CGFloat width=std::clamp(_editorWidth,editorMin,limit);
        _editor.frame=NSMakeRect(right-width,0,width,size.height);
        right-=width+dividerWidth;
        _divider.frame=NSMakeRect(right,0,dividerWidth,size.height);
    }
    _canvas.frame=NSMakeRect(left,footer,right-left,size.height-footer);
    [self layoutPlaybackPanels];
    const CGFloat status=NSHeight(_status.frame);
    _status.frame=NSMakeRect(left+pad,(footer-status)/2,right-left-2*pad,status);
}
- (BOOL)closeEditor {
    if (!_editor) return YES;
    if (![_editor confirmClose]) return NO;
    // Discard also undoes a draft already previewed by the solver.
    if (_editor.isDirty && _session) {
        NSString *disk=[NSString stringWithContentsOfFile:_editor.path encoding:NSUTF8StringEncoding error:nil];
        if (disk) [_session previewSource:disk path:_editor.path];
    }
    [_window makeFirstResponder:_view];
    [_editor removeFromSuperview];
    _editor=nil;
    [_divider removeFromSuperview];
    _divider=nil;
    _window.minSize=NSMakeSize(ui::minWidth,ui::minHeight);
    [self layoutWorkspace];
    return YES;
}
- (void)resizeProject:(CGFloat)height {
    auto frame=_scroll.frame;
    const auto bottom=NSMaxY(frame);
    frame.origin.y=ui::header+height;
    frame.size.height=bottom-frame.origin.y;
    _scroll.frame=frame;
}
- (void)updateFooter:(NSDictionary *)scene {
    NSString *material=scene[field::materialLabel];
    _material.stringValue=material ?: ui::emptyString;
    _material.toolTip=material;
    _material.hidden=!material.length;
    // The material note stays visible when scrolling the assembly or scrubbing.
    auto frame=_scroll.frame;
    const auto bottom=_scroll.superview.bounds.size.height-ui::footer;
    frame.size.height=bottom-frame.origin.y-(_material.hidden ? 0 : ui::materialRow);
    _scroll.frame=frame;
    // Reserve a second row for models with several readings, including
    // guided studies that use the standard fields instead of custom labels.
    NSArray *specs=scene[field::motion][field::readouts];
    const BOOL detailed=scene[field::motion] && (!specs.count || specs.count>=viewer::readouts::perRow);
    const CGFloat height=detailed ? ui::studyHeight : ui::statusHeight;
    _status.usesSingleLineMode=!detailed;
    _status.maximumNumberOfLines=detailed ? 2 : 1;
    _status.lineBreakMode=detailed ? NSLineBreakByWordWrapping : NSLineBreakByTruncatingTail;
    [_status setFrameSize:NSMakeSize(NSWidth(_status.frame),height)];
    [self layoutWorkspace];
}
- (void)openProject:(id)sender {
    auto picker=[NSOpenPanel openPanel];
    picker.canChooseDirectories=YES;
    picker.canChooseFiles=NO;
    picker.message=ui::trustProject;
    if (_project.root) picker.directoryURL=[NSURL fileURLWithPath:_project.root isDirectory:YES];
    [picker beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response==NSModalResponseOK) [self showProject:picker.URL.path];
    }];
}
- (void)showProject:(NSString *)folder {
    if (![self closeEditor]) return;
    if (![_project openFolder:folder]) return;
    // A folder is only a browsing context. Never evaluate its first file.
    NSString *relative=[_project relativeFile:_modelPath];
    if (relative) [self indicateModel:relative];
    else {
        _modelPath=nil;
        [self reload:nil];
    }
}
- (void)loadPath:(NSString *)file {
    NSString *path=file.stringByStandardizingPath.stringByResolvingSymlinksInPath;
    if (![_project relativeFile:path] && ![self closeEditor]) return;
    if ([_project relativeFile:path]) [_project refresh:nil];
    else if (![_project openFolder:path.stringByDeletingLastPathComponent]) return;
    [self loadRelative:[_project relativeFile:path]];
}
- (void)loadRelative:(NSString *)relative {
    NSString *path=[_project resolveModel:relative];
    if (!path) {
        if (![_project relativeFile:_modelPath]) {
            _modelPath=nil;
            [self reload:nil];
        }
        [self displayError:ui::badModel];
        return;
    }
    const BOOL follow=_editor!=nil;
    if (![self closeEditor]) { [_project showModel:[_project relativeFile:_modelPath]]; return; }
    _modelPath=path;
    [_window makeFirstResponder:_view];
    [self reload:nil];
    if (follow) [self editRelative:relative];
}
- (void)indicateModel:(NSString *)relative {
    [_project showModel:relative];
    _fileName.stringValue=_modelPath.lastPathComponent ?: _project.root.lastPathComponent ?: ui::emptyString;
    _fileName.toolTip=_modelPath ?: _project.root;
    _window.representedURL=_fileName.toolTip ? [NSURL fileURLWithPath:_fileName.toolTip] : nil;
    _window.title=relative ? [NSString stringWithFormat:ui::projectTitle,_project.root.lastPathComponent,relative]
                           : [NSString stringWithFormat:ui::title,_project.root.lastPathComponent];
    _welcome.hidden=relative!=nil;
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action==@selector(editSource:)) return _modelPath!=nil;
    return YES;
}
- (void)editSource:(id)sender { if (_modelPath) [self editRelative:_project.activeFile]; }
- (void)editRelative:(NSString *)relative {
    NSString *file=[_project resolveModel:relative];
    if (!file) { [self displayError:ui::badModel]; return; }
    if ([_editor.path isEqual:file]) { [_editor focus]; return; }
    if (![self closeEditor]) return;
    __weak Workspace *owner=self;
    auto editor=[[SourceEditor alloc] initWithPath:file saved:^(NSString *path) {
        Workspace *workspace=owner;
        if (!workspace) return;
        [workspace->_project refresh:nil];
        if (![file isEqual:path]) {
            // Save As is an explicit switch only for a new entry model.
            if ([workspace->_modelPath isEqual:file]) [workspace loadPath:path];
            else {
                NSString *disk=[NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil];
                if (disk) [workspace->_session previewSource:disk path:file];
            }
        } else [workspace previewSource:[workspace->_editor sourceText]];
    }];
    if (!editor) return;
    _editor=editor;
    editor.preview=^(NSString *source){ [owner previewSource:source]; };
    editor.closePane=^{ [owner closeEditor]; };
    _divider=[PaneDivider new];
    _divider.wantsLayer=YES;
    _divider.toolTip=ui::resizeCode;
    _divider.resize=^(CGFloat width){
        Workspace *w=owner;
        if (!w) return;
        w->_editorWidth=std::round(width);
        [w layoutWorkspace];
        w->_editorWidth=NSWidth(w->_editor.frame);
    };
    [_window.contentView addSubview:_divider];
    [_window.contentView addSubview:editor];
    _window.minSize=NSMakeSize(ui::splitMin,ui::minHeight);
    [self layoutWorkspace];
    [editor focus];
}
- (void)previewSource:(NSString *)source {
    if (!_session) { [_editor showPreviewStatus:ui::noPreview]; return; }
    NSNumber *checkpoint=[_timeline beginRestorePlaying:_timeline.playing];
    [_session previewSource:source path:_editor.path resumeFrom:checkpoint];
}
- (void)openModel:(id)sender {
    auto picker=[NSOpenPanel openPanel];
    picker.allowedContentTypes=@[[UTType typeWithFilenameExtension:ui::ts]];
    picker.message=ui::trust;
    if (_project.root) picker.directoryURL=[NSURL fileURLWithPath:_project.root isDirectory:YES];
    [picker beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response==NSModalResponseOK) [self loadPath:picker.URL.path];
    }];
}
- (void)reload:(id)sender {
    [_commands dismiss];
    if (sender && _editor) {
        NSString *relative=[_project relativeFile:_editor.path];
        if (![self closeEditor]) return;
        if (relative) [self editRelative:relative];
    }
    if (!_window.isVisible) [_window orderFront:nil];
    NSString *relative=[_project relativeFile:_modelPath];
    if (_modelPath && ![[_project resolveModel:relative] isEqual:_modelPath]) {
        [self displayError:ui::badModel];
        return;
    }
    [_interaction load:nil];
    [_slicePanel configure:nil];
    [self clearWidgets];
    _wirePanel.hidden=YES;
    [_session stop];
    _session=nil;
    [_performance loadMotion:nil];
    [_timeline load:nil];
    [_timeline setPlaybackControls:nil];
    [_interaction setPlaybackControls:nil];
    _interaction.presentMetrics=nil;
    _metricSpecs=nil;
    _metricValues=nil;
    [_view hideMicrophone];
    [self updateRunMode];
    _tools.enabled=NO;
    _scene=nil;
    [self updateFooter:nil];
    _scroll.documentView=nil;
    _tree=nil;
    if (_assembly) _expansion[_assemblyPath]=_assembly.expansion;
    _assembly=nil;
    _assemblyPath=nil;
    _fields=nil;
    _sliders=nil;
    _choices=nil;
    _draft=nil;
    _baking=nil;
    _bakeButton=nil;
    _bakeStatus=nil;
    _switchingMode=NO;
    [_view load:@{} fit:YES];
    _summary.stringValue=ui::emptyString;
    _status.textColor=ui::color(ui::muted);
    _first=YES;
    _solved=NO;
    if (sender) [_project refresh:nil];
    [self indicateModel:relative];
    if (!_modelPath) {
        _status.stringValue=ui::chooseFile;
        _status.toolTip=_project.root;
        return;
    }
    _status.stringValue=ui::load;
    __weak Workspace *owner=self;
    _session=[[ModelSession alloc] initWithModel:_modelPath receive:^(NSDictionary *scene) {
        [owner receive:scene];
    }];
    [_session update:@{} reset:NO solved:NO];
}

- (void)sizeMotionWidget:(BOOL)motion stress:(BOOL)stress {
    using namespace ui;
    const CGFloat w=PlaybackWidgets.panelWidth, inner=w-2*widgetPad;
    const CGFloat y=viewer::transport::readoutY;
    [_motionPanel setFrameSize:motion ? NSMakeSize(w,widgetMotionHeight) : NSMakeSize(liveWidth,panel)];
    _motionTitle.frame=motion ? NSMakeRect(widgetPad,widgetMotionHeight-widgetLineHeight,inner,widgetLineHeight)
                              : NSMakeRect(motionInset,y,motionTitleWidth,motionTitleHeight);
    _motionValue.frame=motion ? NSMakeRect(widgetPad,wireBottom,inner,widgetLineHeight)
                              : NSMakeRect(motionReadoutX,y,liveWidth-motionReadoutX-spacing,motionReadoutHeight);
    _motionValue.alignment=motion ? NSTextAlignmentLeft : NSTextAlignmentCenter;
    [_wirePanel setFrameSize:stress ? NSMakeSize(w,widgetWireHeight) : NSMakeSize(liveWidth,panel)];
    const CGFloat offset=stress ? widgetWireHeight-panel : 0;
    _heat.frame=NSMakeRect(stress ? widgetPad : wireButtonInset,offset+wireButtonInset,stressButtonWidth,wireButtonHeight);
    auto readout=_interaction.wireReadout;
    readout.frame=stress ? NSMakeRect(widgetPad,wireBottom,inner,wireSummaryHeight)
                         : NSMakeRect(stressButtonWidth+spacing,y,stressLabelWidth,motionReadoutHeight);
    readout.alignment=stress ? NSTextAlignmentLeft : NSTextAlignmentCenter;
    readout.usesSingleLineMode=!stress;
    readout.lineBreakMode=stress ? NSLineBreakByWordWrapping : NSLineBreakByTruncatingTail;
    const auto left=stress ? widgetPad+stressButtonWidth+spacing : stressButtonWidth+spacing+stressLabelWidth;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _stressLegend.frame=NSMakeRect(left+legendSpace,offset+legendY,legendWidth,legendHeight);
    [CATransaction commit];
    _legendZero.frame=NSMakeRect(left,offset+legendLabelY,legendZeroWidth,legendTextHeight);
    _legendYield.frame=NSMakeRect(left+legendSpace+legendWidth+legendGap,offset+legendLabelY,legendYieldWidth,legendTextHeight);
    _interaction.compactStress=stress;
}

// Native controls are moved, never copied. Keep their original actions, focus
// and the solve/replay binding when switching between a strip and a column.
- (void)clearWidgets {
    auto canvas=_toolbar.superview;
    for (NSView *tool in @[_motionPanel,_wirePanel,_interaction.pressureBar.panel]) {
        if (tool.superview==canvas) continue;
        [canvas addSubview:tool];
        tool.autoresizingMask=NSViewMinXMargin|NSViewMaxXMargin|NSViewMaxYMargin;
    }
    [_leftWidgets clearPanels];
    [_rightWidgets clearPanels];
}

// File settings select optional tools. The active player still owns its
// solver, recording and cursor when only the presentation changes.
- (void)configurePlayback {
    NSArray *features=_scene[field::playbackUI][field::controls];
    [_interaction setPlaybackControls:features];
    [_timeline setPlaybackControls:features];
    const BOOL stress=viewer::playback::allows(features,viewer::playback::stress);
    _wirePanel.hidden=!_interaction.active || !_interaction.hasStress || !stress;
    _view.showStress=_stressEnabled && stress;
    ui::highlight(_heat,_view.showStress);
    [self layoutPlaybackPanels];
}
- (void)layoutPlaybackPanels {
    if (!_transportPanel) return;
    if (_interaction.active) {
        NSView *anchor=_transportPanel;
        for (NSView *panel in @[_motionPanel,_wirePanel,_interaction.pressureBar.panel]) {
            if (panel.hidden || panel.superview!=_transportPanel.superview) continue;
            [panel setFrameOrigin:NSMakePoint(NSMinX(_transportPanel.frame),NSMaxY(anchor.frame)+ui::spacing)];
            anchor=panel;
        }
        _interaction.pressureBar.monitor.spectrumAnchor=anchor;
        [_interaction layoutSpectrum];
    }
    [self positionWidgets];
}
- (void)positionWidgets {
    NSView *canvas=_toolbar.superview;
    CGFloat bottom=_timeline.hidden ? ui::inset : NSMaxY(_timeline.frame);
    if (_interaction.active) bottom=NSMaxY((_interaction.pressureBar.monitor.spectrumAnchor ?: _transportPanel).frame);
    const auto top=NSHeight(canvas.bounds)-ui::inset-ui::panel-ui::spacing;
    const CGFloat leftTop=_performance.hidden ? top : NSMinY(_performance.frame)-ui::spacing;
    NSRect chart=NSZeroRect;
    for (NSView *view in canvas.subviews) if (!view.hidden && [view isKindOfClass:SpectrumView.class]) chart=view.frame;
    const auto left=[_leftWidgets arrangeFrom:leftTop above:bottom+ui::spacing avoiding:chart];
    const auto right=[_rightWidgets arrangeFrom:top above:bottom+ui::spacing avoiding:chart];
    // Keep every cell in an aligned section clear of the performance panel.
    const auto topInset=_slicePanel.hidden ? ui::inset+ui::panel : NSHeight(canvas.bounds)-leftTop;
    _view.fitInsets=NSEdgeInsetsMake(topInset,left,bottom,right);
}
- (void)receive:(NSDictionary *)scene {
    if (scene[field::resumeFrom]) [_timeline finishRestore:scene[field::restored]];
    NSString *path=scene[field::preview];
    SourceEditor *source=[_editor.path isEqual:path] ? _editor : nil;
    if (path && scene[field::error]) {
        // A broken draft is an editor diagnostic, not a simulation failure.
        if (source) [source showModelError:scene[field::error]];
        else [self displayError:scene[field::error]];
        return;
    }
    if (source) [source showPreviewStatus:scene[field::restored] ? ui::historyPreview : _timeline.live ? ui::previewLive : ui::previewOK];
    if (scene[field::error]) {
        if (!_draft) [_timeline pause];
        _baking=nil;
        _switchingMode=NO;
        _solved=_scene[field::motion]!=nil;
        [self displayError:scene[field::error]];
        [[self currentEditor] showModelError:scene[field::error]];
        [self syncControls];
        return;
    }
    if ([scene[field::liveEdit] boolValue]) {
        NSArray *previousControls=_scene[field::controls];
        NSMutableDictionary *updated=[_scene mutableCopy];
        const BOOL layoutChanged=scene[field::playbackUI] &&
            ![scene[field::playbackUI] isEqual:_scene[field::playbackUI]];
        if (layoutChanged) updated[field::playbackUI]=scene[field::playbackUI];
        updated[field::controls]=scene[field::controls];
        if (scene[field::readouts] && updated[field::motion]) {
            NSMutableDictionary *motion=[updated[field::motion] mutableCopy];
            motion[field::readouts]=scene[field::readouts];
            updated[field::motion]=motion;
        }
        NSDictionary *mesh=scene[ui::geometry];
        if (mesh) {
            [updated addEntriesFromDictionary:mesh];
            if (scene[field::tools]) updated[field::tools]=scene[field::tools];
            if (scene[field::motion]) updated[field::motion]=scene[field::motion];
            if (path) updated[field::materialLabel]=scene[field::materialLabel];
            const BOOL same=[[_scene[field::parts] valueForKey:field::path] isEqual:[mesh[field::parts] valueForKey:field::path]];
            if (!same || scene[field::motion]) {
                _scene=updated;
                [_view load:updated fit:NO];
            } else {
                // Replacing buffers in place keeps the camera, hidden parts,
                // active grip, poses, playback clock and audio ring intact.
                NSArray *parts=mesh[field::parts];
                if (![parts isEqual:_scene[field::parts]]) [_timeline clearHistory];
                for (NSUInteger i=0;i<parts.count;++i) {
                    if ([_scene[ui::mechanism][field::coils] count] && ![parts[i][field::triangles] length]) continue;
                    if (![parts[i] isEqual:_scene[field::parts][i]]) [_view replacePart:parts[i] atIndex:i];
                }
            }
            if (scene[field::motion]) {
                [_slicePanel configure:scene[field::motion][field::volume]];
                [_performance loadMotion:scene[field::motion]];
                [_timeline loadMotion:scene[field::motion] controls:updated[field::controls]];
                [self updateRunMode];
            }
            if (_draft) {
                NSDictionary *prior=ui::settings(previousControls,field::value);
                for (NSDictionary *control in scene[field::controls]) {
                    NSString *key=control[field::key];
                    if (![_draft[key] isEqual:prior[key]]) continue;
                    _draft[key]=control[field::value];
                }
            }
        }
        _scene=updated;
        if (layoutChanged) [self configurePlayback];
        if (mesh) {
            _tools.enabled=[updated[field::tools] count]>0;
            [self updateFooter:updated];
            [self refreshSelection];
        }
        if (layoutChanged || (mesh && path)) { [self buildSidebar]; [self configureStudyControls]; }
        if (!mesh && scene[field::readouts]) [self updateFooter:updated];
        if ((layoutChanged || scene[field::readouts]) && _timeline.sample) [self displaySample:_timeline.sample];
        [self syncControls];
        return;
    }
    if (NSDictionary *sample=scene[field::sample]) {
        const auto steps=[scene[field::steps] unsignedIntegerValue];
        if (steps) [_performance solvedIn:[scene[field::solveMs] doubleValue]
                              advancedMs:[scene[field::advancedMs] doubleValue] steps:steps];
        [_timeline updateLive:sample done:[scene[field::done] boolValue] checkpoint:scene[field::checkpoint]];
        return;
    }
    [self updateFooter:scene];
    const BOOL staged=ui::showsBakeControls(scene[field::controls]);
    const BOOL resume=_timeline.playing && ((_timeline.live && [scene[field::motion][field::live] boolValue])
        || (_baking && [scene[field::motion][field::samples] count]));
    _baking=nil;
    _switchingMode=NO;
    const BOOL changed=_first || ![[_scene[field::parts] valueForKey:field::path] isEqual:[scene[field::parts] valueForKey:field::path]]
        || ![[_scene[field::controls] valueForKey:field::key] isEqual:[scene[field::controls] valueForKey:field::key]];
    const BOOL layoutChanged=![(scene[field::playbackUI] ?: @{}) isEqual:(_scene[field::playbackUI] ?: @{})];
    const BOOL rebuildSidebar=changed || layoutChanged || staged!=(_draft!=nil);
    if (!staged) _draft=nil;
    else if (!_draft) _draft=ui::settings(scene[field::controls],field::value);
    if (!changed && [_interaction updateLiveFrom:_scene[ui::mechanism] to:scene[ui::mechanism]]) {
        _scene=scene;
        if (layoutChanged) { [self configurePlayback]; [self buildSidebar]; [self configureStudyControls]; }
        [self syncControls];
        return;
    }
    _scene=scene;
    _solved=scene[field::motion]!=nil;
    [_view load:scene fit:changed];
    [_interaction load:scene[ui::mechanism]];
    [_slicePanel configure:scene[field::motion][field::volume]];
    _reviewInputs=nil;
    [_timeline loadMotion:scene[field::motion] controls:scene[field::controls] checkpoint:scene[field::checkpoint]];
    [self configurePlayback];
    NSView *gasPanel=_interaction.pressureBar.panel;
    if (layoutChanged && _timeline.sample) [self displaySample:_timeline.sample];
    const BOOL hasCoils=[scene[ui::mechanism][field::coils] count]>0;
    _heat.title=hasCoils?ui::heat:ui::bending;
    _heat.toolTip=hasCoils?ui::heatTip:ui::bendTip;
    if (rebuildSidebar) [self buildSidebar];
    [_performance loadMotion:scene[field::motion]];
    [self layoutPlaybackPanels];
    if (_first) {
        // In front projection the bores of each bank hide one another.
        const BOOL spatial=[_timeline.sample[field::chambers] count]>1 || scene[field::motion][field::volume];
        const auto initialView=spatial || (gasPanel.hidden && !scene[field::motion][field::bodies])
            ? viewer::View::Iso : viewer::View::Front;
        [self orient:_cameras[static_cast<NSInteger>(initialView)]];
    }
    _first=NO;
    _tools.enabled=[scene[field::tools] count]>0;
    [self configureStudyControls];
    [self updateRunMode];
    [self syncControls];
    [self refreshSelection];
    if (rebuildSidebar && staged) [_tree scrollPoint:NSZeroPoint];
    if (resume) [_timeline play];
}
- (void)buildSidebar {
    using namespace ui;
    _bakeButton=nil;
    _bakeStatus=nil;
    _sliders=[NSMutableDictionary dictionary]; _fields=[NSMutableDictionary dictionary];
    _choices=[NSMutableDictionary dictionary];
    NSArray *solids=_scene[field::parts], *controls=_scene[field::controls];
    // Group controls visually while keeping each tag at its worker index.
    auto isInput=[](NSDictionary *spec) {
        return [spec[field::live] boolValue] || [spec[field::pinned] boolValue];
    };
    auto bakeRows=[NSMutableArray array], inputRows=[NSMutableArray array], parameterRows=[NSMutableArray array];
    NSArray<NSDictionary *> *panels=_scene[field::playbackUI][field::panels];
    [self clearWidgets];
    namespace tools=viewer::playback;
    NSDictionary *sides=@{tools::left:_leftWidgets,tools::right:_rightWidgets};
    NSDictionary *native=@{tools::gasWidget:_interaction.pressureBar.panel,
                           tools::motionWidget:_motionPanel,tools::stressWidget:_wirePanel,tools::sliceWidget:_slicePanel};
    NSMutableSet *docked=[NSMutableSet set];
    for (NSDictionary *spec in panels) if (spec[field::widget]) [docked addObject:spec[field::widget]];
    [_interaction.pressureBar setWidgetWidth:[docked containsObject:tools::gasWidget] ? PlaybackWidgets.panelWidth : 0];
    [self sizeMotionWidget:[docked containsObject:tools::motionWidget] stress:[docked containsObject:tools::stressWidget]];
    NSMutableDictionary<NSString *,ParameterRow *> *customRows=[NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *bound=[NSMutableSet set];
    for (NSDictionary *panel in panels) [bound addObjectsFromArray:panel[field::inputs] ?: @[]];
    if (_assembly) _expansion[_assemblyPath]=_assembly.expansion;
    _assemblyPath=_modelPath;
    _assembly=[[AssemblyTree alloc] initWithWidth:sidebarMin parts:solids];
    _assembly.expansion=_expansion[_assemblyPath];
    _tree=[[Sidebar alloc] initWithFrame:NSMakeRect(0,0,sidebar,0)];
    __weak Workspace *owner=self;
    _assembly.pickPart=^(NSInteger i) { [owner pick:i]; };
    _assembly.toggleVisibility=^(NSIndexSet *indices) { [owner visibility:indices]; };
    _assembly.heightChanged=^(CGFloat) { [owner layoutSidebar]; };
    auto section=[&](NSString *caption,NSString *icon,NSString *tip,SEL action) {
        auto parent=[[Sidebar alloc] initWithFrame:NSMakeRect(0,0,sidebar,titleRow)];
        [_tree addSubview:parent];
        auto border=[[NSView alloc] initWithFrame:NSMakeRect(pad,0,sidebar-2*pad,1)];
        border.autoresizingMask=NSViewWidthSizable;
        fill(border,stroke);
        [parent addSubview:border];
        auto title=label(parent,caption,NSMakeRect(pad,sectionTitleY,sidebar-2*pad-(icon ? actionSize : 0),statusHeight),
                         sectionTitleFont,text,NSFontWeightSemibold);
        title.autoresizingMask=NSViewWidthSizable;
        title.toolTip=caption;
        if (icon) button(parent,icon,tip,NSMakeRect(sidebar-pad-actionSize,5,actionSize,actionSize),self,action)
            .autoresizingMask=NSViewMinXMargin;
    };
    if (_draft) {
        auto heading=[[Sidebar alloc] initWithFrame:NSMakeRect(0,0,sidebar,bakeHeader)];
        [_tree addSubview:heading];
        label(heading,bakeTitle,NSMakeRect(pad,bakeTitleY,bakeLabelWidth,bakeTextHeight),modeFont,text,NSFontWeightSemibold);
        _bakeStatus=label(heading,draft,NSMakeRect(pad,bakeStatusY,bakeLabelWidth,bakeTextHeight),bakeStatusFont,muted);
        _bakeStatus.autoresizingMask=NSViewWidthSizable;
        _bakeButton=button(heading,nil,bake,NSMakeRect(sidebar-pad-bakeWidth,bakeButtonY,bakeWidth,toolbarButtonHeight),
                           self,@selector(bake:));
        _bakeButton.autoresizingMask=NSViewMinXMargin;
        _bakeButton.toolTip=bakeHelp;
        highlight(_bakeButton,YES);
    }
    for (NSUInteger i=0;i<controls.count;++i) {
        NSDictionary *spec=controls[i];
        NSString *key=spec[field::key];
        const BOOL bakeOnly=[spec[field::bake] boolValue];
        if ([key isEqual:field::runMode] || (bakeOnly && !_draft)) continue;
        const BOOL input=bakeOnly || isInput(spec);
        auto parent=[[ParameterRow alloc] initWithFrame:NSMakeRect(0,0,sidebar,parameterRow)];
        // Keep exactly one native row for each bound key, including its
        // worker index, draft validation, live edit policy and keyboard focus.
        if ([bound containsObject:key]) customRows[key]=parent;
        else [(bakeOnly ? bakeRows : input ? inputRows : parameterRows) addObject:parent];
        NSArray *choices=spec[field::options];
        const BOOL integer=[spec[field::unit] isEqual:discrete];
        const auto low=[spec[field::min] doubleValue], high=[spec[field::max] doubleValue];
        auto name=label(parent,readable(key,integer),NSMakeRect(pad,3,choices.count ? sidebar-2*pad : nameWidth,19),12,text,NSFontWeightMedium);
        name.autoresizingMask=NSViewWidthSizable;
        name.toolTip=key;
        auto entry=[[NSTextField alloc] initWithFrame:NSMakeRect(entryX,0,fieldWidth,24)];
        entry.autoresizingMask=NSViewMinXMargin;
        entry.target=self; entry.action=@selector(enter:); entry.tag=i;
        if (_draft) [entry.cell setSendsActionOnEndEditing:YES];
        entry.alignment=NSTextAlignmentRight;
        entry.font=[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
        entry.bezelStyle=NSTextFieldRoundedBezel;
        entry.toolTip=integer ? [NSString stringWithFormat:integerTip,low,high]
                              : [NSString stringWithFormat:numeric,low,high,spec[field::unit]];
        entry.accessibilityLabel=name.stringValue;
        [parent addSubview:entry]; _fields[@(i)]=entry;
        if (!integer && !choices.count) label(parent,spec[field::unit],NSMakeRect(suffixX,4,suffixWidth,18),11,muted)
            .autoresizingMask=NSViewMinXMargin;
        BOOL ranged=low<high && std::max(std::abs(low),std::abs(high))<unbounded;
        auto slider=[NSSlider sliderWithValue:ranged?[spec[field::value] doubleValue]:0
              minValue:ranged?low:0 maxValue:ranged?high:1 target:self action:@selector(slide:)];
        slider.frame=NSMakeRect(pad-2,24,sidebar-2*pad+4,20);
        slider.autoresizingMask=NSViewWidthSizable;
        slider.hidden=!ranged || choices.count;
        if (choices.count) {
            entry.hidden=YES;
            auto choice=[[ChoiceGrid alloc] initWithLabels:choices title:name.stringValue];
            choice.choose=^(NSInteger value){ [owner setDimension:i value:value]; };
            parent.choices=choice;
            [parent addSubview:choice];
            _choices[@(i)]=choice;
        }
        slider.continuous=YES; slider.tag=i;
        slider.controlSize=input ? NSControlSizeRegular : NSControlSizeSmall;
        slider.trackFillColor=color(accent);
        slider.accessibilityLabel=name.stringValue;
        [parent addSubview:slider]; _sliders[@(i)]=slider;
    }
    // Match accessibility traversal to the on-screen order, even when
    // the assembly has hundreds of nodes.
    for (NSView *row in bakeRows) [_tree addSubview:row];
    auto specs=[NSMutableArray array], values=[NSMutableArray array];
    for (NSDictionary *panel in panels) {
        NSArray *readouts=panel[field::readouts];
        NSMutableArray *rows=[NSMutableArray array];
        PlaybackWidgets *column=sides[panel[field::placement] ?: emptyString];
        NSView *tool=native[panel[field::widget] ?: emptyString];
        if (column && tool) [rows addObject:tool];
        for (NSString *key in panel[field::inputs]) if (customRows[key]) [rows addObject:customRows[key]];
        // A panel containing only bake settings disappears in Live.
        if (!rows.count && !readouts.count) continue;
        for (NSDictionary *spec in readouts) {
            auto row=[[Sidebar alloc] initWithFrame:NSMakeRect(0,0,sidebar,metricHeight)];
            auto caption=label(row,spec[field::label],NSMakeRect(pad,metricInset,sidebar-2*pad-metricValueWidth-spacing,statusHeight),
                               metricFont,muted);
            caption.autoresizingMask=NSViewWidthSizable;
            caption.toolTip=spec[field::label];
            auto value=label(row,missingValue,NSMakeRect(sidebar-pad-metricValueWidth,metricInset,metricValueWidth,statusHeight),
                             metricFont,accent);
            value.font=[NSFont monospacedDigitSystemFontOfSize:metricFont weight:NSFontWeightMedium];
            value.autoresizingMask=NSViewMinXMargin;
            value.alignment=NSTextAlignmentRight;
            value.accessibilityLabel=spec[field::label];
            [specs addObject:spec];
            [values addObject:value];
            [rows addObject:row];
        }
        if (column) {
            for (NSView *row in rows) if (row!=tool) [self sizeRow:row width:PlaybackWidgets.panelWidth];
            [column addPanel:panel[field::title] rows:rows];
        } else {
            section(panel[field::title],nil,nil,nullptr);
            for (NSView *row in rows) [_tree addSubview:row];
        }
    }
    _metricSpecs=specs;
    _metricValues=values;
    _interaction.presentMetrics=nil;
    if (specs.count && _interaction.active) {
        _interaction.presentMetrics=^(NSDictionary *sample) { [owner updatePanelMetrics:sample]; };
        [self updatePanelMetrics:[_interaction panelSample]];
    } else [self updatePanelMetrics:_timeline.sample];
    if (inputRows.count) section(inputs,nil,nil,nullptr);
    for (NSView *row in inputRows) [_tree addSubview:row];
    section(assembly,revealIcon,reveal,@selector(showAll:));
    [_tree addSubview:_assembly];
    section(dimensions,resetIcon,reset,@selector(reset:));
    for (NSView *row in parameterRows) [_tree addSubview:row];
    if (!parameterRows.count) {
        auto row=[[Sidebar alloc] initWithFrame:NSMakeRect(0,0,sidebar,parameterRow)];
        label(row,empty,NSMakeRect(pad,0,sidebar-2*pad,24),12,muted).autoresizingMask=NSViewWidthSizable;
        [_tree addSubview:row];
    }
    [self layoutSidebar];
    _scroll.documentView=_tree;
    [self layoutPlaybackPanels];
}
- (void)sizeRow:(NSView *)row width:(CGFloat)width {
    CGFloat height=NSHeight(row.frame);
    if ([row isKindOfClass:ParameterRow.class]) {
        ChoiceGrid *grid=((ParameterRow *)row).choices;
        if (grid) height=ui::parameterRow+[grid layoutWidth:width-2*ui::pad]-ui::choiceLine;
    }
    [row setFrameSize:NSMakeSize(width,height)];
}
- (void)layoutSidebar {
    if (!_tree) return;
    const CGFloat width=NSWidth(_scroll.contentView.bounds) ?: ui::sidebar;
    const CGFloat top=NSMinY(_tree.visibleRect);
    CGFloat y=0, scroll=top;
    for (NSView *row in _tree.subviews) {
        [self sizeRow:row width:width];
        const CGFloat height=NSHeight(row.frame);
        if (NSMinY(row.frame)<=top && top<NSMaxY(row.frame))
            scroll=y+std::min(height,top-NSMinY(row.frame));
        [row setFrameOrigin:NSMakePoint(0,y)];
        y+=height+(row==_assembly ? ui::spacing : 0);
    }
    [_tree setFrameSize:NSMakeSize(width,y+ui::pad)];
    if (_tree.superview) [_tree scrollPoint:NSMakePoint(0,scroll)];
}
- (void)displayError:(NSString *)message {
    _status.stringValue=message;
    _status.toolTip=message;
    _status.textColor=ui::color(ui::error);
}
- (void)configureStudyControls {
    // Continuous setup edits would keep replacing the live solver before
    // it can take a step. A load sweep intentionally solves each position.
    for (NSNumber *index in _sliders) {
        NSDictionary *control=_scene[field::controls][index.integerValue];
        const BOOL live=[control[field::live] boolValue];
        const BOOL load=_timeline.sample[field::load] && [control[field::key] isEqual:field::load];
        const BOOL rebuild=_timeline.live && !live && !load;
        NSSlider *slider=_sliders[index];
        slider.continuous=!rebuild;
        slider.toolTip=_reviewInputs ? (live ? ui::historyEditTip : ui::historySetupTip)
            : _draft ? ui::bakeEditTip : !_timeline.live ? nil
            : rebuild ? ui::rebuildTip : load ? ui::liveLoadTip : ui::liveEditTip;
        _choices[index].toolTip=rebuild && !_reviewInputs ? ui::rebuildChoiceTip : slider.toolTip;
    }
}
- (void)syncBake {
    if (!_draft) return;
    _bakeButton.enabled=!_baking && !_switchingMode;
    _bakeButton.title=_baking ? ui::baking : _solved ? ui::rebake : ui::bake;
    NSDictionary *reference=_baking ?: ui::settings(_scene[field::controls],field::value);
    const BOOL dirty=![_draft isEqualToDictionary:reference];
    _bakeStatus.stringValue=_baking ? (dirty ? ui::pending : ui::computing)
        : !_solved ? ui::draft : dirty ? ui::previous : ui::ready;
    _bakeStatus.textColor=ui::color(dirty && (_solved || _baking) ? ui::error : _solved && !_baking ? ui::resolved : ui::muted);
}
- (void)syncControls {
    [self syncBake];
    auto mode=_timeline.runMode;
    if (!mode.hidden && mode.tag!=NSNotFound) {
        mode.enabled=!_switchingMode && !_baking;
        if (!_switchingMode) mode.selectedSegment=[_scene[field::controls][mode.tag][field::value] integerValue];
    }
    for (NSTextField *entry in _fields.allValues) {
        NSDictionary *control=_scene[field::controls][entry.tag];
        NSNumber *value=_reviewInputs[control[field::key]] ?: _draft[control[field::key]] ?: control[field::value];
        const BOOL editable=!_switchingMode && (!_reviewInputs || [control[field::live] boolValue]);
        entry.enabled=_sliders[@(entry.tag)].enabled=_choices[@(entry.tag)].enabled=editable;
        if (!entry.currentEditor) entry.stringValue=value.stringValue;
        _sliders[@(entry.tag)].doubleValue=value.doubleValue;
        _choices[@(entry.tag)].selectedSegment=value.integerValue;
    }
}
- (void)bake:(id)sender {
    if (!_draft || _baking || _switchingMode) return;
    [_window makeFirstResponder:_view];
    _baking=[_draft copy];
    [self syncControls];
    [_session update:_baking reset:NO solved:YES];
}
- (void)reset:(id)sender {
    if (_switchingMode) return;
    if (_draft) {
        _draft=ui::settings(_scene[field::controls],field::defaultValue);
        [self syncControls];
        return;
    }
    NSDictionary *mode=ui::hasBakeControls(_scene[field::controls]) ? @{field::runMode:@(NSInteger(field::RunMode::Live))} : @{};
    [_session update:mode reset:YES solved:_solved];
}
- (void)setDimension:(NSInteger)index value:(double)value {
    if (_switchingMode) return;
    NSDictionary *spec=_scene[field::controls][index];
    NSString *key=spec[field::key];
    if (!std::isfinite(value) || value<[spec[field::min] doubleValue] || value>[spec[field::max] doubleValue] ||
        ([spec[field::unit] isEqual:ui::discrete] && value!=std::round(value))) {
        [self displayError:ui::invalid];
        [self syncControls];
        return;
    }
    const BOOL mode=[key isEqual:field::runMode];
    if (!mode && _reviewInputs) {
        if (![spec[field::live] boolValue]) { [self syncControls]; [self displayError:ui::historySetupTip]; return; }
        NSNumber *checkpoint=[_timeline beginRestorePlaying:_timeline.playing];
        if (checkpoint) {
            [_session restore:checkpoint values:@{key:@(value)}];
            return;
        }
    }
    if (mode && ui::hasBakeControls(_scene[field::controls])) {
        if (_baking || value==[spec[field::value] doubleValue]) return;
        [_window makeFirstResponder:_view];
        // Entering Baked only loads the design. Returning to Live starts the
        // solver with the edited inputs, even if they were never baked.
        NSMutableDictionary *patch=_draft ? [_draft mutableCopy] : [NSMutableDictionary dictionary];
        patch[key]=@(value);
        _switchingMode=YES;
        [self syncControls];
        [_session update:patch reset:NO solved:value==NSInteger(field::RunMode::Live)];
    } else if (_draft) {
        _draft[key]=@(value);
        [self syncControls];
    } else {
        _fields[@(index)].stringValue=@(value).stringValue;
        [_session update:@{key:@(value)} reset:NO solved:_solved || mode];
    }
}
- (void)enter:(NSTextField *)entry {
    auto scan=[NSScanner scannerWithString:entry.stringValue];
    double value;
    BOOL valid=[scan scanDouble:&value] && scan.isAtEnd;
    [_window makeFirstResponder:_view];
    if (valid) [self setDimension:entry.tag value:value];
    else { [self syncControls]; [self displayError:ui::invalid]; }
}
- (void)slide:(NSSlider *)slider {
    auto value=std::round(slider.doubleValue*ui::precision)/ui::precision;
    if ([_scene[field::controls][slider.tag][field::unit] isEqual:ui::discrete]) value=std::round(value);
    [self setDimension:slider.tag value:std::clamp(value,slider.minValue,slider.maxValue)];
}
- (void)pick:(NSInteger)index {
    if ([_view hiddenPart:index]) [_view toggleHidden:index];
    _view.selection=(_view.selection==index) ? NSNotFound : index;
    [self refreshSelection];
}
- (void)visibility:(NSIndexSet *)indices {
    __block BOOL showAll=NO;
    [indices enumerateIndexesUsingBlock:^(NSUInteger index,BOOL *) {
        if ([self->_view hiddenPart:index]) showAll=YES;
    }];
    [indices enumerateIndexesUsingBlock:^(NSUInteger index,BOOL *) {
        if ([self->_view hiddenPart:index]==showAll) [self->_view toggleHidden:index];
    }];
    [self refreshSelection];
}
- (void)showAll:(id)sender { [_view showAll]; [self refreshSelection]; }
- (void)refreshSelection {
    using namespace ui;
    if (!_scene) return;
    const auto count=[_scene[field::parts] count];
    NSMutableIndexSet *hidden=[NSMutableIndexSet indexSet];
    for (NSUInteger i=0;i<count;++i) if ([_view hiddenPart:i]) [hidden addIndex:i];
    [_assembly refresh:_view.selection hidden:hidden];
    _summary.stringValue=[NSString stringWithFormat:status,(unsigned long)count,[_scene[field::grams] doubleValue]];
    _status.textColor=color(muted);
    if (_view.selection!=NSNotFound) {
        NSInteger i=_view.selection;
        NSDictionary *part=_scene[field::parts][i];
        auto size=[_view dimensions:i];
        _status.stringValue=[NSString stringWithFormat:detail,[part[field::path] componentsJoinedByString:separator],
             [part[field::grams] doubleValue],size.x,size.y,size.z];
    } else if (_timeline.sample) [self displaySample:_timeline.sample];
    else _status.stringValue=hints;
    _status.toolTip=_status.stringValue;
}
- (void)showTools:(NSButton *)sender {
    [_timeline pause];
    auto menu=[[NSMenu alloc] initWithTitle:ui::exportTitle];
    menu.autoenablesItems=NO;
    if (_view.selection==NSNotFound) {
        [menu addItemWithTitle:ui::toolsHint action:nil keyEquivalent:ui::emptyString].enabled=NO;
        [menu addItem:NSMenuItem.separatorItem];
    }
    for (NSDictionary *tool in _scene[field::tools]) {
        auto item=[menu addItemWithTitle:tool[field::label] action:@selector(runTool:) keyEquivalent:ui::emptyString];
        item.representedObject=tool;
        item.target=self;
        item.enabled=![tool[field::scope] isEqual:field::part] || _view.selection!=NSNotFound;
    }
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,NSHeight(sender.bounds)) inView:sender];
}
- (void)runTool:(NSMenuItem *)item {
    if (_timeline.reviewing) { [self displayError:ui::reviewExport]; return; }
    NSDictionary *tool=item.representedObject;
    NSInteger index=_view.selection;
    NSString *stem=_modelPath.lastPathComponent.stringByDeletingPathExtension;
    if ([tool[field::scope] isEqual:field::part]) {
        if (index==NSNotFound) return;
        stem=[_scene[field::parts][index][field::path] componentsJoinedByString:ui::partSeparator];
        stem=[stem stringByReplacingOccurrencesOfString:@"/" withString:ui::partSeparator];
    }
    _status.stringValue=[NSString stringWithFormat:ui::preparing,item.title];
    const NSInteger sample=_timeline.live ? 0 : _timeline.sampleIndex;
    [_session execute:tool[field::toolID] part:index sample:sample pose:_interaction.pose completion:^(NSDictionary *result) {
        [self refreshSelection];
        if (result[field::error]) { [self displayError:result[field::error]]; return; }
        if (result[field::message]) {
            self->_status.stringValue=result[field::message];
            self->_status.toolTip=result[field::message];
            return;
        }
        NSString *ext=tool[field::extension];
        NSData *bytes=[[NSData alloc] initWithBase64EncodedString:result[field::data] options:0];
        if (!ext || !bytes) { [self displayError:ui::invalidTool]; return; }
        NSSavePanel *panel=[NSSavePanel savePanel];
        if (UTType *type=[UTType typeWithFilenameExtension:ext]) panel.allowedContentTypes=@[type];
        panel.nameFieldStringValue=[stem stringByAppendingPathExtension:ext];
        [panel beginSheetModalForWindow:self->_window completionHandler:^(NSModalResponse response) {
            if (response!=NSModalResponseOK) return;
            NSError *error=nil;
            if (![bytes writeToURL:panel.URL options:NSDataWritingAtomic error:&error])
                [self displayError:error.localizedDescription];
            else {
                self->_status.stringValue=[NSString stringWithFormat:ui::saveComplete,panel.URL.lastPathComponent];
                if ([self->_project relativeFile:panel.URL.path]) [self->_project refresh:nil];
            }
        }];
    }];
}
- (BOOL)windowShouldClose:(NSWindow *)sender { return [self closeEditor]; }
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    return [self closeEditor] ? NSTerminateNow : NSTerminateCancel;
}
- (void)applicationWillTerminate:(NSNotification *)notification { [_interaction load:nil]; [_timeline load:nil]; [_session stop]; }
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return YES; }
@end

int main() {
    @autoreleasepool {
        NSApplication *app=[NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        Workspace *workspace=[Workspace new];
        app.delegate=workspace;
        [app run];
    }
    return 0;
}
