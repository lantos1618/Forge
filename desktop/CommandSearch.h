#pragma once
#import <Foundation/Foundation.h>
#include <algorithm>

namespace viewer::commands {
enum class Kind { Action, File };

namespace ranking {
inline NSString *const actions=@">", *const files=@"@", *const slash=@"/", *const backslash=@"\\";
constexpr NSInteger excluded=-1, exact=1000, stem=950, prefix=850, word=750;
constexpr NSInteger substring=650, initials=550, fuzzy=400, maxPenalty=90, contextDivisor=2;
constexpr auto foldOptions=NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch;

inline NSString *fold(NSString *text) {
    return [text stringByFoldingWithOptions:foldOptions locale:nil];
}

inline bool boundary(NSString *text, NSUInteger i) {
    if (!i) return true;
    const auto previous=[text characterAtIndex:i-1];
    return ![NSCharacterSet.alphanumericCharacterSet characterIsMember:previous] ||
        ([NSCharacterSet.lowercaseLetterCharacterSet characterIsMember:previous] &&
         [NSCharacterSet.uppercaseLetterCharacterSet characterIsMember:[text characterAtIndex:i]]);
}

// A single forward scan tracks both a loose subsequence and word initials.
// For "opf" the p in Open must not hide the P in Open Project Folder.
inline NSInteger match(NSString *term, NSString *text, NSString *folded) {
    const auto length=folded.length;
    if (term.length>length) return excluded;
    if ([folded isEqualToString:term]) return exact;
    const auto penalty=std::min<NSInteger>(maxPenalty,length-term.length);
    const auto start=[folded rangeOfString:term options:NSLiteralSearch].location;
    if (start==0) return prefix-penalty;
    // Folding a composed character can change the UTF-16 offsets.
    if (text.length!=length) text=folded;
    if (start!=NSNotFound) return (boundary(text,start) ? word : substring)-penalty;
    NSUInteger loose=0, caps=0;
    for (NSUInteger i=0;i<length;++i) {
        const auto c=[folded characterAtIndex:i];
        if (loose<term.length && [term characterAtIndex:loose]==c) ++loose;
        if ([term characterAtIndex:caps]==c && boundary(text,i)) {
            ++caps;
            if (caps==term.length) return initials-penalty;
        }
    }
    return loose==term.length ? fuzzy-penalty : excluded;
}
}

// Parse once per keystroke. Sort descending with a stable sort to retain
// the caller's original order on ties, including an empty query.
class Query {
    NSArray<NSString *> *terms;
    bool actionsOnly, filesOnly, hasPath;
public:
    explicit Query(NSString *input) {
        auto whitespace=NSCharacterSet.whitespaceAndNewlineCharacterSet;
        auto text=[input stringByTrimmingCharactersInSet:whitespace];
        actionsOnly=[text hasPrefix:ranking::actions];
        filesOnly=[text hasPrefix:ranking::files];
        if (actionsOnly || filesOnly) text=[text substringFromIndex:1];
        text=[text stringByReplacingOccurrencesOfString:ranking::backslash withString:ranking::slash];
        hasPath=[text containsString:ranking::slash];
        auto words=[NSMutableArray<NSString *> array];
        for (NSString *word in [ranking::fold(text) componentsSeparatedByCharactersInSet:whitespace])
            if (word.length) [words addObject:word];
        terms=words;
    }

    NSInteger score(NSString *title, NSString *subtitle, Kind kind) const {
        using namespace ranking;
        const bool file=kind==Kind::File;
        if (file ? actionsOnly : filesOnly) return excluded;
        if (!terms.count) return 0;
        auto name=file ? title.lastPathComponent : title;
        auto context=subtitle;
        if (file && ![title isEqualToString:name]) context=title;
        else if (file && hasPath && ![subtitle.lastPathComponent isEqualToString:name])
            context=[subtitle stringByAppendingPathComponent:name];
        auto key=fold(name), detail=fold(context);
        auto base=file ? key.stringByDeletingPathExtension : nil;
        NSInteger total=0;
        for (NSString *term in terms) {
            auto value=match(term,name,key);
            if (value<stem && [base isEqualToString:term]) value=stem;
            if (value<exact/contextDivisor) {
                const auto secondary=match(term,context,detail);
                if (secondary>=0) value=std::max(value,secondary/contextDivisor);
            }
            if (value<0) return excluded;
            total+=value;
        }
        return total;
    }
};

inline NSInteger score(NSString *query, NSString *title, NSString *subtitle, Kind kind) {
    return Query(query).score(title,subtitle,kind);
}
}
