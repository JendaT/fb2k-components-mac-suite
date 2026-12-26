//
//  ImportURLStringTests.mm
//  foo_simplaylist_mac
//
//  The round trip a dropped URL makes across PlaylistEditHost (ImportURLString.h): the panel's window writes it with
//  importURLString, and what SdkPlaylistHost::importURLs reads of it is what a URL made of it again has. Each kind of URL
//  a drop brings comes back the same in everything an import reads: the string, whether it's a file URL, its scheme, its path (which a file reference URL resolves through the file
//  system), its last path component (the sort's key), and so which branch it takes and the string it hands the read.
//  Kinds: a file URL, a file reference URL (file:///.file/id=..., as Finder drags give), a folder and its reference
//  URL, a schemeless absolute path (a URL string drop), a relative URL, and web URLs with and without a query. The file
//  and folder are made under the temporary folder, and their names carry spaces, accents, '#' and '%'.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#import "../src/Core/ImportURLString.h"
#include "simplaylist/ImportPaths.h"
#include "../src/Core/CoreNames.h"
#import "TestHarness.h"

#include <string>

using namespace simplaylist;

namespace {

#define CHECK_STR(actual, expected, what)                                        \
    do {                                                                         \
        g_checks++;                                                              \
        const std::string chk_a = (actual), chk_e = (expected);                  \
        if (chk_a != chk_e) {                                                    \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, \
                    chk_a.c_str(), chk_e.c_str());                               \
        }                                                                        \
    } while (0)

std::string text(NSString *string) {
    if (!string) return "(nil)";
    const char *utf8 = string.UTF8String;
    return utf8 ? utf8 : "(no utf-8)";
}

// What an import has always handed the read for a URL (core/simplaylist/ImportPaths.h decides it now): a file URL's path, a
// schemeless absolute path's path (its absoluteString would stay percent-encoded), and any other URL's absoluteString.
// "file:" or "web:" says which branch it took.
std::string handedToRead(NSURL *url) {
    const BOOL schemelessPath = (url.scheme.length == 0 && [url.path hasPrefix:@"/"]);
    if (url.isFileURL || schemelessPath) return "file:" + text(url.path);
    return "web:" + text(url.absoluteString);
}

// url, through importURLString and importURLFromString, is the same URL to an import. expectedRead is what it
// should hand the read, so the case is held to the branch it's for, not only to itself.
void checkRoundTrip(const char *kind, NSURL *url, const std::string &expectedRead) {
    g_context = kind;
    CHECK(url != nil, "the URL was made");
    if (!url) return;
    const std::string written = importURLString(url);
    CHECK_STR(written, text(url.absoluteString), "written as its absoluteString");
    NSURL *back = importURLFromString(written);
    CHECK(back != nil, "made a URL again");
    if (!back) return;
    CHECK_STR(text(back.absoluteString), text(url.absoluteString), "the same string");
    CHECK_EQ(back.isFileURL, url.isFileURL, "a file URL exactly when it was");
    CHECK_EQ(back.isFileReferenceURL, url.isFileReferenceURL, "a file reference URL exactly when it was");
    CHECK_STR(text(back.scheme), text(url.scheme), "the same scheme");
    CHECK_STR(text(back.path), text(url.path), "the same path");
    CHECK_STR(text(back.lastPathComponent), text(url.lastPathComponent), "the same sort key");
    CHECK_STR(handedToRead(back), handedToRead(url), "handed to the read the same");
    CHECK_STR(handedToRead(back), expectedRead, "the branch it's for");
    if (url.isFileReferenceURL) return;  // SdkPlaylistHost.mm resolves these first
    const auto source = importSourceOfUrl(written);
    CHECK(source.has_value(), "core reads it");
    if (source) CHECK_STR((source->isWeb ? "web:" : "file:") + source->location, expectedRead, "and the same of it");
}

}  // namespace

int main(void) {
    @autoreleasepool {
        NSFileManager *files = [NSFileManager defaultManager];
        NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:
                                                       [NSString stringWithFormat:@"spl url %@ é", [NSUUID UUID].UUIDString]];
        g_context = "setup";
        CHECK([files createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil], "the test's folder");
        NSString *file = [folder stringByAppendingPathComponent:@"01 - Sóng #1 100%.flac"];
        CHECK([[NSData dataWithBytes:"x" length:1] writeToFile:file atomically:NO], "the test's file");
        // A file URL's path is the file system's spelling of the name, its accents decomposed. The path a file reference
        // URL resolves to is that and more: /var reads as /private/var.
        NSString *filePath = [NSURL fileURLWithPath:file].path;
        NSString *folderPath = [NSURL fileURLWithPath:folder isDirectory:YES].path;
        CHECK([filePath compare:file] == NSOrderedSame && [folderPath compare:folder] == NSOrderedSame,
              "the same names, canonically");
        NSString *resolvedFile = [NSURL fileURLWithPath:file].fileReferenceURL.path;
        NSString *resolvedFolder = [NSURL fileURLWithPath:folder isDirectory:YES].fileReferenceURL.path;
        CHECK(resolvedFile != nil && resolvedFolder != nil, "both resolve");

        checkRoundTrip("file URL", [NSURL fileURLWithPath:file], "file:" + text(filePath));
        NSURL *fileReference = [NSURL fileURLWithPath:file].fileReferenceURL;
        CHECK(fileReference.isFileReferenceURL, "a file reference URL");
        CHECK([fileReference.absoluteString hasPrefix:@"file:///.file/id="], "written by id");
        checkRoundTrip("file reference URL", fileReference, "file:" + text(resolvedFile));
        checkRoundTrip("folder URL", [NSURL fileURLWithPath:folder isDirectory:YES], "file:" + text(folderPath));
        checkRoundTrip("folder reference URL", [NSURL fileURLWithPath:folder isDirectory:YES].fileReferenceURL,
                       "file:" + text(resolvedFolder));
        checkRoundTrip("schemeless absolute path", [NSURL URLWithString:@"/Music/An%20Album/01%20Track%20%231.mp3"],
                       "file:/Music/An Album/01 Track #1.mp3");
        checkRoundTrip("relative file URL",
                       [NSURL URLWithString:@"02%20Track.mp3" relativeToURL:[NSURL fileURLWithPath:@"/Music/An Album/"
                                                                                      isDirectory:YES]],
                       "file:/Music/An Album/02 Track.mp3");
        checkRoundTrip("web URL with a query", [NSURL URLWithString:@"https://example.com/a/b%20c.mp3?sig=a%2Fb&n=1#t"],
                       "web:https://example.com/a/b%20c.mp3?sig=a%2Fb&n=1#t");
        checkRoundTrip("web URL with its own scheme", [NSURL URLWithString:@"tidal://track/12345"], "web:tidal://track/12345");

        g_context = "what doesn't come back";
        CHECK(importURLFromString(std::string("\xff\xfe", 2)) == nil, "a string that isn't UTF-8: nil");

        [files removeItemAtPath:folder error:nil];
        g_context = "a file reference URL whose file has gone";
        NSURL *gone = importURLFromString(importURLString(fileReference));
        CHECK(gone.isFileReferenceURL, "still a file reference URL");
        CHECK(gone.path == nil && fileReference.path == nil, "neither resolves: the read is handed no path either way");
    }
    TEST_MAIN_END();
}
