//
//  ShellTrialFiles.mm
//  foo_simplaylist_mac
//
//  See ShellTrialFiles.h.
//

#import "ShellTrialFiles.h"

#import <CommonCrypto/CommonDigest.h>

#include "AtomicFile.h"

#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

namespace simplaylist {

namespace {

std::string lastComponent(const std::string &path) {
    const size_t slash = path.find_last_of('/');
    return slash == std::string::npos ? path : path.substr(slash + 1);
}

std::string errorText(int error) { return std::string(strerror(error)); }

void note(std::vector<std::string> *trace, const char *step, const std::string &name) {
    if (trace) trace->push_back(std::string(step) + ":" + name);
}

// fsync of the folder, so a rename or unlink in it is on disk. Returns 0 or an errno.
int syncFolder(const std::string &directory, std::vector<std::string> *trace) {
    const int fd = open(directory.c_str(), O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0) return errno;
    int failure = fsync(fd) == 0 ? 0 : errno;
    close(fd);
    if (failure == 0) note(trace, "folder-sync", lastComponent(directory));
    return failure;
}

std::string describeFailure(const std::string &name, const DurableWriteResult &result) {
    return name + ": " + result.stage + " failed: " + errorText(result.error);
}

}  // namespace

ShellFileRead readShellTrialFile(const std::string &path, size_t maxBytes, const std::string &label) {
    ShellFileRead read;
    // O_NONBLOCK, so a FIFO under the name can't hold the open; it's refused below as not a regular file.
    const int fd = open(path.c_str(), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        const int error = errno;
        if (error == ENOENT || error == ENOTDIR) return read;  // no file at that path
        read.state = ShellFileState::Refused;
        read.reason = error == ELOOP ? label + " is a symbolic link" : label + ": " + errorText(error);
        return read;
    }
    struct stat info;
    if (fstat(fd, &info) != 0) {
        read.state = ShellFileState::Refused;
        read.reason = label + ": " + errorText(errno);
        close(fd);
        return read;
    }
    if (!S_ISREG(info.st_mode)) {
        read.state = ShellFileState::Refused;
        read.reason = label + " isn't a regular file";
        close(fd);
        return read;
    }
    const std::string tooLarge = label + " is larger than " + std::to_string(maxBytes / 1024) + " KiB";
    if (info.st_size < 0 || (uint64_t)info.st_size > maxBytes) {
        read.state = ShellFileState::Refused;
        read.reason = tooLarge;
        close(fd);
        return read;
    }
    // Up to one byte past the limit, in case the file grew since the stat.
    std::string bytes;
    bytes.resize(maxBytes + 1);
    size_t filled = 0;
    while (filled < bytes.size()) {
        const ssize_t got = ::read(fd, &bytes[filled], bytes.size() - filled);
        if (got < 0) {
            if (errno == EINTR) continue;
            read.state = ShellFileState::Refused;
            read.reason = label + ": " + errorText(errno);
            close(fd);
            return read;
        }
        if (got == 0) break;
        filled += (size_t)got;
    }
    close(fd);
    if (filled > maxBytes) {
        read.state = ShellFileState::Refused;
        read.reason = tooLarge;
        return read;
    }
    bytes.resize(filled);
    read.state = ShellFileState::Present;
    read.bytes = std::move(bytes);
    return read;
}

std::string shellTrialSha256(const std::string &bytes) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes.data(), (CC_LONG)bytes.size(), digest);
    static const char kHex[] = "0123456789abcdef";
    std::string hex;
    hex.reserve(CC_SHA256_DIGEST_LENGTH * 2);
    for (unsigned char byte : digest) {
        hex.push_back(kHex[byte >> 4]);
        hex.push_back(kHex[byte & 0x0f]);
    }
    return hex;
}

