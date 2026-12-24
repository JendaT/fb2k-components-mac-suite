//
//  ArtStore.mm
//  foo_simplaylist_mac
//
//  See ArtStore.h. A file is a 24-byte header and the payload:
//
//    0   4  "SPA1"
//    4   1  kind: 0 no art, 1 JPEG, 2 PNG
//    5   1  flags: bit 0 noArtSeen, outside both hashes
//    6   2  zero
//    8   8  source hash, 0 for no art
//   16   8  payload hash, which catches a torn file
//   24   n  payload, empty for no art
//
//  A change of format means a new magic, and old files age out.
//

#import "ArtStore.h"

#import <CommonCrypto/CommonDigest.h>

#include "AtomicFile.h"

#include <algorithm>
#include <cerrno>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <memory>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>
#include <vector>

namespace simplaylist::art {

namespace {

constexpr char kMagic[4] = {'S', 'P', 'A', '1'};
constexpr size_t kHeaderBytes = 24;
constexpr off_t kMaxFileBytes = 16 << 20;  // A 512 px PNG is about 1 MB at the very worst.
constexpr uint8_t kFlagNoArtSeen = 1;
constexpr time_t kTouchAfterSeconds = 24 * 60 * 60;
constexpr char kFileSuffix[] = ".art";
constexpr char kTempSuffix[] = ".tmp";
constexpr char kTrashInfix[] = ".trash.";

uint64_t firstEightBytesOfSha256(const void *bytes, size_t length) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes, (CC_LONG)length, digest);
    uint64_t value;
    memcpy(&value, digest, sizeof(value));
    return value;
}

std::string hexName(const std::string &key) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(key.data(), (CC_LONG)key.size(), digest);
    static const char kDigits[] = "0123456789abcdef";
    std::string name;
    name.reserve(32);
    for (int i = 0; i < 16; i++) {
        name.push_back(kDigits[digest[i] >> 4]);
        name.push_back(kDigits[digest[i] & 15]);
    }
    return name;
}

bool hasSuffix(const char *name, const char *suffix) {
    const size_t nameLength = strlen(name);
    const size_t suffixLength = strlen(suffix);
    return nameLength >= suffixLength && strcmp(name + nameLength - suffixLength, suffix) == 0;
}

bool validKind(uint8_t kind) {
    return kind <= (uint8_t)ArtKind::Png;
}

// Everything but the payload's hash, which takes the payload.
bool headerIsSound(const uint8_t *bytes) {
    if (memcmp(bytes, kMagic, sizeof(kMagic)) != 0 || !validKind(bytes[4])) return false;
    return bytes[6] == 0 && bytes[7] == 0;
}

uint64_t readHash(const uint8_t *at) {
    uint64_t value;
    memcpy(&value, at, sizeof(value));
    return value;
}

bool readWhole(int fd, void *into, size_t length) {
    char *at = (char *)into;
    while (length > 0) {
        const ssize_t got = read(fd, at, length);
        if (got < 0 && errno == EINTR) continue;
        if (got <= 0) return false;
        at += got;
        length -= (size_t)got;
    }
    return true;
}

uint64_t blockBytes(const struct stat &info) {
    return (uint64_t)info.st_blocks * 512;
}

// The disk's free space for an unprivileged writer, or nothing if it can't be read.
std::optional<uint64_t> freeBytesAt(const std::string &directory) {
    struct statfs info;
    if (statfs(directory.c_str(), &info) != 0) return std::nullopt;
    return (uint64_t)info.f_bavail * (uint64_t)info.f_bsize;
}

std::string parentOf(const std::string &path) {
    const size_t slash = path.rfind('/');
    return slash == std::string::npos ? std::string(".") : path.substr(0, slash);
}

std::string baseNameOf(const std::string &path) {
    const size_t slash = path.rfind('/');
    return slash == std::string::npos ? path : path.substr(slash + 1);
}

// Only what's directly in it, and that's all a store has. What the gate's closing cuts short stays. A
// symlink under this name is left, as this deletes by name and what it points at is somebody else's.
void removeTree(const std::string &path, ShutdownGate &gate) {
    const int fd = open(path.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return;
    DIR *directory = fdopendir(fd);
    if (!directory) {
        close(fd);
        return;
    }
    while (struct dirent *entry = readdir(directory)) {
        if (entry->d_type == DT_DIR) continue;
        if (gate.isShuttingDown()) {
            closedir(directory);
            return;
        }
        unlinkat(dirfd(directory), entry->d_name, 0);
    }
    closedir(directory);
    rmdir(path.c_str());
}

}  // namespace

