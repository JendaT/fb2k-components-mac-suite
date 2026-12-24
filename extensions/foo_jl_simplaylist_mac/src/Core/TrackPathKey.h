//
//  TrackPathKey.h
//  foo_simplaylist_mac
//
//  One file, two tracks: foobar2000 keys a track by its path string, so a file reached through two Unicode forms of
//  one path is two tracks. An SMB share lists names decomposed (NFD), so the Media Library holds "Tu\u0308rkie" while
//  a playlist filled from elsewhere holds the composed "T\u00fcrkie" for the same file, and search showed both.
//
//  The search corpus dedupes by handle first; a path with a non-ASCII byte is also keyed by its NFC form and subsong
//  here, so the second form of a path already seen is left out. An ASCII path has one form only: its handle is the key.
//
//  CoreFoundation only, no SDK. Any thread.
//

#pragma once

#include <CoreFoundation/CoreFoundation.h>

#include <cstdint>
#include <string>
#include <vector>

namespace simplaylist {

// True when every byte is below 0x80: such a path has no other Unicode form.
inline bool isAsciiPath(const char *path) {
    if (!path) return true;
    for (const unsigned char *p = (const unsigned char *)path; *p; ++p) {
        if (*p >= 0x80) return false;
    }
    return true;
}

// The path in NFC, then '\n' and the subsong. A path that isn't valid UTF-8 is kept as its bytes, so it only ever
// matches itself.
inline std::string nfcPathKey(const char *path, uint32_t subsong) {
    std::string key;
    if (path) {
        CFMutableStringRef text = nullptr;
        if (CFStringRef source = CFStringCreateWithCString(kCFAllocatorDefault, path, kCFStringEncodingUTF8)) {
            text = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, source);
            CFRelease(source);
        }
        if (text) {
            CFStringNormalize(text, kCFStringNormalizationFormC);
            const CFIndex length = CFStringGetLength(text);
            const CFIndex capacity = CFStringGetMaximumSizeForEncoding(length, kCFStringEncodingUTF8) + 1;
            std::vector<char> buffer((size_t)capacity);
            if (CFStringGetCString(text, buffer.data(), capacity, kCFStringEncodingUTF8)) key = buffer.data();
            else key = path;
            CFRelease(text);
        } else {
            key = path;
        }
    }
    key += '\n';
    key += std::to_string(subsong);
    return key;
}

}  // namespace simplaylist
