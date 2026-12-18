#import "CommandPalette.h"
#import "CommandSearch.h"
#import <QuartzCore/QuartzCore.h>
#include <cmath>

namespace {
using viewer::commands::Kind;
constexpr CGFloat width=592, top=62, margin=18, corner=13, inset=8, header=56, footer=38, row=39;
constexpr CGFloat iconSize=17, titleSize=13, detailSize=12, querySize=17, hintSize=11;
constexpr CGFloat titleX=41, keyMargin=14, gap=10, searchX=48, closeWidth=42, closeHeight=24;
constexpr CGFloat stroke=1, shadeOpacity=0.22, shadowRadius=28, shadowOpacity=0.36;
constexpr CGFloat glyphLeft=14, glyphWidth=18, glyphSize=14, hintWidth=260, minTitle=110, maxTitle=260;
constexpr CGFloat textPadding=8;
constexpr NSInteger visibleRows=9;
constexpr unichar escapeKey=0x1b;
constexpr CGFloat alphaScale=255;
constexpr unsigned surface=0x20252e, selected=0x2c4c6b, sky=0x88c6ff, secondary=0xaebcce;
constexpr unsigned primary=0xf1f5fa, line=0x383f4b, borderColor=0x4e5967, buttons=0x343c48;
NSString *const empty=@"", *const placeholder=@"Search commands and project files";
NSString *const resultList=@"Commands and files", *const columnID=@"command", *const cellID=@"result";
NSString *const escape=@"esc", *const dismissTitle=@"Close command palette";
NSString *const findIcon=@"magnifyingglass", *const codeIcon=@"chevron.left.forwardslash.chevron.right";
NSString *const modelIcon=@"cube", *const assetIcon=@"doc", *const fallback=@"command";
NSString *const current=@"Current file", *const reveal=@"Show in Finder";
NSString *const openModel=@"Open model", *const project=@"Project", *const paletteTitle=@"Command Palette";
NSString *const noMatches=@"No matching commands or files", *const loading=@"Looking for project files…";
NSString *const instructions=@"↑ ↓  Navigate      >  Commands      @  Files";
NSString *const run=@"↩  Run command", *const edit=@"↩  Edit source", *const revealHint=@"↩  Show in Finder";
NSString *const modelHint=@"⌘↩  Edit source      ↩  Open model";
NSColor *color(unsigned rgb) {
    return [NSColor colorWithSRGBRed:(rgb>>16)/alphaScale green:((rgb>>8)&255)/alphaScale blue:(rgb&255)/alphaScale alpha:1];
}
NSImage *symbol(NSString *name,CGFloat size) {
    auto image=[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil] ?:
               [NSImage imageWithSystemSymbolName:fallback accessibilityDescription:nil];
    return [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]];
}
NSTextField *label(NSView *parent, CGFloat size, unsigned rgb) {
    auto view=[NSTextField labelWithString:empty];
    view.font=[NSFont systemFontOfSize:size weight:NSFontWeightMedium];
    view.textColor=color(rgb);
    view.lineBreakMode=NSLineBreakByTruncatingMiddle;
    [parent addSubview:view];
    return view;
}
void fill(NSView *view,unsigned rgb) {
    view.wantsLayer=YES;
    view.layer.backgroundColor=color(rgb).CGColor;
}
}

@interface PaletteEntry : NSObject
@property(nonatomic,copy) NSString *title, *group, *icon, *key, *path;
@property(nonatomic,copy) dispatch_block_t run;
@property(nonatomic) PaletteFile kind;
@property(nonatomic) NSInteger score;
@end
@implementation PaletteEntry
@end

@interface PaletteRow : NSTableRowView
@end
@implementation PaletteRow
- (void)drawSelectionInRect:(NSRect)rect {
    [color(selected) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,0,stroke) xRadius:inset yRadius:inset] fill];
}
@end

