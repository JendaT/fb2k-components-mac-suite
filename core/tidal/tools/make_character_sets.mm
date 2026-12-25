// Writes core/tidal/CharacterSetTables.cpp from what Foundation on this Mac says about each character.
//
//   clang++ -std=c++20 -fobjc-arc core/tidal/tools/make_character_sets.mm -framework Foundation -o <program>
//   <program> > core/tidal/CharacterSetTables.cpp

#import <Foundation/Foundation.h>
#include <cstdio>
#include <functional>

static NSString *text(UTF32Char c) {
    return [[NSString alloc] initWithBytes:&c length:4 encoding:NSUTF32LittleEndianStringEncoding];
}

static std::function<bool(UTF32Char)> matching(NSString *pattern) {
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    return [regex](UTF32Char c) {
        NSString *s = text(c);
        return [regex numberOfMatchesInString:s options:0 range:NSMakeRange(0, s.length)] == 1;
    };
}

static void table(const char *name, const std::function<bool(UTF32Char)> &contains) {
    printf("\nstatic constexpr CharacterRange %s[] = {", name);
    int count = 0;
    for (UTF32Char c = 0; c < 0x110000; ++c) {
        @autoreleasepool {
            const auto has = [&](UTF32Char x) { return x < 0x110000 && (x < 0xD800 || x > 0xDFFF) && contains(x); };
            if (!has(c)) continue;
            const UTF32Char first = c;
            while (has(c + 1)) ++c;
            printf("%s{0x%X, 0x%X},", count++ % 8 ? " " : "\n    ", first, c);
        }
    }
    printf("\n};\n");
}

int main() {
    @autoreleasepool {
        NSCharacterSet *control = NSCharacterSet.controlCharacterSet, *alphanumeric = NSCharacterSet.alphanumericCharacterSet;
        const auto word = matching(@"^\\w$");
        const auto isAlphanumeric = [&](UTF32Char c) { return bool([alphanumeric longCharacterIsMember:c]); };
        printf("// Written by tools/make_character_sets.mm.\n#include \"tidal/CharacterSetTables.h\"\n\nJL_COMPONENT_BEGIN(tidal)\n");
        table("control", [&](UTF32Char c) { return bool([control longCharacterIsMember:c]); });
        table("alphanumeric", isAlphanumeric);
        table("wordOnly", [&](UTF32Char c) { return word(c) && !isAlphanumeric(c); });
        table("notInWords", [&](UTF32Char c) { return !word(c) && isAlphanumeric(c); });
        table("attached", matching(@"^[\\p{Grapheme_Extend}\\p{Cf}]$"));
        printf("\n");
        for (const char *name : {"Control", "Alphanumeric", "WordOnly", "NotInWords", "Attached"}) {
            printf("const std::span<const CharacterRange> k%s(%c%s);\n", name, name[0] + 32, name + 1);
        }
        printf("\nJL_COMPONENT_END\n");
    }
}
