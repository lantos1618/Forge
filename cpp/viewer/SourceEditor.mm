#import "SourceEditor.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <algorithm>

namespace {
constexpr CGFloat initialWidth=780, initialHeight=680, minWidth=560, minHeight=360;
constexpr CGFloat headerHeight=52, footerHeight=32, side=16, buttonHeight=29;
constexpr CGFloat saveWidth=160, copyWidth=102, reloadWidth=86, positionWidth=148, gap=10;
constexpr CGFloat buttonY=(headerHeight-buttonHeight)/2, labelHeight=18;
constexpr CGFloat codeSize=14, captionSize=12, accentSize=13;
constexpr unsigned chrome=0x1d222b, paper=0x151921, text=0xe1e8f1, muted=0xa5b2c4;
constexpr unsigned accent=0x82c5ff, success=0x64d8c2, warning=0xffaa8f;
constexpr unsigned tokenColors[]={0x8795a9,0x9bd995,0xd6aeff,0xffc27d,0x82c5ff};
constexpr NSUInteger maxHighlightedCharacters=128*1024;
constexpr unsigned char bom[]={0xef,0xbb,0xbf};
NSString *const windowTitle=@"%@   /   Forge", *const language=@"TypeScript";
NSString *const saveTitle=@"Save & Reload   ⌘S", *const saveKey=@"s", *const copyTitle=@"Save As…";
NSString *const reloadTitle=@"Revert…", *const reloadHint=@"Read the last version from disk";
NSString *const pathTemplate=@"%@ copy.ts", *const extension=@"ts", *const tab=@"  ";
NSString *const lf=@"\n", *const crlf=@"\r\n", *const openers=@"{[(";
NSString *const findKey=@"f";
NSString *const copyHint=@"Choose a new filename. Keep the same folder to preserve relative imports.";
NSString *const newFileOnly=@"Choose a new filename for your copy. No file was replaced.";
NSString *const differentFolder=@"Save this copy in the model’s folder so relative imports still work.";
NSString *const cancel=@"Cancel", *const discard=@"Discard Changes", *const save=@"Save & Reload";
NSString *const closeQuestion=@"Save changes to %@ before closing?";
NSString *const revertQuestion=@"Revert %@ to the version on disk?";
NSString *const conflict=@"The file changed on disk. Use Save As to keep your edits or Revert to read the file.";
NSString *const invalidSource=@"The source must be a UTF-8 TypeScript file.";
NSString *const idle=@"⌘F to find    ·    ⌘S to save and run";
NSString *const modified=@"Unsaved changes", *const done=@"Saved %@";
NSString *const lineColumn=@"Ln %lu    Col %lu";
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

@interface SourceTextView : NSTextView
@end
@implementation SourceTextView
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if ((event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask)==NSEventModifierFlagCommand &&
        [event.charactersIgnoringModifiers isEqualToString:findKey]) {
        auto command=[NSMenuItem new];
        command.tag=NSTextFinderActionShowFindInterface;
        [self performTextFinderAction:command];
        return YES;
    }
    return [super performKeyEquivalent:event];
}
@end

@interface SourceEditor () <NSWindowDelegate,NSTextViewDelegate>
@end

@implementation SourceEditor {
    void (^_saved)(NSString *);
    NSData *_baseline;
    NSString *_original, *_newline;
    NSTextView *_source;
    NSTextField *_message, *_position;
    NSButton *_save, *_copy;
}

- (instancetype)initWithPath:(NSString *)path saved:(void (^)(NSString *))saved {
    const auto mask=NSWindowStyleMaskTitled|NSWindowStyleMaskResizable|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable;
    auto area=NSScreen.mainScreen.visibleFrame.size;
    auto frame=NSMakeRect(0,0,std::min(initialWidth,area.width),std::min(initialHeight,area.height-headerHeight));
    auto window=[[NSWindow alloc] initWithContentRect:frame styleMask:mask backing:NSBackingStoreBuffered defer:NO];
    if ((self=[super initWithWindow:window])) {
        _saved=[saved copy];
        window.delegate=self;
        window.releasedWhenClosed=NO;
        window.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        window.backgroundColor=color(chrome);
        window.contentMinSize=NSMakeSize(minWidth,minHeight);
        [self usePath:path];
        [self buildEditor:window.contentView];
        [self readSource];
        window.initialFirstResponder=_source;
        [window center];
    }
    return self;
}

- (void)usePath:(NSString *)path {
    _path=[path copy];
    self.window.representedURL=[NSURL fileURLWithPath:_path];
    self.window.title=[NSString stringWithFormat:windowTitle,_path.lastPathComponent];
}