// Keep focus in the search editor when the user clicks a result.
@interface PaletteTable : NSTableView
@end
@implementation PaletteTable
- (BOOL)acceptsFirstResponder { return NO; }
- (void)mouseDown:(NSEvent *)event {
    const auto index=[self rowAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    if (index<0) return;
    [self selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
    [self sendAction:self.action to:self.target];
}
@end

@interface PaletteCell : NSTableCellView
- (void)configure:(PaletteEntry *)entry;
@end
@implementation PaletteCell {
    NSImageView *_icon;
    NSTextField *_title, *_group, *_key;
}
- (instancetype)init {
    if ((self=[super initWithFrame:NSZeroRect])) {
        self.identifier=cellID;
        _icon=[NSImageView new];
        _icon.contentTintColor=color(sky);
        [self addSubview:_icon];
        _title=label(self,titleSize,primary);
        _group=label(self,detailSize,secondary);
        _key=label(self,detailSize,secondary);
        _key.alignment=NSTextAlignmentRight;
    }
    return self;
}
- (void)configure:(PaletteEntry *)entry {
    _title.stringValue=entry.title;
    _group.stringValue=entry.group;
    _key.stringValue=entry.key ?: empty;
    _icon.image=symbol(entry.icon,glyphSize);
    self.toolTip=entry.path ?: entry.title;
    self.needsLayout=YES;
}
- (void)layout {
    [super layout];
    const CGFloat w=NSWidth(self.bounds), h=NSHeight(self.bounds);
    const CGFloat keyW=std::ceil(_key.intrinsicContentSize.width)+textPadding;
    const CGFloat right=w-keyMargin-keyW;
    const auto titleW=std::min(std::ceil(_title.intrinsicContentSize.width)+textPadding,
        std::clamp(right-titleX-minTitle,minTitle,maxTitle));
    _icon.frame=NSMakeRect(glyphLeft,(h-glyphWidth)/2,glyphWidth,glyphWidth);
    auto place=[&](NSTextField *field,CGFloat x,CGFloat size) {
        const auto height=field.intrinsicContentSize.height;
        field.frame=NSMakeRect(x,std::round((h-height)/2),std::max(CGFloat(0),size),height);
    };
    place(_title,titleX,titleW);
    place(_group,titleX+titleW+gap,right-titleX-titleW-2*gap);
    place(_key,right,keyW);
}
@end

@interface CommandPalette () <NSTableViewDataSource,NSTableViewDelegate,NSTextFieldDelegate>
@end
@implementation CommandPalette {
    NSView *_card, *_divider, *_bottom;
    NSTextField *_query, *_message, *_hints, *_accept;
    NSImageView *_icon;
    NSButton *_close;
    NSScrollView *_scroll;
    PaletteTable *_table;
    NSMutableArray<PaletteEntry *> *_entries, *_results;
    __weak NSResponder *_previous;
    BOOL _ready;
}
- (BOOL)isFlipped { return YES; }
- (instancetype)init {
    if (!(self=[super initWithFrame:NSZeroRect])) return nil;
    _entries=[NSMutableArray array];
    _results=[NSMutableArray array];
    self.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    self.wantsLayer=YES;
    self.layer.backgroundColor=[NSColor.blackColor colorWithAlphaComponent:shadeOpacity].CGColor;
    _card=[NSView new];
    fill(_card,surface);
    _card.layer.cornerRadius=corner;
    _card.layer.borderWidth=stroke;
    _card.layer.borderColor=color(borderColor).CGColor;
    _card.layer.shadowColor=NSColor.blackColor.CGColor;
    _card.layer.shadowRadius=shadowRadius;
    _card.layer.shadowOpacity=shadowOpacity;
    [self addSubview:_card];
    _icon=[NSImageView imageViewWithImage:symbol(findIcon,iconSize)];
    _icon.contentTintColor=color(sky);
    [_card addSubview:_icon];
    _query=[NSTextField new];
    _query.bordered=NO;
    _query.drawsBackground=NO;
    _query.focusRingType=NSFocusRingTypeNone;
    _query.placeholderString=placeholder;
    _query.accessibilityLabel=paletteTitle;
    _query.font=[NSFont systemFontOfSize:querySize];
    _query.textColor=color(primary);
    _query.delegate=self;
    [_card addSubview:_query];
    _close=[NSButton buttonWithTitle:escape target:self action:@selector(close:)];
    _close.bordered=NO;
    _close.font=[NSFont systemFontOfSize:hintSize weight:NSFontWeightMedium];
    _close.contentTintColor=color(secondary);
    _close.toolTip=_close.accessibilityLabel=dismissTitle;
    fill(_close,buttons);
    _close.layer.cornerRadius=corner/2;
    [_card addSubview:_close];
    _scroll=[NSScrollView new];
    _scroll.drawsBackground=NO;
    _scroll.hasVerticalScroller=YES;
    _scroll.scrollerStyle=NSScrollerStyleOverlay;
    _table=[[PaletteTable alloc] initWithFrame:NSMakeRect(0,0,width-2*inset,row)];
    _table.style=NSTableViewStylePlain;
    _table.headerView=nil;
    _table.backgroundColor=NSColor.clearColor;
    _table.focusRingType=NSFocusRingTypeNone;
    _table.intercellSpacing=NSZeroSize;
    _table.rowHeight=row;
    _table.accessibilityLabel=resultList;
    _table.allowsMultipleSelection=NO;
    _table.columnAutoresizingStyle=NSTableViewUniformColumnAutoresizingStyle;
    auto column=[[NSTableColumn alloc] initWithIdentifier:columnID];
    column.width=NSWidth(_table.bounds);
    [_table addTableColumn:column];
    _table.dataSource=self;
    _table.delegate=self;
    _table.target=self;
    _table.action=@selector(accept:);
    _scroll.documentView=_table;
    [_card addSubview:_scroll];
    _message=label(_card,titleSize,secondary);
    _message.alignment=NSTextAlignmentCenter;
    _hints=label(_card,hintSize,secondary);
    _hints.stringValue=instructions;
    _accept=label(_card,hintSize,sky);
    _accept.alignment=NSTextAlignmentRight;
    _divider=[NSView new]; _bottom=[NSView new];
    for (NSView *v in @[_divider,_bottom]) { fill(v,line); [_card addSubview:v]; }
    return self;
}
- (void)layout {
    [super layout];
    const auto w=std::min(width,NSWidth(self.bounds)-2*margin);
    const auto capacity=std::max<NSInteger>(1,std::floor((NSHeight(self.bounds)-top-header-footer-2*inset-margin)/row));
    const auto rows=std::clamp<NSInteger>(_results.count,1,std::min(visibleRows,capacity));
    const auto listHeight=row*rows, h=header+listHeight+2*inset+footer;
    _card.frame=NSMakeRect(std::round((NSWidth(self.bounds)-w)/2),top,w,h);
    _icon.frame=NSMakeRect(margin,h-header+(header-iconSize)/2,iconSize,iconSize);
    const auto textH=std::ceil(_query.intrinsicContentSize.height);
    _query.frame=NSMakeRect(searchX,h-header+std::round((header-textH)/2),w-searchX-2*margin-closeWidth,textH);
    _close.frame=NSMakeRect(w-margin-closeWidth,h-header+(header-closeHeight)/2,closeWidth,closeHeight);
    _divider.frame=NSMakeRect(0,h-header,w,stroke);
    _scroll.frame=NSMakeRect(inset,footer+inset,w-2*inset,listHeight);
    _table.tableColumns.firstObject.width=NSWidth(_scroll.contentView.bounds);
    _message.frame=_scroll.frame;
    _bottom.frame=NSMakeRect(0,footer,w,stroke);
    const CGFloat y=std::round((footer-_hints.intrinsicContentSize.height)/2);
    _hints.frame=NSMakeRect(margin,y,hintWidth,footer-2*y);
    _accept.frame=NSMakeRect(margin+hintWidth,y,w-2*margin-hintWidth,footer-2*y);
}
- (void)addAction:(NSString *)title group:(NSString *)group icon:(NSString *)icon
         shortcut:(NSString *)key run:(dispatch_block_t)run {
    PaletteEntry *item=[PaletteEntry new];
    item.title=title; item.group=group; item.icon=icon; item.key=key; item.run=run;
    [_entries addObject:item];
}
- (void)addFile:(NSString *)relative kind:(PaletteFile)kind {
    PaletteEntry *item=[PaletteEntry new];
    item.path=relative; item.kind=kind;
    item.title=relative.lastPathComponent;
    auto parent=relative.stringByDeletingLastPathComponent;
    item.group=parent.length ? parent : project;
    item.key=kind==PaletteFile::Asset ? reveal : kind==PaletteFile::Current ? current : openModel;
    item.icon=kind==PaletteFile::Asset ? assetIcon : kind==PaletteFile::Current ? codeIcon : modelIcon;
    [_entries addObject:item];
}
- (void)presentInWindow:(NSWindow *)window {
    NSView *parent=window.contentView;
    _previous=window.firstResponder;
    if ([_previous isKindOfClass:NSTextView.class] && [(NSTextView *)_previous isFieldEditor]) {
        id field=[(NSTextView *)_previous delegate];
        _previous=[field isKindOfClass:NSControl.class] ? field : nil;
    }
    self.frame=parent.bounds;
    [parent addSubview:self];
    [self filter:NO];
    [self layoutSubtreeIfNeeded];
    [window makeFirstResponder:_query];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(resigned:) name:NSWindowDidResignKeyNotification object:window];
}
- (void)filesReady {
    _ready=YES;
    [self filter:YES];
}
- (void)dismiss {
    if (!self.superview) return;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    auto window=self.window;
    NSResponder *previous=_previous;
    if ([previous isKindOfClass:NSView.class] && [(NSView *)previous window]!=window) previous=nil;
    [window makeFirstResponder:previous];
    [self removeFromSuperview];
    [_entries removeAllObjects];
    [_results removeAllObjects];
    self.openFile=nil;
}
- (void)resigned:(NSNotification *)note { [self dismiss]; }
- (void)close:(id)sender { [self dismiss]; }
- (void)mouseDown:(NSEvent *)event {
    if (!NSPointInRect([self convertPoint:event.locationInWindow fromView:nil],_card.frame)) [self dismiss];
}
- (void)controlTextDidChange:(NSNotification *)notification { [self filter:NO]; }
- (void)filter:(BOOL)preserve {
    const auto index=_table.selectedRow;
    auto old=preserve && index>=0 && index<(NSInteger)_results.count ? _results[index] : nil;
    const viewer::commands::Query query(_query.stringValue);
    [_results removeAllObjects];
    for (PaletteEntry *item in _entries) {
        item.score=query.score(item.title,item.group,item.path ? Kind::File : Kind::Action);
        if (item.score>=0) [_results addObject:item];
    }
    [_results sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(PaletteEntry *a,PaletteEntry *b) {
        return a.score==b.score ? NSOrderedSame : a.score>b.score ? NSOrderedAscending : NSOrderedDescending;
    }];
    [_table reloadData];
    _message.hidden=_results.count>0;
    _message.stringValue=_ready ? noMatches : loading;
    _scroll.hidden=!_results.count;
    self.needsLayout=YES;
    // Arriving files can change the highest match while the user is typing.
    const auto keep=old && _query.stringValue.length==0 ? [_results indexOfObjectIdenticalTo:old] : NSNotFound;
    [self select:keep==NSNotFound ? 0 : keep];
}
- (void)select:(NSInteger)index {
    if (!_results.count) { _accept.stringValue=empty; return; }
    index=std::clamp<NSInteger>(index,0,_results.count-1);
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
    [_table scrollRowToVisible:index];
    auto item=_results[index];
    _accept.stringValue=!item.path ? run : item.kind==PaletteFile::Model ? modelHint :
        item.kind==PaletteFile::Current ? edit : revealHint;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return _results.count; }
- (NSTableRowView *)tableView:(NSTableView *)table rowViewForRow:(NSInteger)index { return [PaletteRow new]; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)index {
    PaletteCell *cell=[table makeViewWithIdentifier:cellID owner:self] ?: [PaletteCell new];
    [cell configure:_results[index]];
    return cell;
}
- (void)accept:(id)sender { [self execute:NO]; }
- (void)execute:(BOOL)alternate {
    const auto i=_table.selectedRow;
    if (i<0 || i>=(NSInteger)_results.count) return;
    auto item=_results[i];
    auto openFile=self.openFile;
    [self dismiss];
    if (item.run) item.run();
    else if (openFile) openFile(item.path,item.kind==PaletteFile::Current || (alternate && item.kind==PaletteFile::Model));
}
- (BOOL)handleKey:(NSEvent *)event {
    NSString *key=event.charactersIgnoringModifiers;
    if (key.length!=1) return NO;
    const BOOL command=event.modifierFlags & NSEventModifierFlagCommand;
    const auto c=[key characterAtIndex:0];
    if (c==NSCarriageReturnCharacter || c==NSEnterCharacter) [self execute:command];
    else if (c==escapeKey) [self dismiss];
    else if (c==NSUpArrowFunctionKey || c==NSBackTabCharacter) [self select:_table.selectedRow-1];
    else if (c==NSDownArrowFunctionKey || c==NSTabCharacter) [self select:_table.selectedRow+1];
    else if (c==NSPageUpFunctionKey) [self select:_table.selectedRow-visibleRows];
    else if (c==NSPageDownFunctionKey) [self select:_table.selectedRow+visibleRows];
    else return NO;
    return YES;
}
@end
