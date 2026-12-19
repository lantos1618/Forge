#import "SourceEditor.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <QuartzCore/QuartzCore.h>
#include <algorithm>
#include <cmath>

namespace {
constexpr CGFloat initialWidth=430, initialHeight=640, headerHeight=44, footerHeight=30;
constexpr CGFloat side=12, gap=6, actionSize=26, saveWidth=80, iconWidth=18;
constexpr CGFloat codeSize=13, captionSize=11, titleSize=13, glyphSize=14, diagnosticHeight=60;
constexpr NSTimeInterval previewDelay=0.35;
constexpr unsigned chrome=0x1d222b, paper=0x151921, text=0xe1e8f1, muted=0xa5b2c4;
constexpr unsigned accent=0x82c5ff, success=0x64d8c2, warning=0xffaa8f;
constexpr unsigned tokenColors[]={0x8795a9,0x9bd995,0xd6aeff,0xffc27d,0x82c5ff};
constexpr NSUInteger maxHighlightedCharacters=128*1024;
constexpr unsigned char bom[]={0xef,0xbb,0xbf};
NSString *const empty=@"", *const language=@"TypeScript", *const modifiedTitle=@"%@   ●";
NSString *const codeIcon=@"chevron.left.forwardslash.chevron.right", *const moreIcon=@"ellipsis.circle";
NSString *const closeIcon=@"xmark", *const closeTitle=@"Close code pane", *const moreTitle=@"File actions";
NSString *const saveTitle=@"Save  ⌘S", *const saveKey=@"s", *const copyTitle=@"Save As…";
NSString *const reloadTitle=@"Revert…", *const reloadHint=@"Read the last version from disk";
NSString *const pathTemplate=@"%@ copy.ts", *const extension=@"ts", *const tab=@"  ";
NSString *const lf=@"\n", *const crlf=@"\r\n", *const openers=@"{[(";
NSString *const findKey=@"f";
NSString *const copyHint=@"Choose a new filename. Keep the same folder to preserve relative imports.";
NSString *const newFileOnly=@"Choose a new filename for your copy. No file was replaced.";
NSString *const differentFolder=@"Save this copy in the model’s folder so relative imports still work.";
NSString *const cancel=@"Cancel", *const discard=@"Discard Changes", *const save=@"Save";
NSString *const closeQuestion=@"Save changes to %@ before closing?";
NSString *const revertQuestion=@"Revert %@ to the version on disk?";
NSString *const conflict=@"The file changed on disk. Use Save As to keep your edits or Revert to read the file.";
NSString *const invalidSource=@"The source must be a UTF-8 TypeScript file.";
NSString *const idle=@"⌘F to find", *const pending=@"Updating preview…";
NSString *const modified=@"Unsaved changes", *const done=@"Saved %@";
NSString *const lineColumn=@"Ln %lu/%lu   Col %lu";
// Temporary colours leave the text storage, undo history and pasteboard plain.
NSString *const tokenPattern=
    @"(//[^\\r\\n]*|/\\*[\\s\\S]*?\\*/)"
    @"|(\"(?:\\\\.|[^\"\\\\\\r\\n])*\"|'(?:\\\\.|[^'\\\\\\r\\n])*'|`(?:\\\\.|[^`\\\\])*`)"
    @"|\\b(import|export|from|as|let|const|type|interface|default|function|return|new|async|await|"
     "true|false|null|undefined|if|else|for|of|in|while|class|extends|readonly|throw)\\b"
    @"|\\b(\\d[\\d_]*(?:\\.\\d+)?(?:[eE][+-]?\\d+)?)\\b"
    @"|\\b([a-zA-Z_$][\\w$]*)(?=\\s*\\()";

NSColor *color(unsigned rgb) {
    constexpr CGFloat byte=255;
    return [NSColor colorWithSRGBRed:(rgb>>16)/byte green:((rgb>>8)&255)/byte blue:(rgb&255)/byte alpha:1];
}

void highlight(NSTextView *source) {
    static NSRegularExpression *tokens=[NSRegularExpression regularExpressionWithPattern:tokenPattern options:0 error:nil];
    NSString *contents=source.string;
    NSRange range=NSMakeRange(0,contents.length);
    auto layout=source.layoutManager;
    [layout removeTemporaryAttribute:NSForegroundColorAttributeName forCharacterRange:range];
    if (range.length>maxHighlightedCharacters) return;
    [tokens enumerateMatchesInString:contents options:0 range:range usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags, BOOL *) {
        for (NSUInteger i=0;i<std::size(tokenColors);++i) {
            NSRange part=[m rangeAtIndex:i+1];
            if (part.location==NSNotFound) continue;
            [layout addTemporaryAttribute:NSForegroundColorAttributeName value:color(tokenColors[i]) forCharacterRange:part];
            break;
        }
    }];
}
}

