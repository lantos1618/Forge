#import "CommandPalette.h"
#include <cassert>
#include <cstdio>

namespace {
constexpr CGFloat width=900, height=660;
constexpr NSInteger actionCount=2, fileCount=4;
constexpr unichar escape=0x1b, typedCharacter='q';
constexpr auto command=NSEventModifierFlagCommand;
NSString *const queryKey=@"query", *const tableKey=@"table", *const messageKey=@"message";
NSString *const group=@"View", *const first=@"Fit assembly", *const second=@"Toggle grid";
NSString *const fitIcon=@"viewfinder", *const gridIcon=@"grid", *const shortcut=@"⌘0";
NSString *const model=@"examples/08-engine.ts", *const other=@"tests/08-engine.ts";
NSString *const current=@"examples/04-lever.ts", *const asset=@"docs/diagram.png";
NSString *const allActions=@">", *const allFiles=@"@", *const actionQuery=@">view tg";
NSString *const missing=@"@no-such-file", *const modelQuery=@"@examples ENG";
NSString *const otherQuery=@"tests/eng", *const currentQuery=@"lev", *const assetQuery=@"diagram";
constexpr auto success="Command palette passed for focus, typing, navigation, file dispatch and dismissal";

BOOL sendKey(CommandPalette *palette,unichar key,NSEventModifierFlags modifiers=0) {
    auto chars=[NSString stringWithCharacters:&key length:1];
    auto event=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:modifiers
        timestamp:0 windowNumber:0 context:nil characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:0];
    return [palette handleKey:event];
}

// Use AppKit's text editing path, including the field delegate notification.
void search(CommandPalette *palette,NSString *text) {
    NSTextField *field=[palette valueForKey:queryKey];
    NSTextView *editor=(NSTextView *)field.currentEditor;
    assert(editor && editor==palette.window.firstResponder);
    [editor insertText:text replacementRange:NSMakeRange(0,editor.string.length)];
    assert([field.stringValue isEqual:text]);
}

void addFiles(CommandPalette *palette) {
    [palette addFile:model kind:PaletteFile::Model];
    [palette addFile:other kind:PaletteFile::Model];
    [palette addFile:current kind:PaletteFile::Current];
    [palette addFile:asset kind:PaletteFile::Asset];
    [palette filesReady];
}
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        auto win=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,width,height)
            styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
        auto source=[[NSTextView alloc] initWithFrame:win.contentView.bounds];
        [win.contentView addSubview:source];
        assert([win makeFirstResponder:source]);
        __block NSString *lastAction=nil, *opened=nil;
        __block BOOL editing=NO;
        __block NSInteger calls=0;
        auto show=^CommandPalette *{
            auto palette=[CommandPalette new];
            [palette addAction:first group:group icon:fitIcon shortcut:shortcut run:^{ ++calls; lastAction=first; }];
            [palette addAction:second group:group icon:gridIcon shortcut:nil run:^{
                assert(win.firstResponder==source);
                ++calls; lastAction=second;
            }];
            palette.openFile=^(NSString *path,BOOL edit) {
                assert(win.firstResponder==source);
                ++calls; opened=path; editing=edit;
            };
            [palette presentInWindow:win];
            return palette;
        };

        auto palette=show();
        NSTableView *table=[palette valueForKey:tableKey];
        assert(table.numberOfRows==actionCount && table.selectedRow==0);
        assert(!sendKey(palette,typedCharacter));
        assert(sendKey(palette,NSDownArrowFunctionKey) && table.selectedRow==1);
        addFiles(palette);
        assert(table.numberOfRows==fileCount+actionCount && table.selectedRow==1);
        assert(sendKey(palette,NSUpArrowFunctionKey) && table.selectedRow==0);
        search(palette,allActions);
        assert(table.numberOfRows==actionCount);
        search(palette,allFiles);
        assert(table.numberOfRows==fileCount);
        assert(sendKey(palette,NSTabCharacter) && table.selectedRow==1);
        assert(sendKey(palette,NSBackTabCharacter) && table.selectedRow==0);
        search(palette,missing);
        NSTextField *message=[palette valueForKey:messageKey];
        assert(!message.hidden && table.numberOfRows==0);
        assert(sendKey(palette,NSCarriageReturnCharacter) && palette.superview && !calls);
        assert(sendKey(palette,escape) && !palette.superview && !calls && win.firstResponder==source);

        palette=show();
        addFiles(palette);
        search(palette,actionQuery);
        assert(!calls && sendKey(palette,NSCarriageReturnCharacter));
        assert(calls==1 && [lastAction isEqual:second] && !palette.superview && !opened);

        // Query before the project scan completes, then dispatch exactly once.
        auto testFile=^(NSString *term,NSEventModifierFlags modifiers,NSString *expected,BOOL edit) {
            auto panel=show();
            const auto before=calls;
            search(panel,term);
            addFiles(panel);
            NSTableView *results=[panel valueForKey:tableKey];
            assert(results.numberOfRows==1 && results.selectedRow==0 && calls==before);
            assert(sendKey(panel,NSCarriageReturnCharacter,modifiers));
            assert(calls==before+1 && [opened isEqual:expected] && editing==edit);
            assert(!panel.superview && !panel.openFile && win.firstResponder==source);
        };
        testFile(modelQuery,0,model,NO);
        testFile(otherQuery,command,other,YES);
        testFile(currentQuery,0,current,YES);
        testFile(assetQuery,command,asset,NO);
        std::puts(success);
    }
}
