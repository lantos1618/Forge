#pragma once
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include <cmath>

namespace ui {
constexpr CGFloat sidebar=276, editorDefault=430, pad=18, panel=40, inset=16, radius=9;
constexpr auto sideColor=0x1d222b, background=0x151921, widget=0x252b35;
constexpr auto stroke=0x363d49, active=0x304865, accent=0x82c5ff;
constexpr auto text=0xf0f3f7, muted=0xa5b2c4, resolved=0x64d8c2, error=0xffaa8f;
inline NSString *const emptyString=@"", *const settingDescription=@"%@   ·   %@";

inline NSColor *color(unsigned rgb) {
    constexpr CGFloat divisor=255;
    return [NSColor colorWithRed:(rgb>>16)/divisor green:((rgb>>8)&255)/divisor blue:(rgb&255)/divisor alpha:1];
}
inline void fill(NSView *view, unsigned rgb, CGFloat rounding=0) {
    view.wantsLayer=YES;
    view.layer.backgroundColor=color(rgb).CGColor;
    view.layer.cornerRadius=rounding;
}
inline NSTextField *label(NSView *parent, NSString *title, NSRect frame, CGFloat size, unsigned rgb,
                   NSFontWeight weight=NSFontWeightRegular) {
    auto value=[NSTextField labelWithString:title];
    value.font=[NSFont systemFontOfSize:size weight:weight];
    value.textColor=color(rgb);
    value.frame=frame;
    value.lineBreakMode=NSLineBreakByTruncatingTail;
    [parent addSubview:value];
    return value;
}
inline NSImage *symbol(NSString *name, NSString *description, CGFloat size=14) {
    auto icon=[NSImage imageWithSystemSymbolName:name accessibilityDescription:description];
    return [icon imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]];
}
inline NSButton *button(NSView *parent, NSString *icon, NSString *tip, NSRect frame, id target, SEL action) {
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
inline void highlight(NSButton *button, BOOL on) {
    fill(button,on?active:widget,6);
    button.contentTintColor=color(on?accent:text);
}
inline NSView *palette(NSView *parent, CGFloat width, BOOL top) {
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
}