@interface SourceEditor () <NSTextViewDelegate>
@end

@implementation SourceEditor {
    void (^_saved)(NSString *);
    NSData *_baseline;
    NSString *_original, *_newline, *_fileError;
    BOOL _previewScheduled;
    NSUndoManager *_undo;
    NSScrollView *_scroll;
    NSTextView *_source;
    NSImageView *_icon;
    NSTextField *_title, *_message, *_position, *_diagnostic;
    NSButton *_save, *_more, *_close;
    NSMenuItem *_copy;
}

- (instancetype)initWithPath:(NSString *)path saved:(void (^)(NSString *))saved {
    if ((self=[super initWithFrame:NSMakeRect(0,0,initialWidth,initialHeight)])) {
        _saved=[saved copy];
        _path=[path copy];
        _undo=[NSUndoManager new];
        self.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        self.wantsLayer=YES;
        self.layer.backgroundColor=color(chrome).CGColor;
        [self buildEditor];
        [self readSource];
    }
    return self;
}

- (void)buildEditor {
    auto label=[&](unsigned rgb) {
        auto field=[NSTextField labelWithString:empty];
        field.font=[NSFont systemFontOfSize:captionSize];
        field.textColor=color(rgb);
        field.lineBreakMode=NSLineBreakByTruncatingTail;
        [self addSubview:field];
        return field;
    };
    auto symbol=[](NSString *name) {
        auto image=[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
        return [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:glyphSize weight:NSFontWeightMedium]];
    };
    _icon=[NSImageView imageViewWithImage:symbol(codeIcon)];
    _icon.contentTintColor=color(accent);
    [self addSubview:_icon];
    _title=label(text);
    _title.font=[NSFont systemFontOfSize:titleSize weight:NSFontWeightSemibold];
    _title.lineBreakMode=NSLineBreakByTruncatingMiddle;
    _save=[NSButton buttonWithTitle:saveTitle target:self action:@selector(saveSource:)];
    _save.refusesFirstResponder=YES;
    _save.bezelColor=NSColor.systemBlueColor;
    [self addSubview:_save];
    auto action=[&](NSString *name,NSString *hint,SEL selector) {
        auto button=[NSButton buttonWithImage:symbol(name) target:self action:selector];
        button.toolTip=button.accessibilityLabel=hint;
        button.bordered=NO;
        button.refusesFirstResponder=YES;
        button.contentTintColor=color(muted);
        [self addSubview:button];
        return button;
    };
    _close=action(closeIcon,closeTitle,@selector(requestClose:));
    _more=action(moreIcon,moreTitle,@selector(showActions:));
    auto menu=[[NSMenu alloc] initWithTitle:moreTitle];
    menu.autoenablesItems=NO;
    _copy=[menu addItemWithTitle:copyTitle action:@selector(saveAs:) keyEquivalent:saveKey];
    _copy.keyEquivalentModifierMask=NSEventModifierFlagCommand|NSEventModifierFlagShift;
    _copy.target=self;
    auto revert=[menu addItemWithTitle:reloadTitle action:@selector(revertSource:) keyEquivalent:empty];
    revert.toolTip=reloadHint;
    revert.target=self;
    _more.menu=menu;

    _message=label(muted);
    _position=label(muted);
    _position.alignment=NSTextAlignmentRight;
    _position.font=[NSFont monospacedDigitSystemFontOfSize:captionSize weight:NSFontWeightRegular];
    _diagnostic=[NSTextField wrappingLabelWithString:empty];
    _diagnostic.font=[NSFont systemFontOfSize:captionSize];
    _diagnostic.textColor=color(warning);
    _diagnostic.selectable=YES;
    _diagnostic.hidden=YES;
    [self addSubview:_diagnostic];

    _scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,footerHeight,initialWidth,initialHeight-headerHeight-footerHeight)];
    _scroll.hasVerticalScroller=YES;
    _scroll.scrollerStyle=NSScrollerStyleOverlay;
    _scroll.backgroundColor=color(paper);
    _source=[[NSTextView alloc] initWithFrame:_scroll.contentView.bounds];
    _source.minSize=NSMakeSize(0,_scroll.contentSize.height);
    _source.maxSize=NSMakeSize(CGFLOAT_MAX,CGFLOAT_MAX);
    _source.verticallyResizable=YES;
    _source.horizontallyResizable=NO;
    _source.autoresizingMask=NSViewWidthSizable;
    _source.textContainer.widthTracksTextView=YES;
    _source.textContainer.containerSize=NSMakeSize(_scroll.contentSize.width,CGFLOAT_MAX);
    _source.textContainerInset=NSMakeSize(side,side);
    _source.richText=NO;
    _source.usesFindBar=YES;
    _source.allowsUndo=YES;
    _source.automaticQuoteSubstitutionEnabled=NO;
    _source.automaticDashSubstitutionEnabled=NO;
    _source.automaticSpellingCorrectionEnabled=NO;
    _source.automaticTextReplacementEnabled=NO;
    _source.automaticLinkDetectionEnabled=NO;
    _source.continuousSpellCheckingEnabled=NO;
    _source.smartInsertDeleteEnabled=NO;
    _source.font=[NSFont monospacedSystemFontOfSize:codeSize weight:NSFontWeightRegular];
    _source.textColor=color(text);
    _source.backgroundColor=color(paper);
    _source.insertionPointColor=color(accent);
    _source.delegate=self;
    _source.accessibilityLabel=language;
    _scroll.documentView=_source;
    [self addSubview:_scroll];
}

