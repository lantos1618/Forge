#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "ModelSession.h"
#import "AssemblyTree.h"
#import "ProjectTree.h"
#import "MotionBar.h"
#import "Schema.h"
#import "Viewport.h"
#import "SourceEditor.h"
#import "Interaction.h"
#import "PressureBar.h"
#import "WaveStudy.h"
#include <cmath>

// The window only knows the worker schema. Every part, control and optional
// motion result comes from the selected TypeScript factory.
namespace ui {
constexpr CGFloat width=1280, height=814, minWidth=920, minHeight=590;
constexpr CGFloat sidebar=276, pad=18, header=68, footer=36, panel=40, inset=16;
constexpr CGFloat materialRow=20, materialFont=12, hardwareSpace=212;
constexpr CGFloat statusHeight=20, studyHeight=32;
constexpr CGFloat parameterRow=54, titleRow=39, toolbarWidth=604, poseWidth=188, liveWidth=558;
constexpr CGFloat welcomeWidth=367, welcomeHeight=82, welcomeTop=44, welcomeBottom=17;
constexpr CGFloat fieldWidth=76, spacing=8, actionSize=28, radius=9;
constexpr CGFloat stressLabelWidth=320, stressButtonWidth=94, legendWidth=75;
constexpr unsigned stressBlue=0x205be8, stressCyan=0x00c9d8, stressYellow=0xffdc40, stressRed=0xef3835;
constexpr double precision=1000, unbounded=1e12;
constexpr float mmPerMetre=1000;
constexpr double squareMmPerMetre=1e6, pascalPerMPa=1e6;

constexpr auto sideColor=0x1d222b, background=0x151921, widget=0x252b35;
constexpr auto stroke=0x363d49, active=0x304865, accent=0x82c5ff;
constexpr auto text=0xf0f3f7, muted=0xa5b2c4, resolved=0x64d8c2, error=0xffaa8f;
NSString *const name=@"Forge", *const title=@"Forge   /   %@", *const demo=@"ts/examples/lever.ts";
NSString *const projectTitle=@"Forge   /   %@   /   %@", *const openProject=@"Open Project…";
NSString *const trustProject=@"Choose a project folder. Forge uses Node.js to run the TypeScript models you open.";
NSString *const noModel=@"Choose a design", *const chooseFile=@"Double-click a .ts model in Project or press Return.";
NSString *const badModel=@"Choose an existing .ts model inside the project.";
constexpr NSUInteger argumentProject=1, argumentModel=2;
NSString *const enclosure=@"ts/examples/enclosure.ts", *const leverTitle=@"Lever", *const enclosureTitle=@"Enclosure";
NSString *const flexure=@"ts/examples/flexure.ts", *const flexureTitle=@"Flexure", *const bending=@"Bend stress";
NSString *const arm=@"ts/examples/loaded-arm.ts", *const armTitle=@"Loaded arm";
NSString *const pneumatic=@"ts/examples/pneumatic.ts", *const pneumaticTitle=@"Air piston";
NSString *const valve=@"ts/examples/qev.ts", *const valveTitle=@"Quick exhaust valve";
NSString *const supplyKey=@"s", *const ventKey=@"v";
NSString *const heated=@"ts/examples/power-stroke.ts", *const heatedTitle=@"Power stroke (heat input)";
NSString *const engine=@"ts/examples/engine.ts", *const engineTitle=@"Four-stroke engine";
NSString *const disk=@"ts/examples/burst-disk.ts", *const diskTitle=@"Burst disk";
NSString *const waveTitle=@"Reactive wave benchmark…";
NSString *const code=@"Code", *const editSource=@"Edit model source   ⌘E";
NSString *const drag=@"Drag a part", *const resetPose=@"Reset mechanism   R", *const mechanism=@"mechanism";
NSString *const heat=@"Wire stress", *const zeroStress=@"0", *const yieldLabel=@"Yield";
NSString *const heatTip=@"Colour each coil by estimated von Mises stress from zero to material yield. R clears peak stress.";
NSString *const bendTip=@"Colour each flexure segment by estimated bending stress relative to material yield. R clears peak stress.";
NSString *const discrete=@"count", *const integerTip=@"Enter a whole number between %g and %g";
NSString *const load=@"Resolving geometry…", *const opening=@"Open TypeScript model…", *const refresh=@"Reload from disk";
NSString *const trust=@"Open a trusted TypeScript model. Forge executes this file with Node.js.";
NSString *const ts=@"ts", *const reset=@"Reset dimensions", *const home=@"Fit visible parts   ⌘0";
NSString *const grid=@"Toggle grid   G", *const edges=@"Toggle feature edges   E", *const reveal=@"Show all parts";
NSString *const assembly=@"Assembly", *const dimensions=@"Parameters";
NSString *const empty=@"No editable dimensions", *const separator=@"  /  ";
NSString *const status=@"%lu solids    ·    %.3f g", *const detail=@"%@    ·    %.3f g    ·    %.2f × %.2f × %.2f mm";
NSString *const motion=@"%.3f mm    ·    %.3f m/s    ·    Spring %.2f N    ·    Stop %.2f N    ·    Peak %.2f N";
NSString *const engineStatus=@"%@ %.0f°%@  ·  %.2f bar abs  ·  %.0f K  ·  %.0f rpm\nTorque %.2f N·m  ·  Piston %.2f mm  ·  %.2f m/s";
NSString *const ignition=@"  ·  Spark";
NSString *const diskStatus=@"%.2f bar abs  ·  Max Z %.2f mm  ·  Max %.1f m/s  ·  Peak %.1f MPa\n%ld split edges  ·  %ld rim releases  ·  %.2f mm² open";
NSString *const armStatus=@"Load ↓ %.1f N   ·   Tip %.3f mm   ·   Peak %.1f MPa   ·   Yield %.1f MPa";
NSString *const hints=@"Drag to orbit     ⇧ drag to pan     Scroll or pinch to zoom";
NSString *const initial=@"Design", *const study=@"Motion";
NSString *const poseHelp=@"Open the study in the selected run mode.";
NSString *const numeric=@"Enter a value between %g and %g %@", *const invalid=@"Enter a valid value within its range.";
NSString *const openIcon=@"folder", *const reloadIcon=@"arrow.clockwise", *const fitIcon=@"arrow.up.left.and.arrow.down.right";
NSString *const edgeIcon=@"cube", *const gridIcon=@"grid", *const resetIcon=@"arrow.counterclockwise";
NSString *const revealIcon=@"eye", *const exportTitle=@"Tools", *const toolsIcon=@"chevron.down";
NSString *const saveComplete=@"Saved %@", *const toolsHint=@"Select a solid for part tools";
NSString *const preparing=@"Preparing %@…", *const invalidTool=@"Invalid tool result";
NSString *const partSeparator=@"-";
NSString *const brandIcon=@"cube.transparent", *const hardware=@"Metal view   ·   %@", *const stop=@"Quit Forge";
NSString *const file=@"File", *const edit=@"Edit", *const close=@"Close window", *const select=@"Select All";
NSString *const copy=@"Copy", *const paste=@"Paste", *const cut=@"Cut", *const undo=@"Undo";
NSString *const slash=@"-", *const emptyString=@"";
NSString *const fitKey=@"f", *const gridKey=@"g", *const edgeKey=@"e";
NSString *const hideKey=@"h", *const openKey=@"o", *const reloadKey=@"r", *const zeroKey=@"0", *const closeKey=@"w";
NSString *const quitKey=@"q", *const copyKey=@"c", *const pasteKey=@"v", *const cutKey=@"x", *const undoKey=@"z", *const allKey=@"a";
NSArray<NSString *> *const views=@[@"Iso",@"Top",@"Front",@"Right"];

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
NSString *readable(NSString *key) {
    if (!key.length) return key;
    auto s=[NSMutableString stringWithString:[[key substringToIndex:1] uppercaseString]];
    for (NSUInteger i=1;i<key.length;++i) {
        unichar c=[key characterAtIndex:i];
        if (c>='A' && c<='Z') [s appendString:@" "];
        [s appendString:[key substringWithRange:NSMakeRange(i,1)]];
    }
    return s;
}
}

