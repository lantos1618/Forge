#import "ProjectTree.h"
#include <algorithm>

namespace {
constexpr CGFloat header=38, rowHeight=26, indent=15, inset=10, pad=18, gap=7;
constexpr CGFloat nameX=89, actionSize=26, labelHeight=18, iconWidth=16;
constexpr CGFloat textSize=12, titleSize=13, chevronSize=10, glyphSize=13;
constexpr CGFloat accentRed=0.51, accentGreen=0.77, accentBlue=1;
constexpr NSInteger visibleRows=6;
NSString *const project=@"Project", *const empty=@"", *const ts=@"ts", *const declaration=@".d.ts";
NSString *const parent=@"..", *const dependencies=@"node_modules", *const hidden=@".";
NSString *const choose=@"Open project folder   ⇧⌘O", *const refreshHint=@"Refresh project files";
NSString *const expand=@"Show project files", *const collapse=@"Hide project files";
NSString *const openTitle=@"Open Model", *const edit=@"Edit Source…", *const reveal=@"Reveal in Finder";
NSString *const fileHint=@"%@\nDouble-click or press Return to run with Node.js.";
NSString *const assetHint=@"%@\nDouble-click to reveal in Finder.";
NSString *const emptyHint=@"This folder is empty", *const unavailable=@"Cannot read folder";
NSString *const rowID=@"ProjectFile", *const itemKey=@"NSObject", *const escaped=@"Unavailable model in project";
NSString *const missingFile=@"Unavailable file in project";
NSString *const expandIcon=@"chevron.right", *const collapseIcon=@"chevron.down";
NSString *const openIcon=@"folder.badge.plus", *const refreshIcon=@"arrow.clockwise";
NSString *const folderIcon=@"folder.fill", *const modelIcon=@"chevron.left.forwardslash.chevron.right";
NSString *const documentIcon=@"doc", *const activeIcon=@"cube.fill";
NSArray<NSURLResourceKey> *const listingKeys=@[NSURLIsDirectoryKey,NSURLIsRegularFileKey,NSURLIsSymbolicLinkKey,
                                              NSURLIsPackageKey,NSURLIsHiddenKey];
using DirectoryCache=NSDictionary<NSString *,NSArray<NSURL *> *>;
using CommandFilesReply=void (^)(NSArray<NSString *> *);

NSImage *symbol(NSString *name,CGFloat size) {
    auto icon=[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    return [icon imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]];
}
BOOL isSource(NSString *path) {
    return [path.pathExtension.lowercaseString isEqual:ts] && ![path.lowercaseString hasSuffix:declaration];
}
BOOL skipped(NSString *component) {
    return [component hasPrefix:hidden] || [component isEqual:dependencies];
}
NSString *canonical(NSString *path) {
    return path.stringByStandardizingPath.stringByResolvingSymlinksInPath;
}
BOOL allowedEntry(NSURL *entry) {
    if (skipped(entry.lastPathComponent)) return NO;
    auto info=[entry resourceValuesForKeys:listingKeys error:nil];
    if ([info[NSURLIsSymbolicLinkKey] boolValue] || [info[NSURLIsPackageKey] boolValue] ||
        [info[NSURLIsHiddenKey] boolValue]) return NO;
    return [info[NSURLIsRegularFileKey] boolValue] || [info[NSURLIsDirectoryKey] boolValue];
}
NSArray<NSURL *> *listFolder(NSString *path,NSError **error) {
    auto url=[NSURL fileURLWithPath:path isDirectory:YES];
    auto files=[NSFileManager.defaultManager contentsOfDirectoryAtURL:url includingPropertiesForKeys:listingKeys
                        options:NSDirectoryEnumerationSkipsHiddenFiles error:error];
    if (!files) return nil;
    auto sorted=[NSMutableArray<NSURL *> array];
    for (NSURL *entry in files) if (allowedEntry(entry)) [sorted addObject:entry];
    [sorted sortUsingComparator:^NSComparisonResult(NSURL *a,NSURL *b) {
        if (a.hasDirectoryPath!=b.hasDirectoryPath) return a.hasDirectoryPath?NSOrderedAscending:NSOrderedDescending;
        return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
    }];
    return sorted;
}

// Read directory metadata only. The worker gets a snapshot of the listings
// already fetched by the outline and never touches AppKit or the live cache.
void collectFiles(NSString *root,NSString *path,NSString *prefix,DirectoryCache *cached,NSMutableArray<NSString *> *files) {
    @autoreleasepool {
        NSArray<NSURL *> *entries=cached[path];
        if (!entries) {
            // A collapsed folder cached by its parent may have become a link.
            if (![canonical(path) isEqual:[root stringByAppendingPathComponent:prefix]]) return;
            entries=listFolder(path,nil);
        }
        for (NSURL *entry in entries) {
            auto relative=[prefix stringByAppendingPathComponent:entry.lastPathComponent];
            if (entry.hasDirectoryPath) collectFiles(root,entry.path,relative,cached,files);
            else [files addObject:relative];
        }
    }
}
NSArray<NSString *> *indexFiles(NSString *root,DirectoryCache *cached) {
    auto files=[NSMutableArray<NSString *> array];
    if (root) collectFiles(root,root,empty,cached,files);
    return [files copy];
}
}

