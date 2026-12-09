//
//  ShellTrial.h
//  foo_simplaylist_mac
//
//  The shell trial's rules (p9-design P9-9, P9-D17, D347, corrections N7, N14 and N17): the record a switch leaves in
//  <profile>/simplaylist_shell/state.txt, the one-line JL Shell layout a switch writes (`jl_shell` alone), whether a
//  layout already uses the shell, the loaded shell's version, and the trial's mode as a function of the files alone.
//
//  The mode needs no setting and no launch-time work: a crash between any two steps of a switch or a restore leaves
//  files whose mode says what is safe to do next. The files themselves are ShellTrialFiles' (ShellTrialFiles.h).
//
//  Pure C++: no SDK, no Foundation. Tested by Tests/ShellTrialTests.cpp.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <vector>

namespace simplaylist {

// The shell's layout name and the other names its match_name accepts (the shell's ComponentInfo.h, JL_LAYOUT_NAME and
// JL_LAYOUT_ALIASES), and the file name its componentversion reports (JL_COMPONENT_FILE).
inline constexpr const char *kShellElementName = "jl_shell";
inline constexpr const char *kShellLayoutNames[] = {"jl_shell", "JL Shell", "jl-shell", "foo_jl_shell"};
inline constexpr const char *kShellComponentFile = "foo_jl_shell";

// The largest layout file the trial reads or saves, as the sandbox's check_layout allows.
inline constexpr size_t kShellTrialMaxLayoutBytes = 65536;

// state.txt's format. A later build may add keys without changing it; a change of meaning changes it, and a record of
// another version reads as damaged.
inline constexpr int kShellTrialRecordVersion = 1;

// What a switch did: the layout it saved, and the line it wrote in its place.
struct ShellTrialRecord {
    int version = kShellTrialRecordVersion;
    std::string savedSha256;    // of UI-Layout.saved.txt, which holds the layout as it was (empty when it didn't exist)
    uint64_t savedBytes = 0;
    bool existed = true;        // false: there was no UI-Layout.txt, and a restore removes it
    std::string writtenSha256;  // of the line the switch wrote to UI-Layout.txt
    int64_t switchedAt = 0;     // seconds since 1970