@interface Sidebar : NSView
@end
@implementation Sidebar
- (BOOL)isFlipped { return YES; }
@end

@interface Workspace : NSObject<NSApplicationDelegate,NSMenuItemValidation>
@end
@implementation Workspace {
    NSWindow *_window;
    Viewport *_view;
    ModelSession *_session;
    NSString *_modelPath;
    NSDictionary *_scene;
    BOOL _first, _solved;
    NSTextField *_fileName, *_status, *_summary, *_material, *_gpu;
    NSScrollView *_scroll;
    ProjectTree *_project;
    NSView *_welcome;
    NSButton *_editorButton;
    Sidebar *_tree;
    AssemblyTree *_assembly;
    NSString *_assemblyPath;
    NSMutableDictionary<NSString *,NSDictionary *> *_expansion;
    Sidebar *_parameters;
    NSMutableArray<NSButton *> *_cameras, *_poses;
    NSButton *_tools;
    NSMutableArray<NSSlider *> *_sliders;
    NSMutableArray<NSTextField *> *_fields;
    NSMutableDictionary<NSNumber *,NSSegmentedControl *> *_choices;
    NSView *_wirePanel;
    NSButton *_heat;
    NSView *_poseControls;
    MotionBar *_timeline;
    Interaction *_interaction;
    WaveStudy *_wave;
    NSMutableSet<SourceEditor *> *_editors;
    NSButton *_edgeButton, *_gridButton;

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
    NSDictionary *examples=@{demo:leverTitle,flexure:flexureTitle,arm:armTitle,enclosure:enclosureTitle,
        pneumatic:pneumaticTitle,valve:valveTitle,heated:heatedTitle,engine:engineTitle,disk:diskTitle};
    for (NSString *path in @[demo,flexure,arm,pneumatic,valve,heated,engine,disk,enclosure]) {
        auto example=[document addItemWithTitle:examples[path]
                                         action:@selector(example:) keyEquivalent:emptyString];
        example.target=self;
        example.representedObject=path;
    }
    [document addItemWithTitle:waveTitle action:@selector(showWave:) keyEquivalent:emptyString].target=self;
    [document addItem:NSMenuItem.separatorItem];
    [document addItemWithTitle:home action:@selector(fit:) keyEquivalent:zeroKey].target=self;
    [document addItemWithTitle:ui::close action:@selector(performClose:) keyEquivalent:closeKey];
    auto editMenu=add(edit);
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
    _editors=[NSMutableSet set];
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
    side.autoresizingMask=NSViewHeightSizable;
    fill(side,sideColor);
    [root addSubview:side];
    auto logo=[NSImageView imageViewWithImage:symbol(brandIcon,name,26)];
    logo.frame=NSMakeRect(pad,16,32,34);
    logo.contentTintColor=color(accent);
    [side addSubview:logo];
    label(side,name,NSMakeRect(60,13,135,21),16,text,NSFontWeightSemibold);
    _fileName=label(side,emptyString,NSMakeRect(60,35,130,19),12,muted);
    button(side,openIcon,opening,NSMakeRect(195,19,actionSize,actionSize),self,@selector(openModel:));
    button(side,reloadIcon,refresh,NSMakeRect(229,19,actionSize,actionSize),self,@selector(reload:));
    _scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,header,sidebar,frame.size.height-header-footer)];
    _scroll.drawsBackground=NO;
    _scroll.autoresizingMask=NSViewHeightSizable;
    _scroll.hasVerticalScroller=YES;
    _scroll.scrollerStyle=NSScrollerStyleOverlay;
    [side addSubview:_scroll];
    __weak Workspace *owner=self;
    _project=[[ProjectTree alloc] initWithWidth:sidebar];
    [_project setFrameOrigin:NSMakePoint(0,header)];
    _project.chooseProject=^{ [owner openProject:nil]; };
    _project.openModel=^(NSString *relative){ [owner loadRelative:relative]; };
    _project.editSource=^(NSString *relative){ [owner editRelative:relative]; };
    _project.reportError=^(NSString *message){ [owner displayError:message]; };
    _project.heightChanged=^(CGFloat h){ [owner resizeProject:h]; };
    [side addSubview:_project];
    _summary=label(side,emptyString,NSMakeRect(pad,frame.size.height-footer+9,sidebar-2*pad,20),12,muted,NSFontWeightMedium);
    _summary.autoresizingMask=NSViewMinYMargin;
    _material=label(side,emptyString,NSOffsetRect(_summary.frame,0,-materialRow),materialFont,accent,NSFontWeightMedium);
    _material.autoresizingMask=NSViewMinYMargin;
    _material.hidden=YES;
    CGFloat area=frame.size.width-sidebar;
    auto canvas=[[NSView alloc] initWithFrame:NSMakeRect(sidebar,footer,area,frame.size.height-footer)];
    canvas.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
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
    [self addToolbar:canvas];
    _status=label(root,load,NSMakeRect(sidebar+pad,(footer-statusHeight)/2,area-hardwareSpace,statusHeight),12,muted);
    _status.autoresizingMask=NSViewWidthSizable;
    _gpu=label(root,[NSString stringWithFormat:hardware,_view.device.name],NSMakeRect(frame.size.width-192,8,175,20),12,resolved,NSFontWeightMedium);
    _gpu.alignment=NSTextAlignmentRight;
    _gpu.autoresizingMask=NSViewMinXMargin;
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
    auto bar=palette(canvas,toolbarWidth,YES);
    _cameras=[NSMutableArray array];
    CGFloat x=6;
    for (NSString *label in views) {
        auto item=button(bar,nil,label,NSMakeRect(x,5,68,30),self,@selector(orient:));
        item.tag=_cameras.count;
        [_cameras addObject:item];
        x+=68;
    }
    [self markCamera:0];
    _edgeButton=button(bar,edgeIcon,edges,NSMakeRect(289,5,38,30),self,@selector(toggleEdges:));
    _gridButton=button(bar,gridIcon,grid,NSMakeRect(333,5,38,30),self,@selector(toggleGrid:));
    button(bar,fitIcon,home,NSMakeRect(379,5,38,30),self,@selector(fit:));
    _tools=button(bar,nil,exportTitle,NSMakeRect(427,5,99,30),self,@selector(showTools:));
    _tools.image=symbol(toolsIcon,exportTitle,10);
    _tools.imagePosition=NSImageRight;
    _tools.enabled=NO;
    highlight(_tools,YES);
    _editorButton=button(bar,nil,code,NSMakeRect(532,5,66,30),self,@selector(editSource:));
    _editorButton.toolTip=editSource;
    highlight(_editorButton,NO);
    highlight(_edgeButton,YES); highlight(_gridButton,YES);
    _poseControls=palette(canvas,poseWidth,NO);
    _poses=[NSMutableArray array];
    for (NSString *caption in @[initial,study]) {
        auto item=button(_poseControls,nil,caption,NSMakeRect(5+_poses.count*89,5,89,30),self,@selector(changePose:));
        item.tag=_poses.count;
        if (item.tag) item.toolTip=poseHelp;
        [_poses addObject:item];
    }
    _poseControls.hidden=YES;
    auto live=palette(canvas,liveWidth,NO);
    live.hidden=YES;
    auto liveTitle=label(live,drag,NSMakeRect(14,11,94,19),13,accent,NSFontWeightSemibold);
    auto readout=label(live,emptyString,NSMakeRect(111,11,403,18),12,text);
    readout.font=[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
    readout.alignment=NSTextAlignmentCenter;
    _interaction=[[Interaction alloc] initWithViewport:_view readout:readout title:liveTitle];
    _wirePanel=palette(canvas,liveWidth,NO);
    [_wirePanel setFrameOrigin:NSMakePoint(_wirePanel.frame.origin.x,NSMaxY(live.frame)+spacing)];
    _wirePanel.hidden=YES;
    _heat=button(_wirePanel,nil,heat,NSMakeRect(5,5,stressButtonWidth,30),self,@selector(toggleWireStress:));
    _heat.toolTip=heatTip;
    _view.showStress=YES;
    highlight(_heat,_view.showStress);
    auto stresses=label(_wirePanel,emptyString,NSMakeRect(stressButtonWidth+spacing,11,stressLabelWidth,18),12,text);
    stresses.font=readout.font;
    stresses.alignment=NSTextAlignmentCenter;
    _interaction.wireReadout=stresses;
    auto gasPanel=palette(canvas,liveWidth,NO);
    _interaction.pressureBar=[[PressureBar alloc] initWithPanel:gasPanel viewport:_view];
    auto legend=[CAGradientLayer layer];
    const CGFloat left=stressButtonWidth+spacing+stressLabelWidth;
    legend.frame=NSMakeRect(left+14,17,legendWidth,6);
    legend.cornerRadius=3;
    legend.startPoint=CGPointMake(0,0.5);
    legend.endPoint=CGPointMake(1,0.5);
    legend.colors=@[(id)color(stressBlue).CGColor,(id)color(stressCyan).CGColor,
                    (id)color(stressYellow).CGColor,(id)color(stressRed).CGColor];
    [_wirePanel.layer addSublayer:legend];
    label(_wirePanel,zeroStress,NSMakeRect(left,11,13,17),11,muted);
    label(_wirePanel,yieldLabel,NSMakeRect(left+legendWidth+19,11,38,17),11,muted);
    button(live,resetIcon,resetPose,NSMakeRect(liveWidth-actionSize-7,6,actionSize,actionSize),_interaction,@selector(reset:));
    _timeline=[[MotionBar alloc] initInCanvas:canvas];
    __weak Workspace *owner=self;
    _timeline.design=^{ [owner changePose:nil]; };
    _timeline.edit=^(NSInteger index,double value) { [owner setDimension:index value:value]; };
    _timeline.seek=^(NSDictionary *sample) { [owner displaySample:sample]; };
    _timeline.advance=^BOOL(double milliseconds,double audioRate) {
        Workspace *workspace=owner;
        return workspace && [workspace->_session advanceMilliseconds:milliseconds audioRate:audioRate];
    };
    _timeline.restart=^{
        Workspace *workspace=owner;
        if (workspace) [workspace->_session update:@{} reset:NO solved:YES];
    };
}

