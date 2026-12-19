#import "SidebarControls.h"
#import "WorkspaceUI.h"
#include <algorithm>

namespace ui {
constexpr CGFloat gripHeight=36, gripWidth=2, splitLine=1;
constexpr CGFloat choiceGap=4, choicePad=20, choiceFont=12;
NSDictionary<NSString *,NSString *> *const countSuffixes=@{
    @"Pct":@" (%)", @"MilliNm":@" (mN·m)", @"Nm":@" (N·m)", @"Deg":@" (°)", @"Rpm":@" RPM"
};
NSString *const playbackControl=@"playback", *const initialPlayback=@"Default speed";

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

@implementation Sidebar
- (BOOL)isFlipped { return YES; }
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


@interface ChoiceGrid ()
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

@implementation ParameterRow
@end
