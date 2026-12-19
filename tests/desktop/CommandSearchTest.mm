#import "CommandSearch.h"
#include <cassert>
#include <cstdio>

namespace {
using namespace viewer::commands;
using enum Kind;
NSString *const file=@"08-engine.ts", *const folder=@"examples", *const path=@"examples/08-engine.ts";
NSString *const stem=@"08-engine", *const longer=@"08-engine-cycle.ts", *const middle=@"test-08-engine.ts";
NSString *const action=@"Open Project Folder", *const group=@"Workspace";
NSString *const empty=@"", *const white=@" \t \n", *const actionFilter=@" > ", *const fileFilter=@"@";
NSString *const actionQuery=@"  >OpF", *const lower=@"opf", *const reversed=@"fpo";
NSString *const spaced=@"project  WORK\topen", *const bad=@"project missing";
NSString *const fileQuery=@" @ ENGine.TS ", *const pathQuery=@"@examples/Eng";
NSString *const windowsPath=@"examples\\eng", *const split=@"eng examp", *const other=@"source";
NSString *const initials=@"esc", *const camel=@"EngineSoundClip.ts", *const loose=@"Engine-scan.ts";
NSString *const shortQuery=@"Eng", *const actionAlias=@"Open file", *const accent=@"mécanisme.ts", *const plain=@"MECANISME";
NSString *const dashed=@"quick-exhaust-valve.ts", *const acronym=@"qev", *const repeats=@"eee";
constexpr auto success="Command search passed for filters, path matches, acronyms and ranking";
}

int main() {
    @autoreleasepool {
        auto run=[](NSString *query) { return score(query,action,group,Action); };
        auto find=[](NSString *query) { return score(query,file,folder,File); };
        assert(run(empty)==find(white) && run(white)==0);
        assert(run(actionFilter)==0 && find(actionFilter)<0);
        assert(run(fileFilter)<0 && find(fileFilter)==0);
        assert(run(actionQuery)==run(lower) && run(lower)>0 && run(reversed)<0);
        assert(run(spaced)>0 && run(bad)<0);
        assert(find(fileQuery)>0 && score(fileQuery,file,nil,Action)<0);
        assert(find(windowsPath)==find(pathQuery) && find(pathQuery)>0);
        assert(score(pathQuery,file,path,File)>0 && score(pathQuery,path,nil,File)>0);
        assert(score(pathQuery,file,other,File)<0 && find(split)>0);
        assert(find(repeats)<0 && score(plain,accent,nil,File)>0);
        assert(score(acronym,dashed,nil,File)>0);
        assert(score(initials,camel,nil,File)>score(initials,loose,nil,File));
        assert(score(initials,loose,nil,File)>0);

        const Query query(stem);
        const auto exact=query.score(stem,nil,Action);
        const auto basename=query.score(file,folder,File);
        const auto prefix=query.score(longer,nil,File);
        const auto word=query.score(middle,nil,File);
        const auto context=query.score(actionAlias,stem,Action);
        assert(exact>basename && basename>prefix && prefix>word && word>context && context>0);
        assert(basename==query.score(path,nil,File));
        assert(find(shortQuery)>score(shortQuery,longer,nil,File));
        assert(find(file)>find(stem));
        std::puts(success);
    }
}
