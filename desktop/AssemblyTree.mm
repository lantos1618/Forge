#import "AssemblyTree.h"
#import "Schema.h"
#include <algorithm>

namespace {
constexpr CGFloat rowHeight=30, inset=10, baseX=21, indent=18, minText=48;
constexpr NSUInteger largeBranch=8;
constexpr CGFloat glyphOffset=18, labelOffset=33, countWidth=40, iconBox=18;
constexpr CGFloat eyeInset=18, eyeSize=28, radius=6, branchGap=8, leafGap=12;
constexpr CGFloat fontSize=12, countSize=11, arrowSize=10, glyphSize=13, eyePointSize=14;
constexpr CGFloat dim=0.49, mutedEye=0.67;
constexpr unsigned text=0xf0f3f7, muted=0xa5b2c4, accent=0x82c5ff, active=0x304865;
constexpr unsigned branch=0x475361, hover=0x282f3b, byte=0xff;
NSString *const folder=@"folder.fill", *const cube=@"cube.fill";
NSString *const openArrow=@"chevron.down", *const shutArrow=@"chevron.right";
NSString *const visible=@"eye", *const invisible=@"eye.slash", *const mixed=@"eye.half.closed";
NSString *const expand=@"Expand %@", *const collapse=@"Collapse %@", *const visibility=@"Show or hide %@";
NSString *const countOnly=@"%lu", *const partial=@"%lu/%lu", *const separator=@"  /  ", *const empty=@"";

NSColor *color(unsigned rgb) {
    return [NSColor colorWithRed:CGFloat(rgb>>16)/byte green:CGFloat((rgb>>8)&byte)/byte
                           blue:CGFloat(rgb&byte)/byte alpha:1];
}
NSImage *symbol(NSString *name, CGFloat size) {
    auto icon=[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    auto config=[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium];
    return [icon imageWithSymbolConfiguration:config];
}
}

// A group stores the worker's part indices, independent of its position in
// the visible list. Collapsing a branch never changes the selection mapping.
@interface AssemblyRow : NSView
@property(nonatomic,copy) NSArray<NSString *> *path;
@property(nonatomic,strong) NSMutableIndexSet *indices;
@property(nonatomic,strong) NSMutableArray<AssemblyRow *> *children;
@property(nonatomic) BOOL expanded;
@property(nonatomic,readonly) CGFloat anchor;
- (void)configure:(AssemblyTree *)tree tag:(NSInteger)tag;
- (void)updateSelection:(NSInteger)selection hidden:(NSIndexSet *)hidden;
@end

@implementation AssemblyRow {
    NSButton *_body, *_eye;
    NSImageView *_disclosure, *_icon;
    NSTextField *_label, *_count;
    BOOL _selected, _hovered;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {
        _children=[NSMutableArray array];
        _indices=[NSMutableIndexSet indexSet];
        _expanded=YES;
    }
    return self;
}

- (void)configure:(AssemblyTree *)tree tag:(NSInteger)tag {
    const BOOL group=_children.count>0;
    const CGFloat eyeX=self.bounds.size.width-eyeInset-eyeSize;
    const CGFloat right=eyeX-(group?countWidth:0);
    const CGFloat limit=std::max(baseX,eyeX-countWidth-minText-labelOffset);
    _anchor=std::min(limit,baseX+(_path.count-1)*indent);
    NSString *fullName=[_path componentsJoinedByString:separator];
    auto icon=[&](CGFloat x) {
        auto image=[[NSImageView alloc] initWithFrame:NSMakeRect(x-iconBox/2,(rowHeight-iconBox)/2,iconBox,iconBox)];
        [self addSubview:image];
        return image;
    };
    _icon=icon(_anchor+glyphOffset);
    _icon.image=symbol(group?folder:cube,glyphSize);
    _label=[NSTextField labelWithString:_path.lastObject];
    _label.font=[NSFont systemFontOfSize:fontSize weight:group?NSFontWeightSemibold:NSFontWeightMedium];
    _label.lineBreakMode=NSLineBreakByTruncatingTail;
    const CGFloat left=_anchor+labelOffset;
    _label.frame=NSMakeRect(left,(rowHeight-iconBox)/2,std::max(0.,right-left),iconBox);
    _label.autoresizingMask=NSViewWidthSizable;
    [self addSubview:_label];
    if (group) {
        _disclosure=icon(_anchor);
        _count=[NSTextField labelWithString:empty];
        _count.font=[NSFont monospacedDigitSystemFontOfSize:countSize weight:NSFontWeightRegular];
        _count.alignment=NSTextAlignmentRight;
        _count.frame=NSMakeRect(right,(rowHeight-iconBox)/2,countWidth,iconBox);
        _count.autoresizingMask=NSViewMinXMargin;
        [self addSubview:_count];
    }
    auto action=[&](NSRect frame,SEL handler, NSString *tip) {
        auto b=[NSButton buttonWithTitle:empty target:tree action:handler];
        b.frame=frame;
        b.bordered=NO;
        b.refusesFirstResponder=YES;
        b.tag=tag;
        b.toolTip=tip;
        b.accessibilityLabel=tip;
        [self addSubview:b];
        return b;
    };
    _body=action(NSMakeRect(inset,0,eyeX-inset,rowHeight),@selector(activateRow:),fullName);
    _body.transparent=YES;
    _body.autoresizingMask=NSViewWidthSizable;
    _eye=action(NSMakeRect(eyeX,(rowHeight-eyeSize)/2,eyeSize,eyeSize),@selector(toggleRow:),
                [NSString stringWithFormat:visibility,fullName]);
    _eye.imagePosition=NSImageOnly;
    _eye.autoresizingMask=NSViewMinXMargin;
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect|NSTrackingMouseEnteredAndExited
        owner:self userInfo:nil]];
}