DurableWriteResult writeFileDurably(const std::string &directory, const std::string &name, const std::string &bytes,
                                    std::vector<std::string> *trace) {
    DurableWriteResult result;
    const std::string path = directory + "/" + name;
    const std::string temp = directory + "/." + name + ".simplaylist-tmp";
    auto fail = [&](const char *stage, int error) {
        result.error = error != 0 ? error : EIO;
        result.stage = stage;
        return result;
    };

    // A temp file left by a crash goes first. O_EXCL and O_NOFOLLOW then make sure the bytes go to a new file of
    // this name, never through a link someone left there.
    unlink(temp.c_str());
    const int fd = open(temp.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0644);
    if (fd < 0) return fail("open", errno);
    if (!writeAll(fd, bytes.data(), bytes.size())) {
        const int error = errno;
        close(fd);
        unlink(temp.c_str());
        return fail("write", error);
    }
    note(trace, "write", name);
    // F_FULLFSYNC asks the drive to flush its own cache too. A volume that doesn't support it (some network and
    // FAT volumes) gets the plain fsync, as SQLite does.
    if (fcntl(fd, F_FULLFSYNC) == 0) {
        note(trace, "fullfsync", name);
    } else if (fsync(fd) == 0) {
        note(trace, "fsync", name);
    } else {
        const int error = errno;
        close(fd);
        unlink(temp.c_str());
        return fail("sync", error);
    }
    if (close(fd) != 0) {
        const int error = errno;
        unlink(temp.c_str());
        return fail("write", error);
    }
    if (rename(temp.c_str(), path.c_str()) != 0) {
        const int error = errno;
        unlink(temp.c_str());
        return fail("rename", error);
    }
    result.renamed = true;
    note(trace, "rename", name);
    if (const int error = syncFolder(directory, trace)) return fail("folder sync", error);
    const ShellFileRead back = readShellTrialFile(path, bytes.size(), name);
    if (back.state != ShellFileState::Present || back.bytes != bytes) return fail("read back", EIO);
    note(trace, "read-back", name);
    return result;
}

int removeFileDurably(const std::string &directory, const std::string &name, std::vector<std::string> *trace) {
    const std::string path = directory + "/" + name;
    if (unlink(path.c_str()) != 0 && errno != ENOENT) return errno;
    note(trace, "unlink", name);
    return syncFolder(directory, trace);
}

ShellTrialFiles::ShellTrialFiles(std::string profileDirectory) : profile_(std::move(profileDirectory)) {
    while (profile_.size() > 1 && profile_.back() == '/') profile_.pop_back();
}

std::string ShellTrialFiles::layoutPath() const { return profile_ + "/" + kLayoutName; }
std::string ShellTrialFiles::folderPath() const { return profile_ + "/" + kFolderName; }
std::string ShellTrialFiles::savedPath() const { return folderPath() + "/" + kSavedName; }
std::string ShellTrialFiles::statePath() const { return folderPath() + "/" + kStateName; }
std::string ShellTrialFiles::editedPath() const { return folderPath() + "/" + kEditedName; }
std::string ShellTrialFiles::previousPath() const { return folderPath() + "/" + kPreviousName; }

ShellFileRead ShellTrialFiles::readLayout() const {
    // No profile path (the host's isn't a file:// URL): nothing under the root folder is ever read or written.
    if (profile_.empty()) {
        ShellFileRead read;
        read.state = ShellFileState::Refused;
        read.reason = "the foobar2000 profile isn't a local folder";
        return read;
    }
    return readShellTrialFile(layoutPath(), kShellTrialMaxLayoutBytes, kLayoutName);
}

ShellTrialFiles::Snapshot ShellTrialFiles::snapshot() const {
    Snapshot s;
    s.layout = readLayout();
    s.facts.layout = s.layout.state;
    if (s.layout.state == ShellFileState::Present) {
        s.facts.layoutSha256 = shellTrialSha256(s.layout.bytes);
        s.facts.layoutUsesShell = layoutUsesShell(s.layout.bytes);
    } else if (s.layout.state == ShellFileState::Refused) {
        s.facts.layoutReason = s.layout.reason;
    }
    if (profile_.empty()) return s;  // Error, from the layout's refusal

    s.state = readShellTrialFile(statePath(), kMaxStateBytes, kStateName);
    s.facts.stateFile = s.state.state;
    if (s.state.state == ShellFileState::Present) s.facts.record = decodeShellTrialRecord(s.state.bytes);

    // The saved copy only matters with a record.
    if (s.state.state != ShellFileState::Absent) {
        s.saved = readShellTrialFile(savedPath(), kShellTrialMaxLayoutBytes, kSavedName);
        s.facts.saved = s.saved.state;
        if (s.saved.state == ShellFileState::Present) {
            s.facts.savedSha256 = shellTrialSha256(s.saved.bytes);
            s.facts.savedBytes = s.saved.bytes.size();
        }
    }
    return s;
}

ShellTrialFacts ShellTrialFiles::facts() const { return snapshot().facts; }

