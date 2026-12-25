//
//  MirrorIndex.h
//  foo_plorg
//
//  Pure logic behind %plorg_mirror_status%: which share paths map onto the
//  mirror SSD, the per-path key, what the SSD walk leaves out and the field
//  value table. See docs/shadow-link.md.
//

#pragma once

#include "common/Path.h"

#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

// A folder whose foobar2000 paths map onto the SSD. Built from an absolute
// path as "file://" + path + "/": tilde expanded, symlinks not resolved, never
// an NSURL string form. foobar2000 file:// paths are raw UTF-8 and are never
// percent-decoded here.
struct MirrorPrefix {
    std::string raw;         // "file:///Users/me/Music/NAS/music/"
    std::string nfc;         // NFC form of raw (equals raw when ascii)
    bool ascii = true;       // raw has no byte >= 0x80
    size_t byteHeadLen = 0;  // leading bytes of raw that a path must share byte for byte
    std::string folded;      // raw folded; with Windows rules only, where case doesn't count.
                             // The three above don't matter then.
};

// "~" or "~/..." expanded with home; trailing slashes stripped; "." and ".."
// resolved lexically. Returns "" unless the result is absolute and not "/".
// With Windows rules a drive ("Z:\") and a share ("\\nas\music\") may be the
// folder, a server alone and a path in "\\?\" or "\\.\" may not.
std::string normalizeFolderSetting(const std::string &setting, const std::string &home,
                                   path::Style style = path::kNative);

// Prefix for an absolute folder path (see normalizeFolderSetting). False when
// the folder is not usable.
bool makePrefix(const std::string &absoluteFolder, MirrorPrefix &out, path::Style style = path::kNative);

// Absolute target of a symlink at linkPath whose readlink() text is target
// (relative targets resolve against the link's folder). "" when unusable.
std::string resolveLinkTarget(const std::string &linkPath, const std::string &target,
                              path::Style style = path::kNative);

// True when path equals mountPath or lies below it (component boundary).
bool pathIsAtOrBelow(const std::string &path, const std::string &mountPath, path::Style style = path::kNative);

// "Folder on the SSD" setting: relative, empty = disk root. Refuses a leading
// "/" and any ".." component; strips "." components and extra slashes. With
// Windows rules it refuses drives too, and writes "\".
bool normalizeSubfolder(const std::string &setting, std::string &out, path::Style style = path::kNative);

// Key of a path relative to the share folder / SSD folder: the UTF-8 bytes
// case folded and NFC normalized (so NFD and NFC names, and names differing in
// case, get one key, like exFAT treats them), hashed with 64-bit FNV-1a. The
// separators are those of foobar2000's paths: "\" on Windows.
uint64_t keyForRelativePath(const char *rel, size_t len);

// Key for a foobar2000 track path when it lies under one of prefixes (first
// match wins). False for anything else: other schemes (unpack://,
// mac-volume://, http://), other folders, the prefix folder itself.
bool keyForTrackPath(const char *path, size_t len,
                     const std::vector<MirrorPrefix> &prefixes, uint64_t &outKey);

// SSD walk exclusions (any depth).
bool isExcludedDirName(const char *name);
bool isExcludedFileName(const char *name);

// --- Field values ---------------------------------------------------------

enum class MirrorState : uint8_t {
    Off = 0,       // feature off or not set up: field absent for every track
    NotConnected,  // SSD not mounted
    Indexing,      // mounted, no index: first scan after connect or a settings change
    Ready,         // index valid for this mount
    ScanFailed,    // mounted, no index, a scan failed: field absent, also during retries
};

enum class MirrorValue : uint8_t {
    None = 0,      // field absent ([%plorg_mirror_status%] collapses)
    OnSSD,
    NotOnSSD,
    NotConnected,
    Indexing,
};

// Immutable once published; shared between threads by shared_ptr.
struct MirrorSnapshot {
    MirrorState state = MirrorState::Off;
    std::vector<MirrorPrefix> prefixes;
    uint64_t mountGeneration = 0;
    std::shared_ptr<const std::vector<uint64_t>> index;  // sorted unique keys; set when Ready
};

// snap may be null (service not started): None.
MirrorValue mirrorValueForPath(const MirrorSnapshot *snap, const char *path, size_t len);

// Field text, or nullptr for None.
const char *mirrorValueText(MirrorValue value);

// True when every track gets the same value from a and b, judged from state,
// prefixes and index alone (null counts as Off).
bool mirrorSnapshotsEquivalent(const MirrorSnapshot *a, const MirrorSnapshot *b);

JL_COMPONENT_END