- (void)mouseEntered:(NSEvent *)event { _hovered=YES; self.needsDisplay=YES; }
- (void)mouseExited:(NSEvent *)event { _hovered=NO; self.needsDisplay=YES; }
- (void)drawRect:(NSRect)dirty {
    if (!_selected && !_hovered) return;
    [color(_selected?active:hover) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,inset,1) xRadius:radius yRadius:radius] fill];
}

- (void)updateSelection:(NSInteger)selection hidden:(NSIndexSet *)hidden {
    const BOOL group=_children.count>0;
    const BOOL contains=selection!=NSNotFound && [_indices containsIndex:selection];
    _selected=contains && (!group || !_expanded);
    const NSUInteger total=_indices.count;
    const NSUInteger shown=hidden.count?[_indices indexesPassingTest:^BOOL(NSUInteger i, BOOL *) {
        return ![hidden containsIndex:i];
    }].count:total;
    const BOOL some=shown && shown<total;
    _icon.contentTintColor=color(group||contains?accent:muted);
    _label.textColor=color(_selected?accent:text);
    _label.alphaValue=_icon.alphaValue=shown?1:dim;
    _eye.contentTintColor=color(some||_selected?accent:muted);
    _eye.alphaValue=shown?1:mutedEye;
    _eye.image=symbol(!shown?invisible:(some?mixed:visible),eyePointSize);
    if (!_eye.image) _eye.image=symbol(visible,eyePointSize);
    if (group) {
        _count.stringValue=some?[NSString stringWithFormat:partial,(unsigned long)shown,(unsigned long)total]
                               :[NSString stringWithFormat:countOnly,(unsigned long)total];
        _count.textColor=color(some?accent:muted);
        _disclosure.image=symbol(_expanded?openArrow:shutArrow,arrowSize);
        _disclosure.contentTintColor=color(contains?accent:muted);
        _body.accessibilityLabel=[NSString stringWithFormat:_expanded?collapse:expand,_body.toolTip];
    }
    self.needsDisplay=YES;
}
@end

@implementation AssemblyTree {
    NSMutableArray<AssemblyRow *> *_rows, *_roots;
    NSInteger _selection;
    NSIndexSet *_hidden;
}
- (BOOL)isFlipped { return YES; }

