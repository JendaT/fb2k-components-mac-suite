//
//  SearchFold.mm
//  foo_simplaylist_mac
//
//  See SearchFold.h.
//

#include "SearchFold.h"

#include <CoreFoundation/CoreFoundation.h>

namespace {

std::string asciiLower(std::string_view text) {
    std::string out(text);
    for (char &c : out) {
        if (c >= 'A' && c <= 'Z') c = (char)(c + ('a' - 'A'));
    }
    return out;
}

bool isAscii(std::string_view text) {
    for (unsigned char c : text) {
        if (c >= 0x80) return false;
    }
    return true;
}

}  // namespace

std::string searchFold(std::string_view utf8) {
    if (isAscii(utf8)) return asciiLower(utf8);  // most tags: no CoreFoundation round trip
    CFStringRef source = CFStringCreateWithBytes(kCFAllocatorDefault, (const UInt8 *)utf8.data(), (CFIndex)utf8.size(),
                                                 kCFStringEncodingUTF8, false);
    if (!source) return asciiLower(utf8);
    CFMutableStringRef folded = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, source);
    CFRelease(source);
    if (!folded) return asciiLower(utf8);
    const CFStringCompareFlags flags =
        kCFCompareCaseInsensitive | kCFCompareDiacriticInsensitive | kCFCompareWidthInsensitive;
    CFStringFold(folded, flags, nullptr);
    const CFIndex length = CFStringGetLength(folded);
    CFIndex bytes = 0;
    CFStringGetBytes(folded, CFRangeMake(0, length), kCFStringEncodingUTF8, 0, false, nullptr, 0, &bytes);
    std::string out((size_t)bytes, '\0');
    CFStringGetBytes(folded, CFRangeMake(0, length), kCFStringEncodingUTF8, 0, false, (UInt8 *)out.data(), bytes,
                     nullptr);
    CFRelease(folded);
    return out;
}