- (void)layout {
    [super layout];
    const CGFloat width=NSWidth(self.bounds), top=NSHeight(self.bounds)-headerHeight;
    const CGFloat buttonY=top+(headerHeight-actionSize)/2;
    _close.frame=NSMakeRect(width-side-actionSize,buttonY,actionSize,actionSize);
    _more.frame=NSMakeRect(NSMinX(_close.frame)-gap-actionSize,buttonY,actionSize,actionSize);
    _save.frame=NSMakeRect(NSMinX(_more.frame)-gap-saveWidth,buttonY,saveWidth,actionSize);
    _icon.frame=NSMakeRect(side,buttonY,iconWidth,actionSize);
    auto place=[](NSTextField *field,CGFloat x,CGFloat midY,CGFloat w) {
        const auto h=field.intrinsicContentSize.height;
        field.frame=NSMakeRect(x,std::round(midY-h/2),std::max<CGFloat>(0,w),h);
    };
    const auto titleX=NSMaxX(_icon.frame)+gap;
    place(_title,titleX,top+headerHeight/2,NSMinX(_save.frame)-gap-titleX);
    const auto positionWidth=std::ceil(_position.intrinsicContentSize.width)+gap;
    place(_position,width-side-positionWidth,footerHeight/2,positionWidth);
    place(_message,side,footerHeight/2,width-2*side-positionWidth-gap);
    CGFloat bottom=footerHeight;
    if (!_diagnostic.hidden) {
        auto area=NSMakeRect(side,bottom,width-2*side,diagnosticHeight);
        area.size.height=std::min(diagnosticHeight,std::ceil([_diagnostic.cell cellSizeForBounds:area].height));
        _diagnostic.frame=area;
        bottom=NSMaxY(area)+gap;
    }
    _scroll.frame=NSMakeRect(0,bottom,width,std::max<CGFloat>(0,top-bottom));
    _source.minSize=NSMakeSize(0,_scroll.contentSize.height);
}

- (void)focus { [self.window makeFirstResponder:_source]; }
- (NSString *)sourceText { return [_source.string copy]; }
- (NSUndoManager *)undoManagerForTextView:(NSTextView *)view { return _undo; }
- (void)requestClose:(id)sender { if (_closePane) _closePane(); }
- (void)showActions:(id)sender {
    [_more.menu popUpMenuPositioningItem:nil atLocation:_more.frame.origin inView:self];
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    const auto flags=event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    NSString *key=event.charactersIgnoringModifiers.lowercaseString;
    if (_save.enabled && [key isEqualToString:saveKey]) {
        if (flags==NSEventModifierFlagCommand) { [self saveSource:nil]; return YES; }
        if (flags==_copy.keyEquivalentModifierMask) { [self saveAs:nil]; return YES; }
    }
    if (flags==NSEventModifierFlagCommand && [key isEqualToString:findKey]) {
        auto command=[NSMenuItem new];
        command.tag=NSTextFinderActionShowFindInterface;
        [_source performTextFinderAction:command];
        return YES;
    }
    return [super performKeyEquivalent:event];
}

