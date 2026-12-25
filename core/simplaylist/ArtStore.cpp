//
//  ArtStore.cpp
//  foo_simplaylist_mac
//
//  See ArtStore.h. A file is a 24-byte header and the payload:
//
//    0   4  "SPA1"
//    4   1  kind: 0 no art, 1 JPEG, 2 PNG
//    5   1  flags: bit 0 noArtSeen, outside both hashes
//    6   2  zero
//    8   8  source hash, 0 for no art, low byte first
//   16   8  payload hash, which catches a torn file, low byte first
//   24   n  payload, empty for no art
//
//  A change of format means a new magic, and old files age out.
//

#include "ArtStore.h"

#include "common/Codec.h"
#include "common/Path.h"

#include <algorithm>
#include <chrono>
#include <string_view>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

namespace {

constexpr std::string_view kMagic = "SPA1";
constexpr size_t kHeaderBytes = 24;
constexpr uint64_t kMaxFileBytes = 16 << 20;  // A 512 px PNG is about 1 MB at the very worst.
constexpr uint8_t kFlagNoArtSeen = 1;
constexpr uint64_t kFlagOffset = 5;
constexpr std::chrono::seconds kTouchAfter = std::chrono::hours(24);
constexpr uint64_t kDiskBlock = 4096;
constexpr std::string_view kFileSuffix = ".art";
constexpr std::string_view kTempSuffix = ".tmp";
constexpr std::string_view kTrashInfix = ".trash.";

uint64_t littleEndian(ByteView bytes) {
    uint64_t value = 0;
    for (size_t i = 8; i-- > 0;) value = value << 8 | bytes[i];
    return value;
}

void putLittleEndian(Bytes &bytes, size_t at, uint64_t value) {
    for (size_t i = 0; i < 8; i++) bytes[at + i] = static_cast<uint8_t>(value >> (8 * i));
}

uint64_t firstEightBytesOfSha256(ByteView bytes) {
    const Sha256 digest = sha256(bytes);
    return littleEndian(digest);
}

std::string hexName(const std::string &key) {
    const Sha256 digest = sha256(ByteView(reinterpret_cast<const uint8_t *>(key.data()), key.size()));
    return hexLower(ByteView(digest).first(16));
}

// Everything but the payload's hash, which takes the payload.
bool headerIsSound(ByteView bytes) {
    if (!std::equal(kMagic.begin(), kMagic.end(), bytes.begin(), [](char a, uint8_t b) { return static_cast<uint8_t>(a) == b; })) return false;
    return bytes[4] <= static_cast<uint8_t>(ArtKind::Png) && bytes[6] == 0 && bytes[7] == 0;
}

uint64_t blockBytes(uint64_t size) {
    return (size + kDiskBlock - 1) / kDiskBlock * kDiskBlock;
}

std::chrono::seconds wholeSeconds(WallTime t) {
    return std::chrono::floor<std::chrono::seconds>(t).time_since_epoch();
}

// A folder in a file's place isn't the store's to delete.
void removeFile(Files &files, const std::string &path) {
    const auto info = files.stat(path, false);
    if (info && info.value().type != FileInfo::Type::Folder) (void)files.remove(path);
}

// Only what's directly in it, and that's all a store has. What the gate's closing cuts short stays. A
// symlink under this name is left, as this deletes by name and what it points at is somebody else's.
void removeTrash(Files &files, const std::string &path, const QuitGate &gate) {
    const auto info = files.stat(path, false);
    if (!info || info.value().type != FileInfo::Type::Folder) return;
    const auto entries = files.list(path);
    if (!entries) return;
    for (const FolderEntry &entry : entries.value()) {
        if (entry.info.type == FileInfo::Type::Folder) continue;
        if (gate.isShuttingDown()) return;
        (void)files.remove(path::join(path, entry.name));
    }
    (void)files.remove(path);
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
    return firstEightBytesOfSha256(ByteView(static_cast<const uint8_t *>(bytes), length));
}

ArtStore::ArtStore(std::string directory, Limits limits, QuitGate &gate, Platform platform)
    : m_directory(std::move(directory)),
      m_limits(limits),
      m_gate(gate),
      m_platform(std::move(platform)),
      m_deletes(m_platform.executor->makeLane("simplaylist.artstore.deletes", Priority::Utility)) {}

std::string ArtStore::pathFor(const std::string &key) const {
    return path::join(m_directory, hexName(key) + std::string(kFileSuffix));
}

// On every write, and it's one call if the directory is there. A profile is in backups, and a backup
// of covers the next launch can fetch again is only churn.
void ArtStore::prepareDirectory() {
    if (const Status made = m_platform.files->makeFolder(m_directory, false); !made) {
        if (made.error().kind != ErrorKind::NotFound) return;
        if (!m_platform.files->makeFolder(m_directory, true)) return;
    }
    if (m_platform.directoryMade) m_platform.directoryMade(m_directory);
}

void ArtStore::logOnce(const std::string &line) {
    if (m_logged) return;
    m_logged = true;
    if (m_platform.log) m_platform.log->line(line);
}

std::optional<ArtEntry> ArtStore::read(const std::string &key, bool *corrupt) {
    Files &files = *m_platform.files;
    const std::string path = pathFor(key);
    const auto bad = [&]() -> std::optional<ArtEntry> {
        removeFile(files, path);
        if (corrupt) *corrupt = true;
        return std::nullopt;
    };

    const Result<Bytes> file = files.read(path, kMaxFileBytes);
    if (!file) {
        if (file.error().kind == ErrorKind::NotFound) return std::nullopt;
        if (file.error().kind == ErrorKind::TooLarge) return bad();
        // One that opens and can't be read is unsound. One that doesn't open may be fine, as with no more
        // files to be had, so it's only a miss.
        const auto info = files.stat(path);
        const bool isFile = info && info.value().type == FileInfo::Type::File;
        if ((info && !isFile) || (isFile && files.readRange(path, 0, 0))) return bad();
        return std::nullopt;
    }

    const ByteView bytes = file.value();
    if (bytes.size() < kHeaderBytes || !headerIsSound(bytes)) return bad();
    const ByteView payload = bytes.subspan(kHeaderBytes);
    if (littleEndian(bytes.subspan(16, 8)) != firstEightBytesOfSha256(payload)) return bad();

    ArtEntry entry;
    entry.kind = static_cast<ArtKind>(bytes[4]);
    entry.noArtSeen = (bytes[kFlagOffset] & kFlagNoArtSeen) != 0;
    entry.sourceHash = littleEndian(bytes.subspan(8, 8));
    if (entry.kind == ArtKind::NoArt) {
        if (!payload.empty() || entry.sourceHash != 0) return bad();
    } else {
        if (payload.empty()) return bad();
        entry.payload = std::make_shared<const Bytes>(payload.begin(), payload.end());
    }

    const WallTime now = m_platform.clock->wall();
    const auto info = files.stat(path);
    if (info && wholeSeconds(now) - wholeSeconds(info.value().modified) > kTouchAfter) (void)files.setModified(path, now);
    return entry;
}

std::optional<ArtStore::Header> ArtStore::header(const std::string &key) {
    const Result<Bytes> bytes = m_platform.files->readRange(pathFor(key), 0, kHeaderBytes);
    if (!bytes || bytes.value().size() < kHeaderBytes || !headerIsSound(bytes.value())) return std::nullopt;
    Header header;
    header.kind = static_cast<ArtKind>(bytes.value()[4]);
    header.noArtSeen = (bytes.value()[kFlagOffset] & kFlagNoArtSeen) != 0;
    header.sourceHash = littleEndian(ByteView(bytes.value()).subspan(8, 8));
    return header;
}

bool ArtStore::write(const std::string &key, const ArtEntry &entry) {
    const QuitGate::Entry place = m_gate.enter();
    if (!place) return false;

    prepareDirectory();
    // A disk that can't say what's free is no place to fill up.
    const Result<uint64_t> freeBytes = m_platform.files->freeSpace(m_directory);
    if (!freeBytes) {
        logOnce("album art cache isn't saving: can't read the disk's free space");
        return false;
    }
    if (freeBytes.value() < m_limits.minFreeBytes) {
        logOnce("album art cache isn't saving: under " + std::to_string(m_limits.minFreeBytes >> 30) + " GiB free on the disk");
        return false;
    }

    const bool noArt = entry.kind == ArtKind::NoArt;
    const ByteView payload = noArt || !entry.payload ? ByteView() : ByteView(*entry.payload);
    Bytes file;
    file.reserve(kHeaderBytes + payload.size());
    file.assign(kMagic.begin(), kMagic.end());
    file.resize(kHeaderBytes);
    file[4] = static_cast<uint8_t>(entry.kind);
    file[kFlagOffset] = entry.noArtSeen ? kFlagNoArtSeen : 0;
    putLittleEndian(file, 8, noArt ? 0 : entry.sourceHash);
    putLittleEndian(file, 16, firstEightBytesOfSha256(payload));
    file.insert(file.end(), payload.begin(), payload.end());

    const std::string path = pathFor(key);
    if (const Status written = m_platform.files->write(path, file); !written) {
        // The console has no use for the path, which is only a hash.
        std::string why = written.error().message;
        if (why.starts_with(path + ": ")) why.erase(0, path.size() + 2);
        logOnce("album art cache isn't saving to disk: " + why);
        return false;
    }
    return true;
}

bool ArtStore::replace(const std::string &key, const ArtEntry &entry) {
    const QuitGate::Entry place = m_gate.enter();
    if (!place) return false;
    if (write(key, entry)) return true;
    // write has a place of its own, and a quit between the two is no refusal.
    if (!m_gate.isShuttingDown()) remove(key);
    return false;
}

void ArtStore::setNoArtSeen(const std::string &key, bool seen) {
    const QuitGate::Entry place = m_gate.enter();
    if (!place) return;
    const uint8_t flags = seen ? kFlagNoArtSeen : 0;
    (void)m_platform.files->writeAt(pathFor(key), kFlagOffset, ByteView(&flags, 1));
}

void ArtStore::remove(const std::string &key) {
    removeFile(*m_platform.files, pathFor(key));
}

void ArtStore::sweep() {
    const QuitGate::Entry place = m_gate.enter();
    if (!place) return;

    // Bulk deletes are off this thread, as this thread's readers mustn't wait for them. A clear's trash stays
    // named as it was, so the worst a clear running with this can do is leave some of it for the next sweep.
    QuitGate *gate = &m_gate;
    const std::shared_ptr<Files> files = m_platform.files;
    m_deletes->post([gate, files, parent = path::parent(m_directory),
                     prefix = std::string(path::fileName(m_directory)) + std::string(kTrashInfix)] {
        const QuitGate::Entry deleting = gate->enter();
        if (!deleting) return;
        const auto entries = files->list(parent);
        if (!entries) return;
        for (const FolderEntry &entry : entries.value()) {
            if (gate->isShuttingDown()) return;
            if (entry.name.starts_with(prefix)) removeTrash(*files, path::join(parent, entry.name), *gate);
        }
    });

    struct File {
        std::string name;
        WallTime modified;
        uint64_t bytes;
    };
    std::vector<File> found;
    uint64_t total = 0;
    const auto entries = files->list(m_directory);
    if (!entries) return;
    for (const FolderEntry &entry : entries.value()) {
        if (m_gate.isShuttingDown()) return;
        if (entry.name.ends_with(kTempSuffix)) {
            // Every write is on this thread, so this one's from a crash or a quit.
            if (entry.info.type != FileInfo::Type::Folder) (void)files->remove(path::join(m_directory, entry.name));
            continue;
        }
        if (!entry.name.ends_with(kFileSuffix) || entry.info.type != FileInfo::Type::File) continue;
        found.push_back({entry.name, entry.info.modified, blockBytes(entry.info.size)});
        total += found.back().bytes;
    }

    // Not knowing what's free isn't having none, which would take the cap to its floor and most of the store
    // with it. The next launch's sweep has another go.
    const Result<uint64_t> freeBytes = files->freeSpace(m_directory);
    if (!freeBytes) return;
    const uint64_t cap = artStoreCap(freeBytes.value(), total, m_limits);
    const bool overBytes = total > cap;
    const uint64_t targetBytes = overBytes ? cap / 10 * 9 : total;
    if (!overBytes && found.size() <= m_limits.maxEntries) return;

    std::sort(found.begin(), found.end(), [](const File &a, const File &b) { return a.modified < b.modified; });
    std::vector<std::string> oldest;
    size_t left = found.size();
    for (const File &file : found) {
        if (total <= targetBytes && left <= m_limits.maxEntries) break;
        oldest.push_back(path::join(m_directory, file.name));
        total -= file.bytes;
        left--;
    }

    // A file written again or read while this runs goes all the same, which is one more miss, and a miss costs a fetch.
    m_deletes->post([gate, files, oldest = std::move(oldest)] {
        const QuitGate::Entry deleting = gate->enter();
        if (!deleting) return;
        for (const std::string &path : oldest) {
            if (gate->isShuttingDown()) return;
            (void)files->remove(path);
        }
    });
}

void ArtStore::clear() {
    const QuitGate::Entry place = m_gate.enter();
    if (!place) return;

    std::string trash;
    for (uint32_t tries = 0; tries < 1000; tries++) {
        const std::string candidate = m_directory + std::string(kTrashInfix) + std::to_string(m_platform.processId) + "." +
                                      std::to_string(m_trashCounter++);
        const Status renamed = m_platform.files->rename(m_directory, candidate, false);
        if (renamed) trash = candidate;
        if (renamed || renamed.error().kind != ErrorKind::Exists) break;
    }
    prepareDirectory();
    if (trash.empty()) return;

    // 12k files take about 1.7 s, which this thread's readers mustn't wait for.
    m_deletes->post([gate = &m_gate, files = m_platform.files, trash] {
        const QuitGate::Entry deleting = gate->enter();
        if (deleting) removeTrash(*files, trash, *gate);
    });
}

uint64_t ArtStore::bytesOnDisk() {
    uint64_t total = 0;
    const auto entries = m_platform.files->list(m_directory);
    if (!entries) return 0;
    for (const FolderEntry &entry : entries.value()) {
        if (!entry.name.ends_with(kFileSuffix) && !entry.name.ends_with(kTempSuffix)) continue;
        if (entry.info.type == FileInfo::Type::File) total += blockBytes(entry.info.size);
    }
    return total;
}

void ArtStore::waitForBackgroundForTesting() {
    m_deletes->waitIdle(std::chrono::minutes(1));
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

}  // namespace art
JL_COMPONENT_END