- (void)buildEditor:(NSView *)root {
    const auto width=root.bounds.size.width, top=root.bounds.size.height-headerHeight;
    auto label=[&](NSString *title,CGFloat x,CGFloat y,CGFloat w) {
        auto field=[NSTextField labelWithString:title];
        field.frame=NSMakeRect(x,y,w,labelHeight);
        field.font=[NSFont systemFontOfSize:captionSize];
        field.textColor=color(muted);
        field.lineBreakMode=NSLineBreakByTruncatingTail;
        [root addSubview:field];
        return field;
    };
    auto caption=label(language,side,top+(headerHeight-labelHeight)/2,positionWidth);
    caption.font=[NSFont monospacedSystemFontOfSize:accentSize weight:NSFontWeightSemibold];
    caption.textColor=color(accent);
    caption.autoresizingMask=NSViewMinYMargin;
    CGFloat right=width-side;
    auto action=[&](NSString *title,SEL selector,CGFloat size) {
        right-=size;
        auto b=[NSButton buttonWithTitle:title target:self action:selector];
        b.frame=NSMakeRect(right,top+buttonY,size,buttonHeight);
        b.autoresizingMask=NSViewMinXMargin|NSViewMinYMargin;
        b.refusesFirstResponder=YES;
        [root addSubview:b];
        right-=gap;
        return b;
    };
    _save=action(saveTitle,@selector(saveSource:),saveWidth);
    _save.bezelColor=NSColor.systemBlueColor;
    _save.keyEquivalent=saveKey;
    _save.keyEquivalentModifierMask=NSEventModifierFlagCommand;
    _copy=action(copyTitle,@selector(saveAs:),copyWidth);
    _copy.keyEquivalent=saveKey;
    _copy.keyEquivalentModifierMask=NSEventModifierFlagCommand|NSEventModifierFlagShift;
    action(reloadTitle,@selector(revertSource:),reloadWidth).toolTip=reloadHint;
    const auto y=(footerHeight-labelHeight)/2;
    _message=label(idle,side,y,width-side*2-positionWidth);
    _message.autoresizingMask=NSViewWidthSizable;
    _position=label(language,width-side-positionWidth,y,positionWidth);
    _position.autoresizingMask=NSViewMinXMargin;
    _position.alignment=NSTextAlignmentRight;
    _position.font=[NSFont monospacedDigitSystemFontOfSize:captionSize weight:NSFontWeightRegular];

    auto scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,footerHeight,width,top-footerHeight)];
    scroll.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    scroll.hasVerticalScroller=YES;
    scroll.backgroundColor=color(paper);
    _source=[[SourceTextView alloc] initWithFrame:scroll.contentView.bounds];
    _source.minSize=NSMakeSize(0,scroll.contentSize.height);
    _source.maxSize=NSMakeSize(CGFLOAT_MAX,CGFLOAT_MAX);
    _source.verticallyResizable=YES;
    _source.horizontallyResizable=NO;
    _source.autoresizingMask=NSViewWidthSizable;
    _source.textContainer.widthTracksTextView=YES;
    _source.textContainer.containerSize=NSMakeSize(scroll.contentSize.width,CGFLOAT_MAX);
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
    scroll.documentView=_source;
    [root addSubview:scroll];
}

- (void)status:(NSString *)message color:(unsigned)rgb {
    _message.stringValue=message;
    _message.toolTip=message;
    _message.textColor=color(rgb);
}
- (void)showModelError:(NSString *)message { [self status:message color:warning]; }

- (void)readSource {
    NSError *error=nil;
    auto bytes=[NSData dataWithContentsOfFile:_path options:0 error:&error];
    auto string=bytes?[[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding]:nil;
    _source.editable=_save.enabled=_copy.enabled=(string || _baseline);
    if (!string) { [self showModelError:error.localizedDescription ?: invalidSource]; return; }
    _baseline=bytes;
    _original=string;
    _newline=[string containsString:crlf]?crlf:lf;
    _source.string=string;
    _source.selectedRange=NSMakeRange(0,0);
    [_source.undoManager removeAllActions];
    self.window.documentEdited=NO;
    [self status:idle color:muted];
    [self updateCursor];
    highlight(_source);
}

- (BOOL)isDirty { return _baseline && ![_source.string isEqualToString:_original]; }
- (void)textDidChange:(NSNotification *)notification {
    self.window.documentEdited=self.isDirty;
    [self status:self.window.documentEdited?modified:idle color:muted];
    highlight(_source);
}
- (void)textViewDidChangeSelection:(NSNotification *)notification { [self updateCursor]; }
- (void)updateCursor {
    NSString *s=_source.string;
    const auto cursor=std::min(_source.selectedRange.location,s.length);
    NSUInteger line=1, start=0;
    while (start<cursor) {
        NSUInteger end;
        [s getLineStart:nil end:&end contentsEnd:nil forRange:NSMakeRange(start,0)];
        if (end>cursor || end<=start || ![NSCharacterSet.newlineCharacterSet characterIsMember:[s characterAtIndex:end-1]]) break;
        ++line;
        start=end;
    }
    _position.stringValue=[NSString stringWithFormat:lineColumn,(unsigned long)line,(unsigned long)(cursor-start+1)];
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
    if (!encoded) { [self showModelError:invalidSource]; return NO; }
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
            [self showModelError:error.code==NSFileWriteFileExistsError?newFileOnly:error.localizedDescription];
            return NO;
        }
    } else {
        auto disk=[NSData dataWithContentsOfFile:path options:0 error:&error];
        if (!disk) { [self showModelError:error.localizedDescription]; return NO; }
        if (![disk isEqualToData:_baseline]) { [self showModelError:conflict]; return NO; }
        if (![disk isEqualToData:encoded] && ![encoded writeToFile:path options:NSDataWritingAtomic error:&error]) {
            [self showModelError:error.localizedDescription];
            return NO;
        }
    }
    _original=contents;
    _baseline=encoded;
    if (asCopy) [self usePath:path];
    self.window.documentEdited=NO;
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
            [self showModelError:differentFolder];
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
    if ([self confirmDiscard:revertQuestion allowSave:NO]) [self readSource];
}
- (BOOL)windowShouldClose:(NSWindow *)sender {
    return [self confirmDiscard:closeQuestion allowSave:YES];
}
@end
