#import "PlaybackWidgets.h"
#import "PlaybackControls.h"
#import <QuartzCore/QuartzCore.h>

namespace {
constexpr CGFloat width=256, foldedWidth=148, inset=viewer::transport::inset, gap=8;
constexpr CGFloat centreSpace=224, compactWidth=2*(inset+width)+centreSpace;
constexpr CGFloat headerHeight=34, titleInset=14, titleSize=13, arrowSize=11, rowPadding=4;
constexpr unsigned background=0x252b35, byteMask=255;
constexpr CGFloat rgbScale=1.0/byteMask;
NSString *const openIcon=@"chevron.down", *const closedIcon=@"chevron.right";
NSString *const expand=@"Expand %@", *const collapse=@"Collapse %@";
}

@interface WidgetStack : NSView
@end
@implementation WidgetStack
- (BOOL)isFlipped { return YES; }
@end

@interface WidgetGroup : WidgetStack
@property(nonatomic,strong) NSButton *heading;
@property(nonatomic,strong) WidgetStack *body;
@property(nonatomic) BOOL folded;
@end

@implementation WidgetGroup
- (instancetype)initWithTitle:(NSString *)title rows:(NSArray<NSView *> *)rows {
    if (!(self=[super initWithFrame:NSZeroRect])) return nil;
    self.wantsLayer=YES;
    self.layer.backgroundColor=[NSColor colorWithSRGBRed:(background>>16)*rgbScale
        green:((background>>8)&byteMask)*rgbScale blue:(background&byteMask)*rgbScale alpha:1].CGColor;
    self.layer.cornerRadius=viewer::transport::corner;
    _heading=[NSButton buttonWithTitle:title target:nil action:nullptr];
    _heading.bordered=NO;
    _heading.font=[NSFont systemFontOfSize:titleSize weight:NSFontWeightSemibold];
    _heading.imagePosition=NSImageRight;
    _heading.imageHugsTitle=NO;
    _heading.alignment=NSTextAlignmentLeft;
    _heading.lineBreakMode=NSLineBreakByTruncatingTail;
    [self addSubview:_heading];
    _body=[[WidgetStack alloc] initWithFrame:NSZeroRect];
    [self addSubview:_body];
    for (NSView *row in rows) {
        row.autoresizingMask=NSViewNotSizable;
        [_body addSubview:row];
    }
    return self;
}
- (CGFloat)arrangeAt:(CGFloat)y {
    CGFloat height=0;
    for (NSView *row in _body.subviews) if (!row.hidden) {
        [row setFrameOrigin:NSMakePoint(0,height)];
        height+=NSHeight(row.frame);
    }
    self.hidden=height==0;
    if (self.hidden) return 0;
    _body.hidden=_folded;
    const auto w=_folded ? foldedWidth : width;
    const auto h=headerHeight+(_folded ? 0 : height+rowPadding);
    self.frame=NSMakeRect(0,y,w,h);
    _body.frame=NSMakeRect(0,headerHeight,width,height);
    _heading.frame=NSMakeRect(titleInset,0,w-2*titleInset,headerHeight);
    _heading.toolTip=_heading.accessibilityLabel=[NSString stringWithFormat:_folded ? expand : collapse,_heading.title];
    auto icon=[NSImage imageWithSystemSymbolName:_folded ? closedIcon : openIcon accessibilityDescription:nil];
    _heading.image=[icon imageWithSymbolConfiguration:[NSImageSymbolConfiguration
        configurationWithPointSize:arrowSize weight:NSFontWeightMedium]];
    return h;
}
@end

@implementation PlaybackWidgets {
    WidgetStack *_stack;
    BOOL _right,_compact;
}
+ (CGFloat)panelWidth { return width; }
- (instancetype)initInCanvas:(NSView *)canvas right:(BOOL)right {
    if (!(self=[super initWithFrame:NSZeroRect])) return nil;
    _right=right;
    self.hidden=YES;
    self.drawsBackground=NO;
    self.hasVerticalScroller=YES;
    self.scrollerStyle=NSScrollerStyleOverlay;
    self.autohidesScrollers=YES;
    _stack=[[WidgetStack alloc] initWithFrame:NSZeroRect];
    self.documentView=_stack;
    [canvas addSubview:self];
    return self;
}
- (void)clearPanels {
    for (NSView *group in _stack.subviews.copy) [group removeFromSuperview];
    self.hidden=YES;
    [_stack scrollPoint:NSZeroPoint];
}
- (void)addPanel:(NSString *)title rows:(NSArray<NSView *> *)rows {
    auto group=[[WidgetGroup alloc] initWithTitle:title rows:rows];
    group.folded=_compact;
    group.heading.target=self;
    group.heading.action=@selector(togglePanel:);
    [_stack addSubview:group];
}
- (void)togglePanel:(NSButton *)sender {
    WidgetGroup *group=(WidgetGroup *)sender.superview;
    group.folded=!group.folded;
    if (_resized) _resized();
    [group scrollRectToVisible:group.heading.frame];
}
- (CGFloat)arrangeFrom:(CGFloat)top above:(CGFloat)bottom avoiding:(NSRect)graph {
    const auto canvas=NSWidth(self.superview.bounds);
    const BOOL narrow=canvas<compactWidth;
    CGFloat w=0,y=0;
    for (WidgetGroup *group in _stack.subviews) {
        if (_compact!=narrow) group.folded=narrow;
        const CGFloat h=[group arrangeAt:y];
        if (!h) continue;
        y+=h+gap;
        w=std::max(w,NSWidth(group.frame));
    }
    _compact=narrow;
    self.hidden=!w;
    if (!w) return 0;
    for (NSView *group in _stack.subviews) if (_right)
        [group setFrameOrigin:NSMakePoint(w-NSWidth(group.frame),NSMinY(group.frame))];
    const auto x=_right ? canvas-inset-w : inset;
    const auto content=y-gap;
    // A floating spectrum can be dragged to either edge. Give the column
    // whichever portion of that edge has more space.
    if (NSIntersectsRect(NSMakeRect(x,bottom,w,top-bottom),graph)) {
        if (top-NSMaxY(graph)>=NSMinY(graph)-bottom) bottom=NSMaxY(graph)+gap;
        else top=NSMinY(graph)-gap;
    }
    const CGFloat h=std::min(content,std::max(headerHeight,top-bottom));
    self.frame=NSMakeRect(x,top-h,w,h);
    [_stack setFrameSize:NSMakeSize(w,content)];
    return w+inset+gap;
}
@end