int ShellTrialFiles::ensureFolder() const {
    const std::string folder = folderPath();
    struct stat info;
    if (lstat(folder.c_str(), &info) == 0) return S_ISDIR(info.st_mode) ? 0 : ENOTDIR;
    if (errno != ENOENT) return errno;
    if (mkdir(folder.c_str(), 0755) != 0) return errno;
    note(trace_, "mkdir", kFolderName);
    return syncFolder(profile_, trace_);
}

namespace {

std::string refusalReason(ShellTrialMode mode, const ShellTrialFacts &facts) {
    switch (mode) {
        case ShellTrialMode::Ready: return "no switch to JL Shell is recorded";
        case ShellTrialMode::AlreadyShell: return "the layout already uses JL Shell";
        case ShellTrialMode::InShell:
        case ShellTrialMode::InShellEdited: return "the layout was already switched to JL Shell";
        case ShellTrialMode::LayoutChanged: return "the layout changed since the last trial";
        case ShellTrialMode::OwnLayout: return "UI-Layout.txt is already the saved layout";
        case ShellTrialMode::BackupDamaged:
            return facts.record ? "the saved layout doesn't match its checksum" : "the trial's state.txt can't be read";
        case ShellTrialMode::Error: return facts.layoutReason;
    }
    return "unknown mode";
}

bool isOneAsciiLine(const std::string &line) {
    if (line.empty() || line.size() > kShellTrialMaxLayoutBytes) return false;
    for (char c : line) {
        if (c < 0x20 || c > 0x7e) return false;
    }
    return true;
}

}  // namespace

ShellTrialFiles::Outcome ShellTrialFiles::switchToShell(const std::string &line, int64_t now) {
    using Result = Outcome::Result;
    Outcome out;
    const Snapshot s = snapshot();
    out.modeBefore = shellTrialMode(s.facts);

    if (!isOneAsciiLine(line) || !layoutUsesShell(line)) {
        out.result = Result::Refused;
        out.reason = "the layout line isn't one ASCII line that uses JL Shell";
        return out;
    }
    if (!shellTrialCanSwitch(out.modeBefore)) {
        out.result = Result::Refused;
        out.reason = refusalReason(out.modeBefore, s.facts);
        return out;
    }

    const bool existed = s.layout.state == ShellFileState::Present;
    const std::string original = existed ? s.layout.bytes : std::string();
    const std::string folder = folderPath();

    if (const int error = ensureFolder()) {
        out.result = Result::Failed;
        out.reason = std::string(kFolderName) + ": " + errorText(error);
        return out;
    }

    // N17: from LayoutChanged, the older saved copy (it matches its record, or the mode would be BackupDamaged) is kept
    // as UI-Layout.saved.previous.txt first, replacing any earlier one. Then the record left behind goes: it describes
    // that older copy, so after the new saved copy below it would read as BackupDamaged. Without it a crash at any
    // later step reads as a switch from Ready would. Until the record is gone nothing has changed but the kept copy.
    if (out.modeBefore == ShellTrialMode::LayoutChanged) {
        const DurableWriteResult previous = writeFileDurably(folder, kPreviousName, s.saved.bytes, trace_);
        if (!previous.ok()) {
            out.result = Result::Failed;
            out.reason = describeFailure(kPreviousName, previous);
            return out;
        }
        if (const int error = removeFileDurably(folder, kStateName, trace_)) {
            out.result = Result::Failed;
            out.reason = std::string(kStateName) + ": remove failed: " + errorText(error);
            return out;
        }
    }

    // 2. The layout as it is, durable before anything else changes.
    const DurableWriteResult saved = writeFileDurably(folder, kSavedName, original, trace_);
    if (!saved.ok()) {
        out.result = Result::Failed;
        out.reason = describeFailure(kSavedName, saved);
        return out;
    }
    if (!continueAfter(ShellTrialStep::AfterSaved)) {
        out.result = Result::Stopped;
        return out;
    }

    // 3. The record.
    ShellTrialRecord record;
    record.savedSha256 = shellTrialSha256(original);
    record.savedBytes = original.size();
    record.existed = existed;
    record.writtenSha256 = shellTrialSha256(line);
    record.switchedAt = now;
    out.record = record;
    const DurableWriteResult state = writeFileDurably(folder, kStateName, encodeShellTrialRecord(record), trace_);
    if (!state.ok()) {
        removeFileDurably(folder, kStateName, trace_);
        out.result = Result::Failed;
        out.reason = describeFailure(kStateName, state);
        return out;
    }
    if (!continueAfter(ShellTrialStep::AfterState)) {
        out.result = Result::Stopped;
        return out;
    }

    // 4. The line. Until the rename the old layout is still there, so the record goes again and nothing has changed.
    // After it, the record stays: the mode, and a restore, then go by what the file holds.
    const DurableWriteResult layout = writeFileDurably(profile_, kLayoutName, line, trace_);
    if (!layout.ok()) {
        out.result = Result::Failed;
        out.reason = describeFailure(kLayoutName, layout);
        out.layoutChanged = layout.renamed;
        if (!layout.renamed) removeFileDurably(folder, kStateName, trace_);
        return out;
    }
    out.layoutChanged = true;
    if (!continueAfter(ShellTrialStep::AfterLayout)) {
        out.result = Result::Stopped;
        return out;
    }
    out.result = Result::Done;
    return out;
}

