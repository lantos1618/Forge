#import "ProjectTree.h"
#include <cstdlib>
#include <cstdio>

@interface ProjectTree (Testing)
- (void)activate:(id)sender;
- (void)edit:(id)sender;
- (void)fold:(id)sender;
@end

namespace {
constexpr CGFloat width=276;
void check(bool pass) { if (!pass) std::abort(); }
NSString *const left=@"left", *const right=@"right", *const nested=@"right/sub";
NSString *const first=@"left/model.ts", *const second=@"right/sub/model.ts";
NSString *const linked=@"link.ts", *const added=@"copy.ts", *const third=@"other.ts";
NSString *const hidden=@".private", *const modules=@"node_modules", *const asset=@"notes.md";
NSString *const declaration=@"types.d.ts", *const escapes=@"../other/other.ts";
NSString *const project=@"project", *const other=@"other";
constexpr auto success="Project tree passed";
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
        for (NSString *relative in @[left,nested,hidden,modules]) folder(inProject(relative));
        for (NSString *relative in @[first,second,asset,declaration]) create(inProject(relative));
        create(outside);
        if (![files createSymbolicLinkAtPath:inProject(linked) withDestinationPath:outside error:nil]) std::abort();

        auto tree=[[ProjectTree alloc] initWithWidth:width];
        NSOutlineView *outline=nil;
        for (NSView *child in tree.subviews)
            if ([child isKindOfClass:NSScrollView.class]) outline=(NSOutlineView *)[(NSScrollView *)child documentView];
        check(outline);
        __block NSString *opened=nil, *edited=nil;
        tree.openModel=^(NSString *path){ opened=path; };
        tree.editSource=^(NSString *path){ edited=path; };
        auto row=[&](NSInteger index){return [(NSURL *)[outline itemAtRow:index] lastPathComponent];};
        check([tree openFolder:root]);
        check(!opened && !edited && !tree.activeFile);
        check(outline.numberOfRows==4 && [row(0) isEqual:left] && [row(1) isEqual:right]);
        check(![tree resolveModel:escapes] && ![tree resolveModel:outside] && ![tree resolveModel:linked]);
        check(![tree resolveModel:asset] && ![tree resolveModel:declaration]);
        check([[tree relativeFile:[tree resolveModel:second]] isEqual:second]);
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
        [tree refresh:nil];
        check([tree.activeFile isEqual:first] && outline.numberOfRows==8);
        check(![tree openFolder:inProject(added)] && outline.numberOfRows==8);
        check([tree.activeFile isEqual:first] && [[tree resolveModel:first] length]);
        check([tree openFolder:sibling] && outline.numberOfRows==1 && !tree.activeFile);
        check([tree openFolder:root] && outline.numberOfRows==8);
        check([opened isEqual:first]);
        [files removeItemAtPath:temp error:nil];
        std::puts(success);
    }
}
