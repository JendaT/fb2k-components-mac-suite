//
//  SearchFold.mm
//  foo_simplaylist_mac
//
//  See SearchFold.h.
//

#include "SearchFold.h"
#include "simplaylist/TagValues.h"
#include "CoreNames.h"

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

std::string utf8Of(CFStringRef text) {
    const CFRange all = CFRangeMake(0, CFStringGetLength(text));
    CFIndex bytes = 0;
    CFStringGetBytes(text, all, kCFStringEncodingUTF8, 0, false, nullptr, 0, &bytes);
    std::string out((size_t)bytes, '\0');
    CFStringGetBytes(text, all, kCFStringEncodingUTF8, 0, false, (UInt8 *)out.data(), bytes, nullptr);
    return out;
}

// The text folded by these flags, in NFC when asked.
std::string folded(std::string_view utf8, CFStringCompareFlags flags, bool composed) {
    if (isAscii(utf8)) return asciiLower(utf8);  // most tags: no CoreFoundation round trip
    CFStringRef source = CFStringCreateWithBytes(kCFAllocatorDefault, (const UInt8 *)utf8.data(), (CFIndex)utf8.size(),
                                                 kCFStringEncodingUTF8, false);
    if (!source) return asciiLower(utf8);
    CFMutableStringRef text = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, source);
    CFRelease(source);
    if (!text) return asciiLower(utf8);
    CFStringFold(text, flags, nullptr);
    if (composed) CFStringNormalize(text, kCFStringNormalizationFormC);
    const std::string out = utf8Of(text);
    CFRelease(text);
    return out;
}

}  // namespace

std::string searchFold(std::string_view utf8) {
    return folded(utf8, kCFCompareCaseInsensitive | kCFCompareDiacriticInsensitive | kCFCompareWidthInsensitive, false);
}

std::string tagKey(std::string_view utf8) {
    return folded(TagValues::trimmed(utf8), kCFCompareCaseInsensitive, true);
}