- (void)updateTitle {
    _title.stringValue=self.isDirty ? [NSString stringWithFormat:modifiedTitle,_path.lastPathComponent] : _path.lastPathComponent;
    _title.toolTip=_path;
}
- (void)status:(NSString *)message color:(unsigned)rgb {
    _message.stringValue=message;
    _message.toolTip=message;
    _message.textColor=color(rgb);
    _diagnostic.hidden=YES;
    self.needsLayout=YES;
}
- (void)showPreviewStatus:(NSString *)message {
    if (!_fileError) [self status:message color:success];
}
- (void)showModelError:(NSString *)message {
    [self status:self.isDirty?modified:idle color:muted];
    _diagnostic.stringValue=_diagnostic.toolTip=_fileError ?: message;
    _diagnostic.hidden=NO;
}
- (void)fileError:(NSString *)message {
    // A pending build may finish after a failed save. Keep the file warning
    // visible so a successful in-memory preview cannot masquerade as a save.
    _fileError=[message copy];
    [self showModelError:message];
}

- (BOOL)readSource {
    [self updateTitle];
    NSError *error=nil;
    auto bytes=[NSData dataWithContentsOfFile:_path options:0 error:&error];
    auto string=bytes?[[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding]:nil;
    _source.editable=_save.enabled=_copy.enabled=(string || _baseline);
    if (!string) { [self fileError:error.localizedDescription ?: invalidSource]; return NO; }
    _fileError=nil;
    _baseline=bytes;
    _original=string;
    _newline=[string containsString:crlf]?crlf:lf;
    _source.string=string;
    _source.selectedRange=NSMakeRange(0,0);
    [_undo removeAllActions];
    [self updateTitle];
    [self status:idle color:muted];
    [self updateCursor];
    highlight(_source);
    return YES;
}

- (void)cancelPreview {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(sendPreview) object:nil];
    _previewScheduled=NO;
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
    if (!window) [self cancelPreview];
    [super viewWillMoveToWindow:window];
}
- (void)sendPreview {
    _previewScheduled=NO;
    if (!_preview) return;
    if (!_fileError) [self status:pending color:muted];
    _preview([self sourceText]);
}
- (BOOL)isDirty { return _baseline && ![_source.string isEqualToString:_original]; }
- (void)textDidChange:(NSNotification *)notification {
    [self cancelPreview];
    [self updateTitle];
    [self updateCursor];
    if (_fileError) [self showModelError:_fileError];
    else [self status:self.isDirty?modified:idle color:muted];
    highlight(_source);
    if (_preview && !_source.hasMarkedText) {
        _previewScheduled=YES;
        [self performSelector:@selector(sendPreview) withObject:nil afterDelay:previewDelay];
    }
}
- (void)textViewDidChangeSelection:(NSNotification *)notification { [self updateCursor]; }
- (void)updateCursor {
    NSString *s=_source.string;
    const auto cursor=std::min(_source.selectedRange.location,s.length);
    NSUInteger line=1, start=0, count=1;
    for (NSUInteger i=0;i<s.length;) {
        NSUInteger end, contentsEnd;
        [s getLineStart:nil end:&end contentsEnd:&contentsEnd forRange:NSMakeRange(i,0)];
        if (end==contentsEnd || end<=i) break;
        ++count;
        if (end<=cursor) { line=count; start=end; }
        i=end;
    }
    _position.stringValue=[NSString stringWithFormat:lineColumn,(unsigned long)line,(unsigned long)count,(unsigned long)(cursor-start+1)];
    self.needsLayout=YES;
}
- (BOOL)textView:(NSTextView *)textView doCommandBySelector:(SEL)selector {
    if (selector==@selector(insertTab:)) {
        [textView insertText:tab replacementRange:textView.selectedRange];
        return YES;
    }
    if (selector!=@selector(insertNewline:)) return NO;
    NSString *s=textView.string;
    const NSUInteger cursor=textView.selectedRange.location;
    const NSUInteger start=[s lineRangeForRange:NSMakeRange(cursor,0)].location;
    NSUInteger end=start;
    while (end<cursor && [NSCharacterSet.whitespaceCharacterSet characterIsMember:[s characterAtIndex:end]]) ++end;
    auto indent=[s substringWithRange:NSMakeRange(start,end-start)];
    if (cursor>start && [[NSCharacterSet characterSetWithCharactersInString:openers] characterIsMember:[s characterAtIndex:cursor-1]])
        indent=[indent stringByAppendingString:tab];
    [textView insertText:[_newline stringByAppendingString:indent] replacementRange:textView.selectedRange];
    return YES;
}