    bool operator==(const ShellTrialRecord &other) const {
        return version == other.version && savedSha256 == other.savedSha256 && savedBytes == other.savedBytes &&
               existed == other.existed && writtenSha256 == other.writtenSha256 && switchedAt == other.switchedAt;
    }
};

namespace shell_trial_detail {

inline bool isLowerHex64(const std::string &text) {
    if (text.size() != 64) return false;
    for (char c : text) {
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
    }
    return true;
}

// Digits only, no sign, at most 18 of them, so the value always fits.
inline std::optional<uint64_t> parseUnsigned(const std::string &text) {
    if (text.empty() || text.size() > 18) return std::nullopt;
    uint64_t value = 0;
    for (char c : text) {
        if (c < '0' || c > '9') return std::nullopt;
        value = value * 10 + (uint64_t)(c - '0');
    }
    return value;
}

inline char lowerAscii(char c) { return (c >= 'A' && c <= 'Z') ? (char)(c - 'A' + 'a') : c; }

inline bool equalsIgnoringAsciiCase(const std::string &text, size_t at, const char *name, size_t length) {
    if (text.size() < at + length) return false;
    for (size_t i = 0; i < length; i++) {
        if (lowerAscii(text[at + i]) != lowerAscii(name[i])) return false;
    }
    return true;
}

}  // namespace shell_trial_detail

// One key=value line each, LF-terminated, in a fixed order.
inline std::string encodeShellTrialRecord(const ShellTrialRecord &record) {
    std::string text;
    text += "version=" + std::to_string(record.version) + "\n";
    text += "saved_sha256=" + record.savedSha256 + "\n";
    text += "saved_bytes=" + std::to_string(record.savedBytes) + "\n";
    text += std::string("existed=") + (record.existed ? "1" : "0") + "\n";
    text += "written_sha256=" + record.writtenSha256 + "\n";
    text += "switched_at=" + std::to_string(record.switchedAt) + "\n";
    return text;
}

// Unknown keys and blank lines are skipped, and a CR before the LF is allowed. Every known key must be there and
// well formed, the version must be this one, and a layout that didn't exist must have been saved as no bytes;
// anything else reads as nothing, which the mode takes as a damaged record.
inline std::optional<ShellTrialRecord> decodeShellTrialRecord(const std::string &text) {
    using namespace shell_trial_detail;
    std::optional<std::string> version, savedSha, savedBytes, existed, writtenSha, switchedAt;
    size_t start = 0;
    while (start < text.size()) {
        size_t end = text.find('\n', start);
        if (end == std::string::npos) end = text.size();
        std::string line = text.substr(start, end - start);
        start = end + 1;
        if (!line.empty() && line.back() == '\r') line.pop_back();
        if (line.empty()) continue;
        const size_t equals = line.find('=');
        if (equals == std::string::npos) return std::nullopt;
        const std::string key = line.substr(0, equals);
        std::string value = line.substr(equals + 1);
        if (key == "version") version = value;
        else if (key == "saved_sha256") savedSha = value;
        else if (key == "saved_bytes") savedBytes = value;
        else if (key == "existed") existed = value;
        else if (key == "written_sha256") writtenSha = value;
        else if (key == "switched_at") switchedAt = value;
    }
    if (!version || !savedSha || !savedBytes || !existed || !writtenSha || !switchedAt) return std::nullopt;

    ShellTrialRecord record;
    const auto versionValue = parseUnsigned(*version);
    if (!versionValue || *versionValue != (uint64_t)kShellTrialRecordVersion) return std::nullopt;
    record.version = kShellTrialRecordVersion;
    if (!isLowerHex64(*savedSha) || !isLowerHex64(*writtenSha)) return std::nullopt;
    record.savedSha256 = *savedSha;
    record.writtenSha256 = *writtenSha;
    const auto bytes = parseUnsigned(*savedBytes);
    if (!bytes || *bytes > kShellTrialMaxLayoutBytes) return std::nullopt;
    record.savedBytes = *bytes;
    if (*existed != "0" && *existed != "1") return std::nullopt;
    record.existed = *existed == "1";
    if (!record.existed && record.savedBytes != 0) return std::nullopt;
    const auto when = parseUnsigned(*switchedAt);
    if (!when) return std::nullopt;
    record.switchedAt = (int64_t)*when;
    return record;
}

// The suite's panels JL Shell's default layout uses, besides SimPlaylist: each true when its element resolves. The line
// no longer names them (D347); the sandbox's shell_trial still reports them (its elements= field).
struct ShellElements {
    bool albumArt = false;          // albumart_ext, a page
    bool spectrum = false;          // the visualisation pane
    bool plorg = false;             // the sidebar
    bool biography = false;         // the inspector
    bool playbackControls = false;  // the controls
    bool waveformSeekbar = false;   // the seekbar
};

// D347 (supersedes P9-D18): `jl_shell` alone, whatever resolves. The shell picks its layout and panels from its own
// Preferences page and leaves out what isn't installed; its frame meter is off unless the line says meter=1. ASCII, one
// line, no newline.
inline std::string shellLayoutLine(const ShellElements &) { return kShellElementName; }

// N14: the first non-empty line's element is one of the shell's names, compared without regard to ASCII case. A name
// counts when the line ends after it (trailing blanks allowed) or a space and a key=value parameter follow it, so
// "JL Shell", with its space, counts, and "jl_shellfoo" or "jl_shell2" don't.
inline bool layoutUsesShell(const std::string &bytes) {
    using namespace shell_trial_detail;
    // The first line with anything but blanks on it.
    size_t start = 0;
    std::string line;
    while (start < bytes.size()) {
        size_t end = bytes.find('\n', start);
        if (end == std::string::npos) end = bytes.size();
        std::string candidate = bytes.substr(start, end - start);
        start = end + 1;
        if (!candidate.empty() && candidate.back() == '\r') candidate.pop_back();
        if (candidate.find_first_not_of(" \t") != std::string::npos) {
            line = std::move(candidate);
            break;
        }
    }
    if (line.empty()) return false;
    const size_t at = line.find_first_not_of(" \t");
    for (const char *name : kShellLayoutNames) {
        const size_t length = std::char_traits<char>::length(name);
        if (!equalsIgnoringAsciiCase(line, at, name, length)) continue;
        const size_t after = at + length;
        const size_t next = line.find_first_not_of(" \t", after);
        if (next == std::string::npos) return true;  // the name ends the line
        if (next == after) continue;                 // more of a longer name, not this one
        // A parameter: a key with no blank in it, then '='.
        const size_t blank = line.find_first_of(" \t", next);
        const size_t equals = line.find('=', next);
        if (equals != std::string::npos && equals > next && (blank == std::string::npos || equals < blank)) return true;
    }
    return false;
}

// One componentversion entry: its file name and its version.
struct ComponentVersionEntry {
    std::string fileName;
    std::string version;
};

// A component's entry among the componentversion entries (P14, review I6/M8): the entries whose file name is
// `componentFile` (any ASCII case, with or without a folder before it or an extension after it). nullopt when none is;
// the first non-empty version among them; "" when every matching entry's version is empty (loaded, version unknown).
inline std::optional<std::string> componentVersionFrom(const std::vector<ComponentVersionEntry> &entries,
                                                       const char *componentFile) {
    using namespace shell_trial_detail;
    const size_t length = std::char_traits<char>::length(componentFile);
    std::optional<std::string> found;
    for (const ComponentVersionEntry &entry : entries) {
        const size_t slash = entry.fileName.find_last_of('/');
        const size_t at = slash == std::string::npos ? 0 : slash + 1;
        if (!equalsIgnoringAsciiCase(entry.fileName, at, componentFile, length)) continue;
        const size_t after = at + length;
        if (after != entry.fileName.size() && entry.fileName[after] != '.') continue;
        if (!entry.version.empty()) return entry.version;
        found = std::string();
    }
    return found;
}

// N14: the loaded shell's version, from the entry whose file name is foo_jl_shell (componentVersionFrom). What the host
// reports as the file name on the Mac is unverified, so no match, or an empty version, means the version is unknown,
// and what goes by it falls back to whether jl_shell resolves.
inline std::optional<std::string> shellVersionFrom(const std::vector<ComponentVersionEntry> &entries) {
    std::optional<std::string> version = componentVersionFrom(entries, kShellComponentFile);
    if (version && version->empty()) return std::nullopt;
    return version;
}

// The trial's mode (P9-9, N7, N17):
//   Ready          no record, and the layout doesn't use the shell: Switch is offered.
//   AlreadyShell   no record, and the layout already uses the shell: nothing to switch.
//   InShell        the layout is the line the switch wrote: Back is offered.
//   InShellEdited  the layout uses the shell and is neither the written line nor the saved one, or there is no layout
//                  file where the switch saved one: Back keeps the layout first, when there is one.
//   LayoutChanged  the layout doesn't use the shell and is neither the written line nor the saved one: the user changed
//                  a classic layout after a record was left behind (a manual restore, a crash after the record was
//                  written, or a state.txt that couldn't be removed). Both are offered: Switch keeps the older saved
//                  copy as UI-Layout.saved.previous.txt first, Back keeps the current layout first (N17, D297).
//   OwnLayout      the layout is the saved one: a switch that never wrote the layout, or a restore that crashed before
//                  removing state.txt. Both are safe, it shows as Ready, and the next switch replaces the record.
//   BackupDamaged  the record can't be read, or the saved copy is missing or doesn't match it: nothing is restored.
//   Error          the current layout can't be read (a symbolic link, not a regular file, too large, unreadable).
enum class ShellTrialMode : uint8_t {
    Ready,
    AlreadyShell,
    InShell,
    InShellEdited,
    LayoutChanged,
    OwnLayout,
    BackupDamaged,
    Error
};

inline const char *shellTrialModeName(ShellTrialMode mode) {
    switch (mode) {
        case ShellTrialMode::Ready: return "ready";
        case ShellTrialMode::AlreadyShell: return "already_shell";
        case ShellTrialMode::InShell: return "in_shell";
        case ShellTrialMode::InShellEdited: return "in_shell_edited";
        case ShellTrialMode::LayoutChanged: return "layout_changed";
        case ShellTrialMode::OwnLayout: return "own_layout";
        case ShellTrialMode::BackupDamaged: return "backup_damaged";
        case ShellTrialMode::Error: return "error";
    }
    return "error";
}

// What a file read found. Refused: it is there but can't be taken (see ShellTrialFiles' readLayout).
enum class ShellFileState : uint8_t { Absent, Present, Refused };

// What the mode goes by, all of it read from the files.
struct ShellTrialFacts {
    ShellFileState layout = ShellFileState::Absent;  // UI-Layout.txt
    std::string layoutSha256;                       // when Present
    bool layoutUsesShell = false;                   // when Present
    std::string layoutReason;                       // when Refused