- (void)toggleWireStress:(NSButton *)sender {
    _view.showStress=!_view.showStress;
    ui::highlight(sender,_view.showStress);
}
- (void)displaySample:(NSDictionary *)sample {
    _status.textColor=ui::color(ui::muted);
    _view.showStudyVectors=_timeline.vectors;
    _view.studyVectors=sample[field::vectors];
    _view.studyGas=_timeline.gas ? sample[field::gas] : nil;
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
        _status.stringValue=[NSString stringWithFormat:ui::engineStatus,sample[field::stroke],
            [sample[field::angle] doubleValue],[sample[field::spark] boolValue] ? ui::ignition : ui::emptyString,
            [sample[field::pressure] doubleValue],
            [sample[field::temperature] doubleValue],[sample[field::rpm] doubleValue],
            [sample[field::torque] doubleValue],[sample[field::mm] doubleValue],[sample[field::velocity] doubleValue]];
    } else if (NSDictionary *item=sample[field::replacement]) {
        NSArray *solids=_scene[field::parts];
        for (NSUInteger i=0;i<solids.count;++i) {
            if ([solids[i][field::path] isEqual:item[field::path]]) {
                [_view replacePart:item atIndex:i];
                break;
            }
        }
        const double stress=[sample[field::stress] doubleValue]/ui::pascalPerMPa;
        if (NSNumber *load=sample[field::load]) {
            _status.stringValue=[NSString stringWithFormat:ui::armStatus,load.doubleValue,
                [sample[field::mm] doubleValue],stress,[sample[field::yieldStress] doubleValue]/ui::pascalPerMPa];
        } else {
            _status.stringValue=[NSString stringWithFormat:ui::diskStatus,[sample[field::pressure] doubleValue],
                [sample[field::mm] doubleValue],[sample[field::maxSpeed] doubleValue],stress,
                [sample[field::torn] integerValue],[sample[field::sheared] integerValue],
                [sample[field::opening] doubleValue]*ui::squareMmPerMetre];
        }
    } else {
        NSArray *axis=_scene[field::motion][field::axis];
        const simd_float3 guide={[axis[0] floatValue],[axis[1] floatValue],[axis[2] floatValue]};
        [_view applySlideOffset:guide*[sample[field::mm] floatValue]];
        _status.stringValue=[NSString stringWithFormat:ui::motion,[sample[field::mm] doubleValue],
            [sample[field::velocity] doubleValue],[sample[field::spring] doubleValue],
            [sample[field::stop] doubleValue],[sample[field::peak] doubleValue]];
    }
    _status.toolTip=_status.stringValue;
}