- (BOOL)writeTo:(NSString *)path asCopy:(BOOL)asCopy {
    if (!_baseline) return NO;
    NSString *contents=[_source.string copy];
    NSData *encoded=[contents dataUsingEncoding:NSUTF8StringEncoding];
    if (!encoded) { [self fileError:invalidSource]; return NO; }
    if (_baseline.length>=sizeof(bom) && !memcmp(_baseline.bytes,bom,sizeof(bom))) {
        auto prefixed=[NSMutableData dataWithBytes:bom length:sizeof(bom)];
        [prefixed appendData:encoded];
        encoded=prefixed;
    }
    // Re-read the file just before replacing it, even when no local edit
    // was made. A new copy has an exclusive create, never an overwrite.
    NSError *error=nil;
    if (asCopy) {
        if (![encoded writeToFile:path options:NSDataWritingWithoutOverwriting error:&error]) {
            [self fileError:error.code==NSFileWriteFileExistsError?newFileOnly:error.localizedDescription];
            return NO;
        }
    } else {
        auto disk=[NSData dataWithContentsOfFile:path options:0 error:&error];
        if (!disk) { [self fileError:error.localizedDescription]; return NO; }
        if (![disk isEqualToData:_baseline]) { [self fileError:conflict]; return NO; }
        if (![disk isEqualToData:encoded] && ![encoded writeToFile:path options:NSDataWritingAtomic error:&error]) {
            [self fileError:error.localizedDescription];
            return NO;
        }
    }
    _fileError=nil;
    _original=contents;
    _baseline=encoded;
    [_source breakUndoCoalescing];
    if (asCopy) _path=[path copy];
    [self cancelPreview];
    [self updateTitle];
    [self status:[NSString stringWithFormat:done,_path.lastPathComponent] color:success];
    if (_saved) _saved(_path);
    return YES;
}

- (void)saveSource:(id)sender { [self writeTo:_path asCopy:NO]; }
- (void)saveAs:(id)sender {
    auto panel=[NSSavePanel savePanel];
    auto directory=[NSURL fileURLWithPath:_path.stringByDeletingLastPathComponent isDirectory:YES];
    panel.directoryURL=directory;
    panel.nameFieldStringValue=[NSString stringWithFormat:pathTemplate,_path.lastPathComponent.stringByDeletingPathExtension];
    panel.allowedContentTypes=@[[UTType typeWithFilenameExtension:extension]];
    panel.message=copyHint;
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response!=NSModalResponseOK) return;
        auto target=panel.URL;
        if (![target.URLByDeletingLastPathComponent.URLByResolvingSymlinksInPath.path isEqual:directory.URLByResolvingSymlinksInPath.path]) {
            [self fileError:differentFolder];
            return;
        }
        [self writeTo:target.path asCopy:YES];
    }];
}

- (BOOL)confirmDiscard:(NSString *)question allowSave:(BOOL)allowSave {
    if (!self.isDirty) return YES;
    auto alert=[NSAlert new];
    alert.messageText=[NSString stringWithFormat:question,_path.lastPathComponent];
    if (allowSave) [alert addButtonWithTitle:save];
    [alert addButtonWithTitle:cancel];
    [alert addButtonWithTitle:discard].hasDestructiveAction=YES;
    auto choice=[alert runModal];
    if (allowSave && choice==NSAlertFirstButtonReturn) return [self writeTo:_path asCopy:NO];
    return choice==(allowSave?NSAlertThirdButtonReturn:NSAlertSecondButtonReturn);
}
- (void)revertSource:(id)sender {
    if (![self confirmDiscard:revertQuestion allowSave:NO] || ![self readSource]) return;
    [self cancelPreview];
    [self sendPreview];
}
- (BOOL)confirmClose {
    if (![self confirmDiscard:closeQuestion allowSave:YES]) return NO;
    // Undo can restore the saved text immediately before closing. Flush it
    // so the last edited snapshot doesn't stay active after the pane closes.
    const BOOL restore=_previewScheduled && !self.isDirty;
    [self cancelPreview];
    if (restore) [self sendPreview];
    return YES;
}
@end