// Arrow keys and type-ahead select without executing a file. Running a
// TypeScript entry point always takes an explicit user action.
@interface ProjectOutline : NSOutlineView
@end
@implementation ProjectOutline
- (void)keyDown:(NSEvent *)event {
    const auto key=event.charactersIgnoringModifiers;
    if (key.length==1 && ([key characterAtIndex:0]==NSCarriageReturnCharacter ||
                          [key characterAtIndex:0]==NSEnterCharacter)) {
        [self sendAction:self.doubleAction to:self.target];
        return;
    }
    [super keyDown:event];
}
- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSInteger row=[self rowAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    if (row<0) return nil;
    [self selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    return self.menu;
}
@end

@interface ProjectTree () <NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuItemValidation>
@end
@implementation ProjectTree {
    ProjectOutline *_outline;
    NSScrollView *_scroll;
    NSTextField *_name, *_empty;
    NSButton *_fold;
    BOOL _collapsed;
    NSMutableDictionary<NSString *,NSArray<NSURL *> *> *_entries;
    NSMutableDictionary<NSString *,NSMutableSet<NSString *> *> *_expanded;
    NSArray<NSString *> *_commandFiles;
    NSMutableArray<CommandFilesReply> *_pendingFiles;
}
- (BOOL)isFlipped { return YES; }
- (instancetype)initWithWidth:(CGFloat)width {
    if (!(self=[super initWithFrame:NSMakeRect(0,0,width,header)])) return nil;
    _entries=[NSMutableDictionary dictionary];
    _expanded=[NSMutableDictionary dictionary];
    auto control=[&](CGFloat left,CGFloat w,NSString *image,NSString *tip,SEL action) {
        auto button=[NSButton buttonWithTitle:empty target:self action:action];
        button.frame=NSMakeRect(left,(header-actionSize)/2,w,actionSize);
        button.bordered=NO;
        button.image=symbol(image,glyphSize);
        button.contentTintColor=NSColor.secondaryLabelColor;
        button.refusesFirstResponder=YES;
        button.toolTip=button.accessibilityLabel=tip;
        [self addSubview:button];
        return button;
    };
    const CGFloat actions=width-pad-2*actionSize;
    control(actions,actionSize,openIcon,choose,@selector(choose:)).autoresizingMask=NSViewMinXMargin;
    control(actions+actionSize,actionSize,refreshIcon,refreshHint,@selector(refresh:)).autoresizingMask=NSViewMinXMargin;
    auto label=[&](CGFloat left,CGFloat top,CGFloat w,NSString *title) {
        auto text=[NSTextField labelWithString:title];
        text.frame=NSMakeRect(left,top,w,labelHeight);
        text.lineBreakMode=NSLineBreakByTruncatingMiddle;
        text.font=[NSFont systemFontOfSize:textSize];
        text.textColor=NSColor.secondaryLabelColor;
        text.autoresizingMask=NSViewWidthSizable;
        [self addSubview:text];
        return text;
    };
    _fold=control(indent,actions-indent,collapseIcon,collapse,@selector(fold:));
    _fold.autoresizingMask=NSViewWidthSizable;
    _fold.imagePosition=NSImageLeading;
    _fold.alignment=NSTextAlignmentLeft;
    _fold.image=symbol(collapseIcon,chevronSize);
    _fold.title=project;
    _fold.font=[NSFont systemFontOfSize:titleSize weight:NSFontWeightSemibold];
    _fold.contentTintColor=NSColor.labelColor;
    _name=label(nameX,(header-labelHeight)/2,actions-nameX-gap,empty);
    _empty=label(pad,header,width-2*pad,emptyHint);
    _empty.hidden=YES;
    _scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(inset,header,width-2*inset,rowHeight*visibleRows)];
    _scroll.autoresizingMask=NSViewWidthSizable;
    _scroll.hasVerticalScroller=YES;
    _scroll.scrollerStyle=NSScrollerStyleOverlay;
    _scroll.drawsBackground=NO;
    _outline=[[ProjectOutline alloc] initWithFrame:_scroll.contentView.bounds];
    _outline.autoresizingMask=NSViewWidthSizable;
    auto column=[[NSTableColumn alloc] initWithIdentifier:rowID];
    column.resizingMask=NSTableColumnAutoresizingMask;
    column.width=_scroll.contentSize.width;
    [_outline addTableColumn:column];
    _outline.outlineTableColumn=column;
    _outline.headerView=nil;
    _outline.style=NSTableViewStyleFullWidth;
    _outline.indentationPerLevel=indent;
    _outline.intercellSpacing=NSZeroSize;
    _outline.rowHeight=rowHeight;
    _outline.backgroundColor=NSColor.clearColor;
    _outline.focusRingType=NSFocusRingTypeNone;
    _outline.target=self;
    _outline.doubleAction=@selector(activate:);
    _outline.delegate=self;
    _outline.dataSource=self;
    _outline.accessibilityLabel=project;
    _outline.menu=[[NSMenu alloc] initWithTitle:project];
    auto action=[&](NSString *title,SEL command) {
        [_outline.menu addItemWithTitle:title action:command keyEquivalent:empty].target=self;
    };
    action(openTitle,@selector(activate:));
    action(edit,@selector(edit:));
    action(reveal,@selector(reveal:));
    _scroll.documentView=_outline;
    [self addSubview:_scroll];
    return self;
}