std::string artStoreKey(const char *path, uint32_t subsong) {
    static const char kVolume[] = "mac-volume://";
    static const char kFile[] = "file://";
    const std::string_view text(path ? path : "");
    std::string key;
    key.reserve(text.size() + 12);
    if (text.rfind(kVolume, 0) == 0) {
        const size_t slash = text.find('/', sizeof(kVolume) - 1);
        if (slash != std::string_view::npos) {
            key.append("v:");
            key.append(text.substr(slash + 1));
        }
    } else if (text.rfind(kFile, 0) == 0) {
        key.append("f:");
        key.append(text.substr(sizeof(kFile) - 1));
    }
    if (key.empty()) {
        key.append("o:");
        key.append(text);
    }
    key.push_back('#');
    key.append(std::to_string(subsong));
    return key;
}

uint64_t artSourceHash(const void *bytes, size_t length) {
    return firstEightBytesOfSha256(bytes, length);
}

ArtStore::ArtStore(std::string directory, Limits limits, ShutdownGate &gate, std::function<void(const std::string &)> log)
    : m_directory(std::move(directory)),
      m_limits(limits),
      m_gate(gate),
      m_log(std::move(log)),
      m_background(dispatch_group_create()) {}

std::string ArtStore::pathFor(const std::string &key) const {
    return m_directory + "/" + hexName(key) + kFileSuffix;
}