ShellTrialFiles::Outcome ShellTrialFiles::restoreLayout() {
    using Result = Outcome::Result;
    Outcome out;
    const Snapshot s = snapshot();
    out.modeBefore = shellTrialMode(s.facts);

    // 1. The saved copy matches its record, or nothing is written.
    if (out.modeBefore == ShellTrialMode::BackupDamaged) {
        out.result = Result::BackupDamaged;
        out.reason = refusalReason(out.modeBefore, s.facts);
        return out;
    }
    if (!shellTrialCanRestore(out.modeBefore)) {
        out.result = Result::Refused;
        out.reason = refusalReason(out.modeBefore, s.facts);
        return out;
    }
    const ShellTrialRecord record = *s.facts.record;
    out.record = record;
    const std::string folder = folderPath();
    if (const int error = ensureFolder()) {
        out.result = Result::Failed;
        out.reason = std::string(kFolderName) + ": " + errorText(error);
        return out;
    }

    // 2. A shell layout edited since the switch, or a classic layout changed after a record was left behind (N17), is
    // kept. No UI-Layout.txt is nothing to keep (N7).
    const bool keep =
        out.modeBefore == ShellTrialMode::InShellEdited || out.modeBefore == ShellTrialMode::LayoutChanged;
    if (keep && s.layout.state == ShellFileState::Present) {
        const DurableWriteResult edited = writeFileDurably(folder, kEditedName, s.layout.bytes, trace_);
        if (!edited.ok()) {
            out.result = Result::Failed;
            out.reason = describeFailure(kEditedName, edited);
            return out;
        }
        out.keptEdited = true;
    }
    if (!continueAfter(ShellTrialStep::BackAfterEditedCopy)) {
        out.result = Result::Stopped;
        return out;
    }

    // 3. The saved bytes back, or no file when there was none.
    if (record.existed) {
        const DurableWriteResult layout = writeFileDurably(profile_, kLayoutName, s.saved.bytes, trace_);
        if (!layout.ok()) {
            out.result = Result::Failed;
            out.reason = describeFailure(kLayoutName, layout);
            out.layoutChanged = layout.renamed;
            return out;
        }
    } else {
        if (const int error = removeFileDurably(profile_, kLayoutName, trace_)) {
            out.result = Result::Failed;
            out.reason = std::string(kLayoutName) + ": remove failed: " + errorText(error);
            out.layoutChanged = s.layout.state == ShellFileState::Present &&
                                readLayout().state == ShellFileState::Absent;
            return out;
        }
        struct stat info;
        if (lstat(layoutPath().c_str(), &info) == 0 || errno != ENOENT) {
            out.result = Result::Failed;
            out.reason = std::string(kLayoutName) + ": still there after its removal";
            return out;
        }
    }
    out.layoutChanged = true;
    if (!continueAfter(ShellTrialStep::BackAfterRestore)) {
        out.result = Result::Stopped;
        return out;
    }

    // 4. The record last. If it can't go, the layout is still restored and the mode reads OwnLayout, which is safe, but
    // the caller is told (N17): a record left behind is what makes a later classic edit read as LayoutChanged. A record
    // removed whose folder sync failed is gone as far as anything can tell, so that stays Done, with the reason.
    if (const int error = removeFileDurably(folder, kStateName, trace_)) {
        struct stat info;
        const bool stillThere = lstat(statePath().c_str(), &info) == 0 || errno != ENOENT;
        if (stillThere) {
            out.result = Result::RecordNotRemoved;
            out.reason = std::string(kStateName) + ": remove failed: " + errorText(error);
            return out;
        }
        out.reason = std::string(kStateName) + ": removed, but the folder sync failed: " + errorText(error);
    }
    out.result = Result::Done;
    return out;
}

}  // namespace simplaylist