- (BOOL)handleKey:(NSEvent *)e {
    using namespace ui;
    if (!_window.keyWindow || [_project ownsFocus:_window.firstResponder] || [_window.firstResponder isKindOfClass:NSTextView.class] ||
        e.modifierFlags & (NSEventModifierFlagCommand|NSEventModifierFlagControl|NSEventModifierFlagOption)) return NO;
    if ([_timeline handleKey:e]) return YES;
    if ([_interaction handleKey:e]) return YES;
    auto k=e.charactersIgnoringModifiers.lowercaseString;
    if (e.keyCode==53) { [_view cancelGrab]; _view.selection=NSNotFound; [self refreshSelection]; }
    else if ([k isEqual:reloadKey] && _interaction.active) [_interaction reset:nil];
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

    for (NSButton *b in _cameras) ui::highlight(b,b.tag==selected);
}
- (void)orient:(NSButton *)sender {
    [self markCamera:sender.tag];
    [_view orient:static_cast<viewer::View>(sender.tag)];
}
- (void)fit:(id)sender { [_view fitSelection:NO]; }
- (void)toggleEdges:(id)sender { _view.showEdges=!_view.showEdges; ui::highlight(_edgeButton,_view.showEdges); }
- (void)toggleGrid:(id)sender { _view.showGrid=!_view.showGrid; ui::highlight(_gridButton,_view.showGrid); }
- (void)changePose:(NSButton *)sender {
    [_timeline pause];
    _solved=sender.tag!=0;
    [_session update:@{} reset:NO solved:_solved];
}
- (void)showWave:(id)sender {
    if (!_wave) _wave=[[WaveStudy alloc] init];
    [_wave showWindow:sender];
}
- (void)example:(NSMenuItem *)item {
    auto example=[NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:item.representedObject];
    if ([_project openFolder:example.URLByDeletingLastPathComponent.path]) [self loadRelative:example.lastPathComponent];
}
- (SourceEditor *)currentEditor {
    for (SourceEditor *editor in _editors) if ([editor.path isEqual:_modelPath]) return editor;
    return nil;
}
- (void)editorClosed:(NSNotification *)note {
    [NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowWillCloseNotification object:note.object];
    for (SourceEditor *editor in _editors.allObjects)
        if (editor.window==note.object) [_editors removeObject:editor];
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
    // Keep pressure and temperature visible even at minimum window width.
    NSArray *samples=scene[field::motion][field::samples];
    const BOOL detailed=samples.firstObject[field::pressure]!=nil && samples.firstObject[field::load]==nil;
    const CGFloat height=detailed ? ui::studyHeight : ui::statusHeight;
    _status.usesSingleLineMode=!detailed;
    _status.maximumNumberOfLines=detailed ? 2 : 1;
    _status.lineBreakMode=detailed ? NSLineBreakByWordWrapping : NSLineBreakByTruncatingTail;
    _status.frame=NSMakeRect(ui::sidebar+ui::pad,(ui::footer-height)/2,
                             _status.superview.bounds.size.width-ui::sidebar-ui::hardwareSpace,height);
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
    _modelPath=path;
    [_window makeFirstResponder:_view];
    [self reload:nil];
}
- (void)indicateModel:(NSString *)relative {
    [_project showModel:relative];
    _fileName.stringValue=_modelPath.lastPathComponent ?: _project.root.lastPathComponent ?: ui::emptyString;
    _fileName.toolTip=_modelPath ?: _project.root;
    _window.representedURL=_fileName.toolTip ? [NSURL fileURLWithPath:_fileName.toolTip] : nil;
    _window.title=relative ? [NSString stringWithFormat:ui::projectTitle,_project.root.lastPathComponent,relative]
                           : [NSString stringWithFormat:ui::title,_project.root.lastPathComponent];
    _welcome.hidden=relative!=nil;
    _editorButton.enabled=relative!=nil;
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action==@selector(editSource:)) return _modelPath!=nil;
    return YES;
}
- (void)editSource:(id)sender { if (_modelPath) [self editRelative:_project.activeFile]; }
- (void)editRelative:(NSString *)relative {
    NSString *file=[_project resolveModel:relative];
    if (!file) { [self displayError:ui::badModel]; return; }
    for (SourceEditor *editor in _editors)
        if ([editor.path isEqual:file]) { [editor showWindow:nil]; return; }
    __weak Workspace *owner=self;
    NSString *root=_project.root;
    const BOOL entry=[_modelPath isEqual:file];
    auto editor=[[SourceEditor alloc] initWithPath:file saved:^(NSString *path) {
        Workspace *workspace=owner;
        if (!workspace) return;
        auto project=workspace->_project;
        if (entry || [workspace->_modelPath isEqual:file]) {
            if ([project openFolder:root]) [workspace loadRelative:[project relativeFile:path]];
        } else if ([project.root isEqual:root]) {
            // A helper opened for editing is never run as an entry point.
            [project refresh:nil];
            if (workspace->_modelPath) [workspace reload:nil];
        }
    }];
    [_editors addObject:editor];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(editorClosed:)
                                              name:NSWindowWillCloseNotification object:editor.window];
    [editor showWindow:nil];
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
    if (!_window.isVisible) [_window orderFront:nil];
    NSString *relative=[_project relativeFile:_modelPath];
    if (_modelPath && ![[_project resolveModel:relative] isEqual:_modelPath]) {
        [self displayError:ui::badModel];
        return;
    }
    [_interaction load:nil];
    _wirePanel.hidden=YES;
    [_session stop];
    _session=nil;
    [_timeline load:nil];
    _tools.enabled=NO;
    _poseControls.hidden=YES;
    _scene=nil;
    [self updateFooter:nil];
    _scroll.documentView=nil;
    _tree=nil;
    if (_assembly) _expansion[_assemblyPath]=_assembly.expansion;
    _assembly=nil;
    _assemblyPath=nil;
    _parameters=nil;
    _fields=nil;
    _sliders=nil;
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