- (BOOL)ownsFocus:(NSResponder *)responder { return responder==_outline; }
- (void)choose:(id)sender { if (_chooseProject) _chooseProject(); }
- (void)fold:(id)sender {
    _collapsed=!_collapsed;
    _fold.image=symbol(_collapsed?expandIcon:collapseIcon,chevronSize);
    _fold.toolTip=_fold.accessibilityLabel=_collapsed?expand:collapse;
    [self resize];
}
- (void)resize {
    const NSInteger count=_outline.numberOfRows;
    const CGFloat rows=std::clamp(count,NSInteger(1),visibleRows)*rowHeight;
    _empty.hidden=_collapsed || count;
    _scroll.hidden=_collapsed || !count;
    [_scroll setFrameSize:NSMakeSize(_scroll.frame.size.width,rows)];
    const CGFloat height=header+(_collapsed?0:rows+gap);
    if (height==self.frame.size.height) return;
    [self setFrameSize:NSMakeSize(self.frame.size.width,height)];
    if (_heightChanged) _heightChanged(height);
}

// List one directory on demand. Never recursively visit a repository,
// traverse links or evaluate a module while populating the outline.
- (NSArray<NSURL *> *)children:(NSString *)path error:(NSError **)error {
    if (_entries[path]) return _entries[path];
    auto files=listFolder(path,error);
    if (files) _entries[path]=files;
    return files;
}
- (BOOL)openFolder:(NSString *)path {
    NSString *next=canonical(path);
    if (!next.length) return NO;
    NSError *error=nil;
    auto previous=_entries;
    _entries=[NSMutableDictionary dictionary];
    NSArray *contents=[self children:next error:&error];
    if (!contents) {
        _entries=previous;
        if (_reportError) _reportError(error.localizedDescription ?: unavailable);
        return NO;
    }
    const BOOL changed=![_root isEqual:next];
    _root=[next copy];
    _commandFiles=nil;
    _pendingFiles=nil;
    if (!_expanded[_root]) _expanded[_root]=[NSMutableSet set];
    _name.stringValue=_root.lastPathComponent;
    _name.toolTip=_root;
    if (changed) {
        _activeFile=nil;
        [_outline deselectAll:nil];
        if (_collapsed) [self fold:nil];
    }
    [_outline reloadData];
    for (NSInteger row=0;row<_outline.numberOfRows;++row) {
        NSURL *item=[_outline itemAtRow:row];
        if (item.hasDirectoryPath && [_expanded[_root] containsObject:item.path]) [_outline expandItem:item];
    }
    [self resize];
    return YES;
}
- (void)refresh:(id)sender {
    if (_root && [self openFolder:_root] && _activeFile) [self showModel:_activeFile];
}
- (NSString *)relativeFile:(NSString *)absolute {
    if (!_root || !absolute.isAbsolutePath) return nil;
    NSArray *components=canonical(absolute).pathComponents, *base=_root.pathComponents;
    if (components.count<=base.count || ![[components subarrayWithRange:NSMakeRange(0,base.count)] isEqual:base]) return nil;
    NSArray *rest=[components subarrayWithRange:NSMakeRange(base.count,components.count-base.count)];
    for (NSString *component in rest) if (skipped(component)) return nil;
    return [NSString pathWithComponents:rest];
}
- (NSString *)resolveFile:(NSString *)relative {
    if (!_root || !relative.length || relative.isAbsolutePath || [relative.pathComponents containsObject:parent]) return nil;
    NSString *full=[_root stringByAppendingPathComponent:relative];
    if (![[self relativeFile:full] isEqual:relative]) return nil;
    NSDictionary *attrs=[NSFileManager.defaultManager attributesOfItemAtPath:full error:nil];
    return [attrs[NSFileType] isEqual:NSFileTypeRegular] ? full : nil;
}
- (NSString *)resolveModel:(NSString *)relative {
    return isSource(relative) ? [self resolveFile:relative] : nil;
}
- (NSArray<NSString *> *)commandFiles {
    if (!_commandFiles) _commandFiles=indexFiles(_root,_entries);
    return _commandFiles;
}
- (void)requestCommandFiles:(CommandFilesReply)completion {
    if (_commandFiles || !_root) { completion(self.commandFiles); return; }
    if (_pendingFiles) { [_pendingFiles addObject:completion]; return; }
    _pendingFiles=[NSMutableArray arrayWithObject:completion];
    auto pending=_pendingFiles;
    NSString *root=_root;
    DirectoryCache *cached=[_entries copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        auto files=indexFiles(root,cached);
        dispatch_async(dispatch_get_main_queue(),^{
            if (self->_pendingFiles==pending) {
                self->_commandFiles=files;
                self->_pendingFiles=nil;
            }
            for (CommandFilesReply reply in pending) reply(self->_commandFiles==files ? files : @[]);
        });
    });
}
- (BOOL)isModelFile:(NSString *)relative { return isSource(relative); }
- (void)openCommandFile:(NSString *)relative {
    // Directory entries can be moved or replaced while the palette is open.
    NSString *full=[_commandFiles containsObject:relative] ? [self resolveFile:relative] : nil;
    if (!full) {
        if (_reportError) _reportError(missingFile);
        return;
    }
    if (isSource(relative)) {
        if (_openModel) _openModel(relative);
    } else [self revealURL:[NSURL fileURLWithPath:full isDirectory:NO]];
}
- (void)showModel:(NSString *)relative {
    _activeFile=[relative copy];
    NSString *path=_root;
    NSInteger row=-1;
    for (NSString *component in relative.pathComponents) {
        NSURL *match=nil;
        for (NSURL *entry in [self children:path error:nil])
            if ([entry.lastPathComponent isEqual:component]) { match=entry; break; }
        if (!match) { row=-1; break; }
        if (match.hasDirectoryPath) [_outline expandItem:match];
        row=[_outline rowForItem:match];
        path=match.path;
    }
    [_outline reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0,_outline.numberOfRows)]
                       columnIndexes:[NSIndexSet indexSetWithIndex:0]];
    if (row>=0) {
        [_outline selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
        [_outline scrollRowToVisible:row];
    } else [_outline deselectAll:nil];
}
- (NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(NSURL *)item {
    if (!_root) return 0;
    return [self children:item?item.path:_root error:nil].count;
}
- (id)outlineView:(NSOutlineView *)view child:(NSInteger)i ofItem:(NSURL *)item {
    return [self children:item?item.path:_root error:nil][i];
}
- (BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(NSURL *)item { return item.hasDirectoryPath; }
- (BOOL)outlineView:(NSOutlineView *)view shouldExpandItem:(NSURL *)item {
    NSError *error=nil;
    if ([self children:item.path error:&error]) return YES;
    if (_reportError) _reportError(error.localizedDescription ?: unavailable);
    return NO;
}
- (void)outlineViewItemDidExpand:(NSNotification *)note {
    NSURL *item=note.userInfo[itemKey];
    [_expanded[_root] addObject:item.path];
    [self resize];
}
- (void)outlineViewItemDidCollapse:(NSNotification *)note {
    NSURL *item=note.userInfo[itemKey];
    [_expanded[_root] removeObject:item.path];
    [self resize];
}
- (id)outlineView:(NSOutlineView *)outline objectValueForTableColumn:(NSTableColumn *)column byItem:(NSURL *)item {
    return item.lastPathComponent;
}
- (NSView *)outlineView:(NSOutlineView *)view viewForTableColumn:(NSTableColumn *)column item:(NSURL *)item {
    NSTableCellView *cell=[view makeViewWithIdentifier:rowID owner:self];
    if (!cell) {
        cell=[[NSTableCellView alloc] initWithFrame:NSMakeRect(0,0,column.width,rowHeight)];
        cell.identifier=rowID;
        const CGFloat left=iconWidth+gap;
        auto text=[NSTextField labelWithString:empty];
        text.frame=NSMakeRect(left,(rowHeight-labelHeight)/2,column.width-left-gap,labelHeight);
        text.autoresizingMask=NSViewWidthSizable;
        text.lineBreakMode=NSLineBreakByTruncatingMiddle;
        auto image=[[NSImageView alloc] initWithFrame:NSMakeRect(0,(rowHeight-iconWidth)/2,iconWidth,iconWidth)];
        [cell addSubview:text];
        [cell addSubview:image];
        cell.textField=text;
        cell.imageView=image;
    }
    const BOOL folder=item.hasDirectoryPath, model=!folder && isSource(item.path);
    const BOOL active=_activeFile && [item.path isEqual:[_root stringByAppendingPathComponent:_activeFile]];
    NSString *icon=folder?folderIcon:(active?activeIcon:(model?modelIcon:documentIcon));
    cell.imageView.image=symbol(icon,glyphSize);
    NSColor *accent=[NSColor colorWithSRGBRed:accentRed green:accentGreen blue:accentBlue alpha:1];
    cell.imageView.contentTintColor=(folder || active) ? accent : NSColor.secondaryLabelColor;
    cell.textField.stringValue=item.lastPathComponent;
    cell.textField.font=[NSFont systemFontOfSize:textSize weight:active?NSFontWeightSemibold:NSFontWeightRegular];
    cell.textField.textColor=active ? accent : ((model || folder)?NSColor.labelColor:NSColor.secondaryLabelColor);
    NSString *name=[self relativeFile:item.path] ?: item.path;
    cell.toolTip=folder ? name : [NSString stringWithFormat:model?fileHint:assetHint,name];
    return cell;
}
- (NSURL *)selection {
    return _outline.selectedRow>=0 ? [_outline itemAtRow:_outline.selectedRow] : nil;
}
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    auto item=[self selection];
    if (!item) return NO;
    return menuItem.action==@selector(reveal:) || (!item.hasDirectoryPath && isSource(item.path));
}
- (void)reveal:(id)sender {
    auto item=[self selection];
    if (item) [self revealURL:item];
}
- (void)revealURL:(NSURL *)item {
    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[item]];
}
- (void)activate:(id)sender {
    auto item=[self selection];
    if (!item) return;
    if (item.hasDirectoryPath) {
        if ([_outline isItemExpanded:item]) [_outline collapseItem:item];
        else [_outline expandItem:item];
    } else if (!isSource(item.path)) [self reveal:sender];
    else [self openSelection:_openModel];
}
- (void)edit:(id)sender { [self openSelection:_editSource]; }
- (void)openSelection:(void (^)(NSString *))action {
    NSString *path=[self relativeFile:[self selection].path];
    if (action && [self resolveModel:path]) action(path);
    else if (_reportError) _reportError(escaped);
}
@end
