#import "ProjectTree.h"
#include <cstdlib>
#include <cstdio>
#include <source_location>

@interface ProjectTree (Testing)
- (void)activate:(id)sender;
- (void)edit:(id)sender;
- (void)fold:(id)sender;
- (void)revealURL:(NSURL *)item;
@end

// Check Finder dispatch without opening a real window.
@interface TestProjectTree : ProjectTree
@property(nonatomic,copy) NSURL *revealed;
@end
@implementation TestProjectTree
- (void)revealURL:(NSURL *)item { self.revealed=item; }
@end

namespace {
constexpr CGFloat width=276;
constexpr NSTimeInterval deadlineSeconds=5, pumpSeconds=0.005;
constexpr auto failure="Project tree assertion failed at line %u\n";
void check(bool pass,std::source_location at=std::source_location::current()) {
    if (pass) return;
    std::fprintf(stderr,failure,at.line());
    std::abort();
}
NSString *const left=@"left", *const right=@"right", *const nested=@"right/sub";
NSString *const first=@"left/model.ts", *const second=@"right/sub/model.ts";
NSString *const linked=@"link.ts", *const added=@"copy.ts", *const third=@"other.ts";
NSString *const hidden=@".private", *const modules=@"node_modules", *const asset=@"notes.md";
NSString *const declaration=@"types.d.ts", *const escapes=@"../other/other.ts";
NSString *const project=@"project", *const other=@"other";
NSString *const linkedDirectory=@"external", *const package=@"ignored.app";
constexpr auto success="Project tree passed";
void waitFor(BOOL (^ready)(void)) {
    NSDate *end=[NSDate dateWithTimeIntervalSinceNow:deadlineSeconds];
    while (!ready() && end.timeIntervalSinceNow>0)
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:pumpSeconds]];
    check(ready());
}
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSString *temp=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        auto files=NSFileManager.defaultManager;
        auto folder=[&](NSString *path) {
            if (![files createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil]) std::abort();
        };
        auto create=[&](NSString *path) {
            if (![files createFileAtPath:path contents:nil attributes:nil]) std::abort();
        };
        auto root=[temp stringByAppendingPathComponent:project], sibling=[temp stringByAppendingPathComponent:other];
        auto inProject=[&](NSString *relative){return [root stringByAppendingPathComponent:relative];};
        auto outside=[sibling stringByAppendingPathComponent:third];
        folder(sibling);
        for (NSString *relative in @[left,nested,hidden,modules,package]) folder(inProject(relative));
        for (NSString *relative in @[hidden,modules,package])
            create([inProject(relative) stringByAppendingPathComponent:third]);
        for (NSString *relative in @[first,second,asset,declaration]) create(inProject(relative));
        create(outside);
        if (![files createSymbolicLinkAtPath:inProject(linked) withDestinationPath:outside error:nil]) std::abort();
        if (![files createSymbolicLinkAtPath:inProject(linkedDirectory) withDestinationPath:sibling error:nil]) std::abort();

        auto tree=[[TestProjectTree alloc] initWithWidth:width];
        check(!tree.commandFiles.count);
        NSOutlineView *outline=nil;
        for (NSView *child in tree.subviews)
            if ([child isKindOfClass:NSScrollView.class]) outline=(NSOutlineView *)[(NSScrollView *)child documentView];
        check(outline);
        __block NSString *opened=nil, *edited=nil;
        __block NSString *error=nil;
        tree.openModel=^(NSString *path){ opened=path; };
        tree.editSource=^(NSString *path){ edited=path; };
        tree.reportError=^(NSString *message){ error=message; };
        auto row=[&](NSInteger index){return [(NSURL *)[outline itemAtRow:index] lastPathComponent];};
        check([tree openFolder:root]);
        check(!opened && !edited && !tree.activeFile);
        check(outline.numberOfRows==4 && [row(0) isEqual:left] && [row(1) isEqual:right]);
        check(![tree resolveModel:escapes] && ![tree resolveModel:outside] && ![tree resolveModel:linked]);
        check(![tree resolveModel:asset] && ![tree resolveModel:declaration]);
        check([[tree relativeFile:[tree resolveModel:second]] isEqual:second]);
        // Fully collapsed folders are searchable. Issuing two requests must
        // neither run a model nor alter outline expansion or selection.
        __block NSArray<NSString *> *indexed=nil, *again=nil;
        [tree requestCommandFiles:^(NSArray<NSString *> *paths){ check(NSThread.isMainThread); indexed=paths; }];
        [tree requestCommandFiles:^(NSArray<NSString *> *paths){ check(NSThread.isMainThread); again=paths; }];
        waitFor(^BOOL{ return indexed && again; });
        check([indexed isEqual:@[first,second,asset,declaration]] && indexed==again && indexed==tree.commandFiles);
        check(outline.numberOfRows==4 && outline.selectedRow<0 && !opened && !edited && !tree.revealed);
        check([tree isModelFile:first] && ![tree isModelFile:asset] && ![tree isModelFile:declaration]);
        [tree openCommandFile:asset];
        check([[tree relativeFile:tree.revealed.path] isEqual:asset] && !opened && !edited);
        tree.revealed=nil;
        [tree openCommandFile:second];
        check([opened isEqual:second] && !tree.revealed && !edited && !error);
        opened=nil;
        for (NSString *path in @[escapes,linked,outside,[package stringByAppendingPathComponent:third]]) {
            error=nil;
            [tree openCommandFile:path];
            check(error && !opened && !tree.revealed);
        }
        [tree showModel:second];
        check([tree.activeFile isEqual:second] && outline.selectedRow==3);
        [tree edit:nil];
        check(!opened && [edited isEqual:second]);
        [tree activate:nil];
        check([opened isEqual:second]);
        [tree showModel:first];
        check([tree.activeFile isEqual:first] && outline.selectedRow==1 && outline.numberOfRows==7);
        [tree activate:nil];
        check([opened isEqual:first]);
        const auto expanded=tree.frame.size.height;
        [tree fold:nil];
        check(tree.frame.size.height<expanded);
        [tree fold:nil];
        check(tree.frame.size.height==expanded);
        create(inProject(added));
        check(![tree.commandFiles containsObject:added]);
        [tree refresh:nil];
        check([tree.commandFiles isEqual:@[first,second,added,asset,declaration]]);
        check([tree.activeFile isEqual:first] && outline.numberOfRows==8);
        check(![tree openFolder:inProject(added)] && outline.numberOfRows==8);
        check([tree.activeFile isEqual:first] && [[tree resolveModel:first] length]);
        check([tree openFolder:sibling] && outline.numberOfRows==1 && !tree.activeFile);
        again=nil;
        [tree requestCommandFiles:^(NSArray<NSString *> *paths){ again=paths; }];
        check([tree openFolder:root] && outline.numberOfRows==8);
        waitFor(^BOOL{ return again!=nil; });
        check(!again.count && [tree.commandFiles containsObject:second]);
        check([opened isEqual:first]);
        // A listed file replaced by a symlink is no longer safe to open.
        check([files removeItemAtPath:inProject(added) error:nil]);
        check([files createSymbolicLinkAtPath:inProject(added) withDestinationPath:outside error:nil]);
        error=nil;
        [tree openCommandFile:added];
        check(error && [opened isEqual:first] && !tree.revealed);
        [files removeItemAtPath:temp error:nil];
        std::puts(success);
    }
}