- (void)receive:(NSDictionary *)scene {
    if (scene[field::error]) {
        [_timeline pause];
        _solved=_scene[field::motion]!=nil;
        [self displayError:scene[field::error]];
        [[self currentEditor] showModelError:scene[field::error]];
        [self syncControls];
        return;
    }
    if (NSDictionary *sample=scene[field::sample]) {
        [_timeline updateLive:sample done:[scene[field::done] boolValue]];
        return;
    }
    [self updateFooter:scene];
    const BOOL changed=_first || ![[_scene[field::parts] valueForKey:field::path] isEqual:[scene[field::parts] valueForKey:field::path]]
        || ![[_scene[field::controls] valueForKey:field::key] isEqual:[scene[field::controls] valueForKey:field::key]];
    if (!changed && [_interaction updateLiveFrom:_scene[ui::mechanism] to:scene[ui::mechanism]]) {
        _scene=scene;
        [self syncControls];
        return;
    }
    _scene=scene;
    _solved=scene[field::motion]!=nil;
    [_view load:scene fit:changed];
    [_interaction load:scene[ui::mechanism]];
    _wirePanel.hidden=!_interaction.active || !_interaction.hasStress;
    NSView *gasPanel=_interaction.pressureBar.panel;
    const CGFloat row=_wirePanel.hidden?1:2;
    const auto transportHeight=_interaction.active ? Interaction.transportHeight : 0;
    [gasPanel setFrameOrigin:NSMakePoint(gasPanel.frame.origin.x,ui::inset+transportHeight+row*(ui::panel+ui::spacing))];
    const auto bottom=gasPanel.hidden ? (_wirePanel.hidden ? ui::inset+transportHeight+ui::panel : NSMaxY(_wirePanel.frame))
                                      : NSMaxY(gasPanel.frame);
    _view.fitInsets=NSEdgeInsetsMake(ui::inset+ui::panel,0,bottom,0);
    const BOOL hasCoils=[scene[ui::mechanism][field::coils] count]>0;
    _heat.title=hasCoils?ui::heat:ui::bending;
    _heat.toolTip=hasCoils?ui::heatTip:ui::bendTip;
    if (_first) {
        const auto initialView=gasPanel.hidden && !scene[field::motion][field::bodies] ? viewer::View::Iso : viewer::View::Front;
        [self orient:_cameras[static_cast<NSInteger>(initialView)]];
    }
    if (changed) [self buildSidebar];
    _first=NO;
    _tools.enabled=[scene[field::tools] count]>0;
    [_timeline loadMotion:scene[field::motion] controls:scene[field::controls]];
    _poseControls.hidden=_solved || ![scene[field::hasPhysics] boolValue];
    for (NSButton *b in _poses) ui::highlight(b,b.tag==_solved);
    [self syncControls];
    [self refreshSelection];
}
- (void)buildSidebar {
    using namespace ui;
    _sliders=[NSMutableArray array]; _fields=[NSMutableArray array];
    _choices=[NSMutableDictionary dictionary];
    NSArray *solids=_scene[field::parts], *controls=_scene[field::controls];
    if (_assembly) _expansion[_assemblyPath]=_assembly.expansion;
    _assemblyPath=_modelPath;
    _assembly=[[AssemblyTree alloc] initWithWidth:sidebar parts:solids];
    _assembly.expansion=_expansion[_assemblyPath];
    _tree=[[Sidebar alloc] initWithFrame:NSMakeRect(0,0,sidebar,0)];
    _parameters=[[Sidebar alloc] initWithFrame:NSMakeRect(0,0,sidebar,
        titleRow+std::max<NSUInteger>(1,controls.count)*parameterRow+pad)];
    __weak Workspace *owner=self;
    _assembly.pickPart=^(NSInteger i) { [owner pick:i]; };
    _assembly.toggleVisibility=^(NSIndexSet *indices) { [owner visibility:indices]; };
    _assembly.heightChanged=^(CGFloat h) { [owner resizeSidebar:h]; };
    [_assembly setFrameOrigin:NSMakePoint(0,titleRow)];
    [_tree addSubview:_assembly];
    [_tree addSubview:_parameters];
    [self resizeSidebar:_assembly.frame.size.height];
    _scroll.documentView=_tree;
    auto section=[&](NSView *parent,NSString *caption,NSString *icon,NSString *tip,SEL action) {
        const CGFloat y=0;
        auto border=[[NSView alloc] initWithFrame:NSMakeRect(pad,y,sidebar-2*pad,1)];
        fill(border,stroke);
        [parent addSubview:border];
        label(parent,caption,NSMakeRect(pad,y+10,169,20),13,text,NSFontWeightSemibold);
        button(parent,icon,tip,NSMakeRect(sidebar-pad-actionSize,y+5,actionSize,actionSize),self,action);
    };
    section(_tree,assembly,revealIcon,reveal,@selector(showAll:));
    section(_parameters,dimensions,resetIcon,reset,@selector(reset:));
    CGFloat y=titleRow;
    if (!controls.count) label(_parameters,empty,NSMakeRect(pad,y,sidebar-2*pad,24),12,muted);
    for (NSDictionary *spec in controls) {
        const NSInteger i=_fields.count;
        NSString *key=spec[field::key];
        NSArray *choices=spec[field::options];
        const BOOL integer=[spec[field::unit] isEqual:discrete];
        const auto low=[spec[field::min] doubleValue], high=[spec[field::max] doubleValue];
        auto name=label(_parameters,readable(key),NSMakeRect(pad,y+3,131,19),12,text,NSFontWeightMedium);
        name.toolTip=key;
        auto entry=[[NSTextField alloc] initWithFrame:NSMakeRect(151,y,fieldWidth,24)];
        entry.target=self; entry.action=@selector(enter:); entry.tag=i;
        entry.alignment=NSTextAlignmentRight;
        entry.font=[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
        entry.bezelStyle=NSTextFieldRoundedBezel;
        entry.toolTip=integer ? [NSString stringWithFormat:integerTip,low,high]
                              : [NSString stringWithFormat:numeric,low,high,spec[field::unit]];
        entry.accessibilityLabel=key;
        [_parameters addSubview:entry]; [_fields addObject:entry];
        if (!integer && !choices.count) label(_parameters,spec[field::unit],NSMakeRect(233,y+4,29,18),11,muted);
        BOOL ranged=low<high && std::max(std::abs(low),std::abs(high))<unbounded;
        auto slider=[NSSlider sliderWithValue:ranged?[spec[field::value] doubleValue]:0
              minValue:ranged?low:0 maxValue:ranged?high:1 target:self action:@selector(slide:)];
        slider.frame=NSMakeRect(pad-2,y+24,sidebar-2*pad+4,20);
        slider.hidden=!ranged || choices.count;
        if (choices.count) {
            entry.hidden=YES;
            auto choice=[NSSegmentedControl segmentedControlWithLabels:choices trackingMode:NSSegmentSwitchTrackingSelectOne
                target:self action:@selector(choose:)];
            choice.tag=i;
            choice.frame=NSMakeRect(pad,y+23,sidebar-2*pad,25);
            choice.segmentDistribution=NSSegmentDistributionFillEqually;
            choice.accessibilityLabel=key;
            [_parameters addSubview:choice];
            _choices[@(i)]=choice;
        }
        slider.continuous=YES; slider.tag=i;
        slider.controlSize=NSControlSizeSmall;
        slider.trackFillColor=color(accent);
        slider.accessibilityLabel=key;
        [_parameters addSubview:slider]; [_sliders addObject:slider];
        y+=parameterRow;
    }
}
- (void)resizeSidebar:(CGFloat)height {
    const auto y=ui::titleRow+height+ui::spacing;
    [_parameters setFrameOrigin:NSMakePoint(0,y)];
    [_tree setFrameSize:NSMakeSize(ui::sidebar,y+_parameters.frame.size.height)];
}
- (void)displayError:(NSString *)message {
    _status.stringValue=message;
    _status.toolTip=message;
    _status.textColor=ui::color(ui::error);
}
- (void)syncControls {
    for (NSTextField *entry in _fields) {
        NSDictionary *control=_scene[field::controls][entry.tag];
        NSNumber *value=control[field::value];
        if (!entry.currentEditor) entry.stringValue=value.stringValue;
        _sliders[entry.tag].doubleValue=value.doubleValue;
        _choices[@(entry.tag)].selectedSegment=value.integerValue;
    }
}
- (void)reset:(id)sender {
    [_timeline pause];
    [_session update:@{} reset:YES solved:_solved];
}
- (void)setDimension:(NSInteger)index value:(double)value {
    NSDictionary *spec=_scene[field::controls][index];
    NSString *key=spec[field::key];
    if (!std::isfinite(value) || value<[spec[field::min] doubleValue] || value>[spec[field::max] doubleValue] ||
        ([spec[field::unit] isEqual:ui::discrete] && value!=std::round(value))) {
        [self displayError:ui::invalid];
        [self syncControls];
        return;
    }
    _fields[index].stringValue=@(value).stringValue;
    [_timeline pause];
    [_session update:@{key:@(value)} reset:NO solved:_solved || [key isEqual:field::runMode]];
}
- (void)enter:(NSTextField *)entry {
    auto scan=[NSScanner scannerWithString:entry.stringValue];
    double value;
    BOOL valid=[scan scanDouble:&value] && scan.isAtEnd;
    [_window makeFirstResponder:_view];
    if (valid) [self setDimension:entry.tag value:value];
    else { [self syncControls]; [self displayError:ui::invalid]; }
}
- (void)choose:(NSSegmentedControl *)sender {
    [self setDimension:sender.tag value:sender.selectedSegment];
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
    NSDictionary *tool=item.representedObject;
    NSInteger index=_view.selection;
    NSString *stem=_modelPath.lastPathComponent.stringByDeletingPathExtension;
    if ([tool[field::scope] isEqual:field::part]) {
        if (index==NSNotFound) return;
        stem=[_scene[field::parts][index][field::path] componentsJoinedByString:ui::partSeparator];
        stem=[stem stringByReplacingOccurrencesOfString:@"/" withString:ui::partSeparator];
    }
    _status.stringValue=[NSString stringWithFormat:ui::preparing,item.title];
    [_session execute:tool[field::toolID] part:index sample:_timeline.sampleIndex pose:_interaction.pose completion:^(NSDictionary *result) {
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
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    for (SourceEditor *editor in _editors.allObjects) if (editor.isDirty) {
        [editor showWindow:nil];
        [editor.window performClose:nil];
        if ([_editors containsObject:editor]) return NSTerminateCancel;
    }
    return NSTerminateNow;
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