- (instancetype)initWithWidth:(CGFloat)width parts:(NSArray<NSDictionary *> *)parts {
    if ((self=[super initWithFrame:NSMakeRect(0,0,width,0)])) {
        _rows=[NSMutableArray array];
        _roots=[NSMutableArray array];
        _selection=NSNotFound;
        // Use component arrays as keys. Names may contain path separators.
        NSMutableDictionary<NSArray *,AssemblyRow *> *paths=[NSMutableDictionary dictionary];
        NSUInteger index=0;
        for (NSDictionary *part in parts) {
            NSArray *path=part[field::path];
            auto siblings=_roots;
            for (NSUInteger i=1;i<=path.count;++i) {
                auto key=[path subarrayWithRange:NSMakeRange(0,i)];
                AssemblyRow *row=paths[key];
                if (!row) {
                    row=[[AssemblyRow alloc] initWithFrame:NSMakeRect(0,0,width,rowHeight)];
                    row.autoresizingMask=NSViewWidthSizable;
                    row.path=key;
                    paths[key]=row;
                    [siblings addObject:row];
                    [_rows addObject:row];
                }
                [row.indices addIndex:index];
                siblings=row.children;
            }
            ++index;
        }
        NSInteger tag=0;
        for (AssemblyRow *row in _rows) {
            // Leave room for the controls and moving parts in large assemblies.
            if (row.indices.count>largeBranch) row.expanded=NO;
            [row configure:self tag:tag++];
            [self addSubview:row];
        }
        [self refresh:NSNotFound hidden:[NSIndexSet indexSet]];
        [self reflow];
    }
    return self;
}

- (CGFloat)place:(NSArray<AssemblyRow *> *)rows at:(CGFloat)y visible:(BOOL)show {
    for (AssemblyRow *row in rows) {
        row.hidden=!show;
        if (show) {
            [row setFrameOrigin:NSMakePoint(0,y)];
            y+=rowHeight;
        }
        if (row.children.count) y=[self place:row.children at:y visible:show&&row.expanded];
    }
    return y;
}
- (void)reflow {
    const CGFloat height=[self place:_roots at:0 visible:YES];
    if (height!=self.frame.size.height) {
        [self setFrameSize:NSMakeSize(self.bounds.size.width,height)];
        if (_heightChanged) _heightChanged(height);
    }
    self.needsDisplay=YES;
}

- (void)drawRect:(NSRect)dirty {
    auto path=[NSBezierPath bezierPath];
    for (AssemblyRow *row in _rows) {
        if (row.hidden || !row.expanded || !row.children.count) continue;
        const CGFloat x=row.anchor+0.5;
        [path moveToPoint:NSMakePoint(x,NSMidY(row.frame)+branchGap)];
        [path lineToPoint:NSMakePoint(x,NSMidY(row.children.lastObject.frame)+0.5)];
        for (AssemblyRow *child in row.children) {
            const CGFloat y=NSMidY(child.frame)+0.5;
            const CGFloat end=child.anchor+(child.children.count?-branchGap:glyphOffset-leafGap);
            [path moveToPoint:NSMakePoint(x,y)];
            [path lineToPoint:NSMakePoint(std::max(x,end),y)];
        }
    }
    [color(branch) setStroke];
    [path stroke];
}

- (NSDictionary<NSArray *,NSNumber *> *)expansion {
    auto state=[NSMutableDictionary dictionary];
    for (AssemblyRow *row in _rows) if (row.children.count) state[row.path]=@(row.expanded);
    return state;
}
- (void)setExpansion:(NSDictionary<NSArray *,NSNumber *> *)state {
    if (!state) return;
    for (AssemblyRow *row in _rows) if (row.children.count && state[row.path]) {
        row.expanded=[state[row.path] boolValue];
        [row updateSelection:_selection hidden:_hidden];
    }
    [self reflow];
}
- (void)activateRow:(NSButton *)sender {
    AssemblyRow *row=_rows[sender.tag];
    if (row.children.count) {
        row.expanded=!row.expanded;
        [row updateSelection:_selection hidden:_hidden];
        [self reflow];
    } else if (_pickPart) _pickPart(row.indices.firstIndex);
}
- (void)toggleRow:(NSButton *)sender {
    if (_toggleVisibility) _toggleVisibility([_rows[sender.tag].indices copy]);
}
- (void)refresh:(NSInteger)selected hidden:(NSIndexSet *)hidden {
    if (selected==_selection && [_hidden isEqualToIndexSet:hidden]) return;
    const BOOL changed=selected!=_selection && selected!=NSNotFound;
    _selection=selected;
    _hidden=[hidden copy];
    AssemblyRow *picked=nil;
    for (AssemblyRow *row in _rows) {
        if (changed && [row.indices containsIndex:selected]) {
            if (row.children.count) row.expanded=YES;
            else picked=row;
        }
        [row updateSelection:selected hidden:hidden];
    }
    if (picked) {
        [self reflow];
        [self scrollRectToVisible:picked.frame];
    }
}
@end