    ShellFileState stateFile = ShellFileState::Absent;  // state.txt
    std::optional<ShellTrialRecord> record;             // when stateFile is Present and it decoded

    ShellFileState saved = ShellFileState::Absent;  // UI-Layout.saved.txt
    std::string savedSha256;                        // when Present
    uint64_t savedBytes = 0;                        // when Present
};

inline ShellTrialMode shellTrialMode(const ShellTrialFacts &facts) {
    if (facts.layout == ShellFileState::Refused) return ShellTrialMode::Error;
    if (facts.stateFile == ShellFileState::Absent) {
        const bool shell = facts.layout == ShellFileState::Present && facts.layoutUsesShell;
        return shell ? ShellTrialMode::AlreadyShell : ShellTrialMode::Ready;
    }
    if (facts.stateFile == ShellFileState::Refused || !facts.record) return ShellTrialMode::BackupDamaged;
    const ShellTrialRecord &record = *facts.record;
    if (facts.saved != ShellFileState::Present || facts.savedSha256 != record.savedSha256 ||
        facts.savedBytes != record.savedBytes) {
        return ShellTrialMode::BackupDamaged;
    }
    if (facts.layout == ShellFileState::Present && facts.layoutSha256 == record.writtenSha256) {
        return ShellTrialMode::InShell;
    }
    const bool layoutIsSaved = record.existed
                                   ? (facts.layout == ShellFileState::Present && facts.layoutSha256 == record.savedSha256)
                                   : facts.layout == ShellFileState::Absent;
    if (layoutIsSaved) return ShellTrialMode::OwnLayout;
    // N17: a classic layout that is neither is the user's own change after a record was left behind, not an edited
    // shell layout. No layout file where the switch saved one stays InShellEdited: nothing of SimPlaylist's removes it,
    // and Back then has nothing to keep (N7).
    if (facts.layout == ShellFileState::Present && !facts.layoutUsesShell) return ShellTrialMode::LayoutChanged;
    return ShellTrialMode::InShellEdited;
}

// A switch may start from Ready, OwnLayout or LayoutChanged only, and a restore from InShell, InShellEdited or
// LayoutChanged.
inline bool shellTrialCanSwitch(ShellTrialMode mode) {
    return mode == ShellTrialMode::Ready || mode == ShellTrialMode::OwnLayout || mode == ShellTrialMode::LayoutChanged;
}
inline bool shellTrialCanRestore(ShellTrialMode mode) {
    return mode == ShellTrialMode::InShell || mode == ShellTrialMode::InShellEdited ||
           mode == ShellTrialMode::LayoutChanged;
}

}  // namespace simplaylist
