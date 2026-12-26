//
//  IntakePath.h
//  foo_jl_intake
//
//  Path normalisation shared by both sides of the root match: playlist row
//  paths (foobar2000) and root paths from `intake status --json` (the CLI).
//  Both must reach the same byte string for the same folder, or a release is
//  silently undecorated (PLAN.md risk 4: NFC/NFD and `/private` mismatches).
//
//  Steps, in order:
//   1. A leading "file://" (any case) is stripped by hand, never through
//      NSURL: foobar2000 writes the native path unencoded after it, and
//      NSURL rejects paths with spaces (album_art TrackMetadata.mm).
//   2. Lexical normalisation: "//" collapses, "." segments drop, ".." pops a
//      segment (and stays at "/" at the top), and a trailing "/" goes, except
//      for "/" itself. No filesystem access at all: no realpath, symlinks are
//      not followed, "/private" is kept as written, "~" is not expanded.
//      This runs on the decorate path and must never stat() a NAS path.
//   3. Unicode NFC, skipped for pure-ASCII paths.
//
//  Only native POSIX paths and file:// are handled. Other schemes
//  (mac-volume://, http://, ...) are reported as UnhandledScheme: Integration
//  converts them to native paths first (IntakeNativePath, PLAN.md B3), which
//  keeps this module free of the foobar2000 SDK.
//
//  With path::Style::Windows, steps 2 and 3 are the same for drive and share
//  paths ("D:\Music", "\\nas\music", with "file://" before them or not).
//  The key is written with '/' and an upper-case drive letter: "D:/Music",
//  "//nas/music/Album". So whoever takes a key apart cuts it at '/' in either
//  style; only the root of a drive or a share ends in one ("D:/",
//  "//nas/music/"). A path without a drive or share is Relative.
//
//  Matching after normalisation stays byte-exact and case-sensitive.
//
//  The result is a match key, never a path for filesystem access. NFC
//  rewrites the bytes of names stored decomposed (SMB shares, HFS+), and an
//  NFC spelling of such a name does not stat. Keep the original spelling for
//  any I/O (IntakeRoot.rootPath).
//
//  Keys from another namespace must start with '/' to pass; anything else is
//  Relative. A mount-alias key (PLAN.md B3, IntakeMountAliases) is therefore
//  spelled "/smbfs:<share>/<relative>", not "smbfs:<share>/<relative>".
//  A second pass returns the same bytes, so a caller may normalise, rewrite,
//  and let the index normalise again. The exception is a Tibetan vowel sign
//  U+0F73, U+0F75 or U+0F81 after another combining mark: the first pass
//  takes it apart, and only the second puts its parts in order.
//
//  Cost: the common case (already-normal ASCII, with or without file://)
//  is one scan of the input with no allocation. Other
//  ASCII input costs one copy into the caller's buffer. Only non-ASCII input
//  goes through Unicode normalization.
//
//  Thread-safety: all functions are reentrant; there is no shared state.
//

#pragma once

#include <optional>
#include <string>
#include <string_view>

#include "common/Base.h"
#include "common/Path.h"

JL_COMPONENT_BEGIN(intake)

enum class PathStatus {
    Ok,              // The normalised absolute path is in `out`.
    Empty,           // Empty input, or "file://" with nothing after it.
    Relative,        // No scheme and no leading '/', e.g. "a/b", "~/x", "file:/x".
    UnhandledScheme, // A scheme other than file://, or file://host/... .
};

// Normalises `input` (UTF-8). On Ok, `out` views either `input` itself (when
// it was already normal ASCII, so nothing was copied) or `buffer`, which the
// caller owns and may reuse across calls to keep its capacity. `out` is valid
// until `input` or `buffer` changes. On any other status `out` is empty.
// `input` may view `buffer`'s own storage (normalising in place); the call
// then copies the input first, which costs one allocation.
//
// Invalid UTF-8 cannot be normalised to NFC; such input is still lexically
// normalised and returned as Ok with its bytes otherwise unchanged, so an
// exact byte match remains possible. For the byte A9 see composed().
//
// There is no default style: a path of the other one is Relative, which most
// callers pass over without a word.
PathStatus normalizePath(std::string_view input, std::string &buffer, std::string_view &out,
                         path::Style style);

// Convenience overload that always copies the result into `out` (cleared on
// any status other than Ok).
PathStatus normalizePath(std::string_view input, std::string &out, path::Style style);

// A key of normalizePath() written as the style writes paths: with "\" on
// Windows, unchanged otherwise.
std::string pathOfKey(std::string_view key, path::Style style);

// The ASCII folder of a path that normalizePath() would send through NFC,
// so a lookup can rule the path out before paying for normalization
// (IntakeView::mayHaveRecord). For `input` (a native path or file://) with
// a non-ASCII byte: true, with `head` viewing the native part of `input` up
// to the last '/' before the first non-ASCII byte. The match key of `input`
// then lies strictly under the match key of `head`, which is ASCII and so
// needs no NFC: NFC never changes ASCII text that ends in a '/' (a '/'
// composes with nothing and is never reordered), and lexical normalisation
// can only reach into `head` through a ".." segment after it. False, with
// `head` empty, for an ASCII path (its full normalisation is cheap anyway),
// another scheme or a relative path, a non-ASCII byte in the first segment
// (no folder before it), or a ".." segment after the head.
bool asciiFolderOf(std::string_view input, std::string_view &head);

// `s` with each byte A9 where a character should begin as U+FFFD: that byte
// alone has always been read so. Anything else that is not UTF-8 stays, and
// stays invalid.
std::string withStrayA9Replaced(std::string_view s);

// `s` in NFC, or nothing when it has to stay as it is: when it is not valid
// UTF-8, and when it holds old Hangul letters that text::normalize would turn
// into U+FFFD (a key made of those would match other names too). A byte A9
// where a character should begin counts as U+FFFD, not as invalid, because
// keys have always been made that way.
std::optional<std::string> composed(std::string_view s);

// The key of the folder that holds `key`, or "" for a root: "/a" for "/a/b",
// "/" for "/a", "D:/" for "D:/Music", "//nas/music/" for "//nas/music/Album".
std::string_view parentKey(std::string_view key);

// `key` is `base` or lies under it (both keys of normalizePath()), byte-exact
// or ignoring ASCII case. Folding keeps lengths, so key.substr(base.size())
// is then the rest of `key`.
bool isKeyUnder(std::string_view key, std::string_view base, bool foldCase);

// `name`, which may hold '/', in the folder `directory`: a path for the disk.
std::string pathInFolder(std::string_view directory, std::string_view name, path::Style style);

// The name a path is shown by, spelled as in `path`: its last component, "C:"
// for "C:\", "" for "/" and "".
std::string lastComponent(const std::string &path, path::Style style);

// "Ok", "Empty", "Relative" or "UnhandledScheme", for log lines.
const char *pathStatusName(PathStatus status);

JL_COMPONENT_END