// On every write, and it's one call if the directory is there. A profile is in Time Machine, and a
// backup of covers the next launch can fetch again is only churn.
void ArtStore::prepareDirectory() {
    if (mkdir(m_directory.c_str(), 0755) != 0) {
        if (errno != ENOENT) return;
        [[NSFileManager defaultManager] createDirectoryAtPath:@(m_directory.c_str())
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
    }
    NSURL *url = [NSURL fileURLWithPath:@(m_directory.c_str()) isDirectory:YES];
    [url setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
}

void ArtStore::logOnce(const std::string &line) {
    if (m_logged) return;
    m_logged = true;
    if (m_log) m_log(line);
}

std::optional<ArtEntry> ArtStore::read(const std::string &key, bool *corrupt) {
    const std::string path = pathFor(key);
    const int fd = open(path.c_str(), O_RDONLY | O_CLOEXEC);
    if (fd < 0) return std::nullopt;

    const auto bad = [&]() -> std::optional<ArtEntry> {
        close(fd);
        unlink(path.c_str());
        if (corrupt) *corrupt = true;
        return std::nullopt;
    };

    struct stat info;
    if (fstat(fd, &info) != 0 || !S_ISREG(info.st_mode) || info.st_size < (off_t)kHeaderBytes || info.st_size > kMaxFileBytes) {
        return bad();
    }
    NSMutableData *file = [NSMutableData dataWithLength:(NSUInteger)info.st_size];
    if (!readWhole(fd, file.mutableBytes, file.length)) return bad();

    const uint8_t *bytes = (const uint8_t *)file.bytes;
    if (!headerIsSound(bytes)) return bad();
    const size_t payloadBytes = file.length - kHeaderBytes;
    if (readHash(bytes + 16) != firstEightBytesOfSha256(bytes + kHeaderBytes, payloadBytes)) return bad();

    ArtEntry entry;
    entry.kind = (ArtKind)bytes[4];
    entry.noArtSeen = (bytes[5] & kFlagNoArtSeen) != 0;
    entry.sourceHash = readHash(bytes + 8);
    if (entry.kind == ArtKind::NoArt) {
        if (payloadBytes != 0 || entry.sourceHash != 0) return bad();
    } else {
        if (payloadBytes == 0) return bad();
        entry.payload = [file subdataWithRange:NSMakeRange(kHeaderBytes, payloadBytes)];
    }

    struct timeval now;
    gettimeofday(&now, nullptr);
    if (now.tv_sec - info.st_mtimespec.tv_sec > kTouchAfterSeconds) futimes(fd, nullptr);
    close(fd);
    return entry;
}

std::optional<ArtStore::Header> ArtStore::header(const std::string &key) {
    const int fd = open(pathFor(key).c_str(), O_RDONLY | O_CLOEXEC);
    if (fd < 0) return std::nullopt;
    uint8_t bytes[kHeaderBytes];
    const bool whole = readWhole(fd, bytes, sizeof(bytes));
    close(fd);
    if (!whole || !headerIsSound(bytes)) return std::nullopt;
    Header header;
    header.kind = (ArtKind)bytes[4];
    header.noArtSeen = (bytes[5] & kFlagNoArtSeen) != 0;
    header.sourceHash = readHash(bytes + 8);
    return header;
}

bool ArtStore::write(const std::string &key, const ArtEntry &entry) {
    const ShutdownGate::Entry place = m_gate.enter();
    if (!place) return false;

    prepareDirectory();
    // A disk that can't say what's free is no place to fill up.
    const std::optional<uint64_t> freeBytes = freeBytesAt(m_directory);
    if (!freeBytes) {
        logOnce("album art cache isn't saving: can't read the disk's free space");
        return false;
    }
    if (*freeBytes < m_limits.minFreeBytes) {
        logOnce("album art cache isn't saving: under " + std::to_string(m_limits.minFreeBytes >> 30) + " GiB free on the disk");
        return false;
    }

    NSData *payload = entry.kind == ArtKind::NoArt ? nil : entry.payload;
    const size_t payloadBytes = payload.length;
    NSMutableData *file = [NSMutableData dataWithLength:kHeaderBytes + payloadBytes];
    uint8_t *bytes = (uint8_t *)file.mutableBytes;
    memcpy(bytes, kMagic, sizeof(kMagic));
    bytes[4] = (uint8_t)entry.kind;
    bytes[5] = entry.noArtSeen ? kFlagNoArtSeen : 0;
    const uint64_t sourceHash = entry.kind == ArtKind::NoArt ? 0 : entry.sourceHash;
    memcpy(bytes + 8, &sourceHash, sizeof(sourceHash));
    if (payloadBytes > 0) memcpy(bytes + kHeaderBytes, payload.bytes, payloadBytes);
    const uint64_t payloadHash = firstEightBytesOfSha256(bytes + kHeaderBytes, payloadBytes);
    memcpy(bytes + 16, &payloadHash, sizeof(payloadHash));

    const std::string name = hexName(key);
    const int failure = writeAtomically(m_directory, m_directory + "/" + name + kFileSuffix,
                                        m_directory + "/" + name + kTempSuffix, file);
    if (failure != 0) {
        logOnce("album art cache isn't saving to disk: " + std::string(std::strerror(failure)));
        return false;
    }
    return true;
}

bool ArtStore::replace(const std::string &key, const ArtEntry &entry) {
    const ShutdownGate::Entry place = m_gate.enter();
    if (!place) return false;
    if (write(key, entry)) return true;
    // write has a place of its own, and a quit between the two is no refusal.
    if (!m_gate.isShuttingDown()) remove(key);
    return false;
}

void ArtStore::setNoArtSeen(const std::string &key, bool seen) {
    const ShutdownGate::Entry place = m_gate.enter();
    if (!place) return;
    const int fd = open(pathFor(key).c_str(), O_WRONLY | O_CLOEXEC);
    if (fd < 0) return;
    const uint8_t flags = seen ? kFlagNoArtSeen : 0;
    (void)!pwrite(fd, &flags, 1, 5);
    close(fd);
}

void ArtStore::remove(const std::string &key) {
    unlink(pathFor(key).c_str());
}

void ArtStore::sweep() {
    const ShutdownGate::Entry place = m_gate.enter();
    if (!place) return;

    // Bulk deletes are off this thread, as this thread's readers mustn't wait for them. A clear's trash stays
    // named as it was, so the worst a clear running with this can do is leave some of it for the next sweep.
    ShutdownGate *gate = &m_gate;
    const dispatch_queue_t deletes = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
    const std::string parent = parentOf(m_directory);
    const std::string trashPrefix = baseNameOf(m_directory) + kTrashInfix;
    dispatch_group_async(m_background, deletes, ^{
        const ShutdownGate::Entry deleting = gate->enter();
        if (!deleting) return;
        DIR *directory = opendir(parent.c_str());
        if (!directory) return;
        while (struct dirent *entry = readdir(directory)) {
            if (gate->isShuttingDown()) break;
            if (strncmp(entry->d_name, trashPrefix.c_str(), trashPrefix.size()) != 0) continue;
            removeTree(parent + "/" + entry->d_name, *gate);
        }
        closedir(directory);
    });

    struct File {
        std::string name;
        struct timespec modified;
        uint64_t bytes;
    };
    std::vector<File> files;
    uint64_t total = 0;
    DIR *directory = opendir(m_directory.c_str());
    if (!directory) return;
    while (struct dirent *entry = readdir(directory)) {
        if (m_gate.isShuttingDown()) {
            closedir(directory);
            return;
        }
        if (hasSuffix(entry->d_name, kTempSuffix)) {
            // Every write is on this thread, so this one's from a crash or a quit.
            unlinkat(dirfd(directory), entry->d_name, 0);
            continue;
        }
        if (!hasSuffix(entry->d_name, kFileSuffix)) continue;
        struct stat info;
        if (fstatat(dirfd(directory), entry->d_name, &info, 0) != 0 || !S_ISREG(info.st_mode)) continue;
        files.push_back({entry->d_name, info.st_mtimespec, blockBytes(info)});
        total += blockBytes(info);
    }
    closedir(directory);

    // Not knowing what's free isn't having none, which would take the cap to its floor and most of the store
    // with it. The next launch's sweep has another go.
    const std::optional<uint64_t> freeBytes = freeBytesAt(m_directory);
    if (!freeBytes) return;
    const uint64_t cap = artStoreCap(*freeBytes, total, m_limits);
    const bool overBytes = total > cap;
    const uint64_t targetBytes = overBytes ? cap / 10 * 9 : total;
    if (!overBytes && files.size() <= m_limits.maxEntries) return;

    std::sort(files.begin(), files.end(), [](const File &a, const File &b) {
        if (a.modified.tv_sec != b.modified.tv_sec) return a.modified.tv_sec < b.modified.tv_sec;
        return a.modified.tv_nsec < b.modified.tv_nsec;
    });
    auto oldest = std::make_shared<std::vector<std::string>>();
    size_t left = files.size();
    for (const File &file : files) {
        if (total <= targetBytes && left <= m_limits.maxEntries) break;
        oldest->push_back(m_directory + "/" + file.name);
        total -= file.bytes;
        left--;
    }

    // A file written again or read while this runs goes all the same, which is one more miss, and a miss costs a fetch.
    dispatch_group_async(m_background, deletes, ^{
        const ShutdownGate::Entry deleting = gate->enter();
        if (!deleting) return;
        for (const std::string &path : *oldest) {
            if (gate->isShuttingDown()) return;
            unlink(path.c_str());
        }
    });
}

void ArtStore::clear() {
    const ShutdownGate::Entry place = m_gate.enter();
    if (!place) return;

    std::string trash;
    for (uint32_t tries = 0; tries < 1000; tries++) {
        const std::string candidate = m_directory + kTrashInfix + std::to_string(getpid()) + "." + std::to_string(m_trashCounter++);
        if (rename(m_directory.c_str(), candidate.c_str()) == 0) {
            trash = candidate;
            break;
        }
        if (errno != ENOTEMPTY && errno != EEXIST) break;
    }
    prepareDirectory();
    if (trash.empty()) return;

    // 12k files take about 1.7 s, which this thread's readers mustn't wait for.
    ShutdownGate *gate = &m_gate;
    dispatch_group_async(m_background, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        const ShutdownGate::Entry deleting = gate->enter();
        if (deleting) removeTree(trash, *gate);
    });
}

uint64_t ArtStore::bytesOnDisk() {
    uint64_t total = 0;
    DIR *directory = opendir(m_directory.c_str());
    if (!directory) return 0;
    while (struct dirent *entry = readdir(directory)) {
        if (!hasSuffix(entry->d_name, kFileSuffix) && !hasSuffix(entry->d_name, kTempSuffix)) continue;
        struct stat info;
        if (fstatat(dirfd(directory), entry->d_name, &info, 0) == 0 && S_ISREG(info.st_mode)) total += blockBytes(info);
    }
    closedir(directory);
    return total;
}

void ArtStore::waitForBackgroundForTesting() {
    dispatch_group_wait(m_background, DISPATCH_TIME_FOREVER);
}

uint64_t artStoreCap(uint64_t freeBytes, uint64_t storeBytes, const ArtStore::Limits &limits) {
    const uint64_t tenth = (freeBytes + storeBytes) / 10;
    return std::max(std::min(limits.maxBytes, tenth), limits.floorBytes);
}

ArtDecision decideArtAction(ArtAnswer answer, bool reachable, const ArtStored &stored, uint64_t newHash,
                            bool seenThisSession) {
    const bool hasImage = stored.present && stored.kind != ArtKind::NoArt;
    const bool hasNoArt = stored.present && stored.kind == ArtKind::NoArt;
    switch (answer) {
        case ArtAnswer::Aborted:
            return {ArtDecision::None, ArtDecision::Keep};
        case ArtAnswer::Image:
            if (!hasImage || stored.sourceHash != newHash) return {ArtDecision::WriteImage, ArtDecision::Image};
            return {stored.noArtSeen ? ArtDecision::ClearSeen : ArtDecision::None, ArtDecision::Keep};
        case ArtAnswer::NotFound:
            if (reachable) {
                if (!stored.present) return {ArtDecision::WriteNoArt, ArtDecision::Negative};
                if (hasNoArt) return {ArtDecision::None, ArtDecision::Keep};
                if (!stored.noArtSeen) return {ArtDecision::SetSeen, ArtDecision::Keep};
                if (seenThisSession) return {ArtDecision::None, ArtDecision::Keep};
                return {ArtDecision::WriteNoArt, ArtDecision::Negative};
            }
            [[fallthrough]];
        case ArtAnswer::Failed:
            return {ArtDecision::None, stored.present ? ArtDecision::Keep : ArtDecision::RetryLater};
    }
    return {};
}

}  // namespace simplaylist::art
