//
//  ImportURLString.h
//  foo_simplaylist_mac
//
//  A dropped URL as an import carries it across PlaylistEditHost, which takes standard types: PlaylistCommands writes
//  each URL as a string, and SdkPlaylistHost::importURLs makes it a URL again for importURLsAsync (PlaylistImport.h).
//  The string is the URL's absoluteString, and the round trip keeps everything importURLsAsync reads of a URL: whether
//  it's a file URL, its scheme, its path, its last path component (the sort's key) and the string itself. A file
//  reference URL (file:///.file/id=...) comes back as one, so its path is still the file's, resolved when it's read.
//  Tests/ImportURLStringTests.mm holds the round trip to that for file, file reference, folder, schemeless absolute
//  path and web URLs.
//
//  Foundation only, no SDK. Any thread.
//

#pragma once

#import <Foundation/Foundation.h>

#include <string>

NS_ASSUME_NONNULL_BEGIN

namespace simplaylist {

// The URL's absoluteString, as UTF-8. Empty when it has none or the string has no UTF-8 form.
inline std::string importURLString(NSURL *url) {
    const char *utf8 = url.absoluteString.UTF8String;
    return utf8 ? std::string(utf8) : std::string();
}

// The URL importURLString wrote: URLWithString:. nil for a string that isn't UTF-8 or that URLWithString: refuses.
inline NSURL *_Nullable importURLFromString(const std::string &text) {
    NSString *string = [[NSString alloc] initWithBytes:text.data() length:text.size() encoding:NSUTF8StringEncoding];
    return string ? [NSURL URLWithString:string] : nil;
}

}  // namespace simplaylist

NS_ASSUME_NONNULL_END
