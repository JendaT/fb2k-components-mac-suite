//
//  ArtFetch.cpp
//  foo_simplaylist_mac
//
//  See ArtFetch.h.
//

#include "ArtFetch.h"

#include "ArtImageRules.h"
#include "ArtPathPolicy.h"

#include <exception>
#include <memory>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

// True the first time for a file. A cover that fails is asked about once a minute while it's drawn. It goes by the file
// and not its path, as a name is tried in two cases, and most volumes take those for one file.
bool ArtFetcher::isFirstMention(const FileInfo &file) {
    std::lock_guard<std::mutex> lock(m_mutex);
    return m_mentioned.insert({file.volume, file.id}).second;
}

// The same for a cover the host gave, by its bytes' hash.
bool ArtFetcher::isFirstMention(uint64_t hash) {
    std::lock_guard<std::mutex> lock(m_mutex);
    return m_mentionedHashes.insert(hash).second;
}

// The first cover file beside the track that renders. An image file is read lazily, and one cut short passes that, so each
// name is rendered here, as otherwise it would end the search with no image, ahead of the next name and the manager. Bytes
// that are what skipIfHash says rendered when they were stored, and a recheck has no use for the pixels.
//
// Not found if there's no such file, or none that's an image. Failed if one is there that couldn't be read or rendered, or
// that's too large to read: that says nothing about the art, so it mustn't end up as a no-art row.
ArtFetcher::Found ArtFetcher::firstCoverFile(ArtTrack &track, const std::string &path, std::optional<uint64_t> skipIfHash) {
    Files &files = *m_platform.files;
    std::optional<std::string> folder;
    (void)trackDirectory(path, [&](const std::string &candidate) {
        folder = m_platform.folders->resolve(candidate);
        return folder.has_value();
    });
    Found found;
    if (!folder) return found;

    const ArtTrack::Tags tags = track.tags();
    for (const std::string &name : candidateNames(tags.album, tags.artist)) {
        // Not a host call, but each check can be slow on a network mount, and a quit is waiting for this.
        if (m_gate.isShuttingDown() || track.isAborting()) break;
        const std::optional<ArtFolders::File> file = m_platform.folders->file(*folder, name);
        if (!file) continue;
        // A subfolder, FIFO or device named like one isn't a cover at all, damaged or not.
        const Result<FileInfo> info = files.stat(file->path);
        if (!info || info.value().type != FileInfo::Type::File) continue;
        if (info.value().size > kMaxCoverFileBytes) {
            found.answer = ArtAnswer::Failed;
            if (isFirstMention(info.value()) && !m_gate.isShuttingDown()) {
                m_platform.log->line("Cover file over 128 MiB, not read: " + file->shown);
            }
            continue;
        }
        Result<Bytes> read = files.read(file->path);
        if (!read) {
            found.answer = ArtAnswer::Failed;
            continue;
        }
        const auto bytes = std::make_shared<const Bytes>(std::move(read.value()));
        if (skipIfHash && *skipIfHash == artSourceHash(bytes->data(), bytes->size())) return Found{ArtAnswer::Image, bytes, nullptr};
        bool tooLarge = false;
        const ArtPicturePtr source = m_platform.pictures->open(bytes, tooLarge);
        if (tooLarge) {
            found.answer = ArtAnswer::Failed;
            if (isFirstMention(info.value()) && !m_gate.isShuttingDown()) {
                m_platform.log->line("Cover over 100 megapixels, not shown: " + file->shown);
            }
        }
        if (!source) continue;
        if (ArtPicturePtr sized = m_platform.pictures->forStore(*source)) return Found{ArtAnswer::Image, bytes, std::move(sized)};
        found.answer = ArtAnswer::Failed;
    }
    return found;
}

ArtFetcher::Found ArtFetcher::coverFileBeside(ArtTrack &track, std::optional<uint64_t> skipIfHash) {
    if (track.isAborting()) return {};
    const std::optional<std::string> path = track.path();
    if (!path) return {};
    std::string why = "unknown";
    try {
        return firstCoverFile(track, *path, skipIfHash);
    } catch (const std::exception &e) {
        why = e.what();
    } catch (...) {
    }
    if (!m_gate.isShuttingDown()) m_platform.log->line("Album art file load error: " + why);
    return Found{ArtAnswer::Failed, nullptr, nullptr};
}

// The manager's not-found doesn't outweigh a cover file that's there and couldn't be used, and neither do bytes of its
// that aren't an image, which only the render finds out.
ArtFetcher::Found ArtFetcher::fetch(ArtTrack &track, std::optional<uint64_t> skipIfHash) {
    if (m_platform.beforeFetch) {
        if (const std::optional<ArtAnswer> answer = m_platform.beforeFetch(track)) return Found{*answer, nullptr, nullptr};
    }
    const Found file = coverFileBeside(track, skipIfHash);
    if (file.answer == ArtAnswer::Image) return file;
    ArtHostAnswer manager = track.askManager();
    if (manager.answer == ArtAnswer::NotFound) return file;
    return Found{manager.answer, std::move(manager.bytes), nullptr, file.answer};
}

ArtAsked ArtFetcher::ask(ArtTrack &track, std::optional<uint64_t> skipIfHash) {
    ArtAsked asked;
    m_platform.mark(ArtMark::HostBegin);
    const Found found = fetch(track, skipIfHash);
    m_platform.mark(ArtMark::HostEnd, 0);
    asked.answer = found.answer;
    if (found.bytes) {
        asked.hash = artSourceHash(found.bytes->data(), found.bytes->size());
        if (!skipIfHash || *skipIfHash != asked.hash) {
            bool tooLarge = false;
            const ArtPicturePtr source = found.sized ? nullptr : m_platform.pictures->open(found.bytes, tooLarge);
            if (tooLarge && isFirstMention(asked.hash) && !m_gate.isShuttingDown()) {
                m_platform.log->line("Cover over 100 megapixels, not shown: " + track.path().value_or(""));
            }
            const ArtPicturePtr sized = found.sized ? found.sized : (source ? m_platform.pictures->forStore(*source) : nullptr);
            if (sized) {
                if (std::optional<ArtPictures::Encoded> encoded = m_platform.pictures->encode(*sized)) {
                    asked.payload = std::move(encoded->bytes);
                    asked.kind = encoded->kind;
                } else {
                    asked.answer = ArtAnswer::Failed;
                }
            } else {
                asked.answer = source || tooLarge ? ArtAnswer::Failed : found.ifNotAnImage;
            }
        }
    }
    if (m_gate.isShuttingDown()) {
        asked.answer = ArtAnswer::Aborted;
        return asked;
    }
    if (asked.answer == ArtAnswer::NotFound) {
        m_platform.mark(ArtMark::HostBegin);
        asked.reachable = track.isReachable();
        m_platform.mark(ArtMark::HostEnd, 1);
    }
    // Last, as the check of the track can be what the abort cuts short.
    asked.answer = answerGivenAbort(asked.answer, track.isAborting());
    return asked;
}

}  // namespace art
JL_COMPONENT_END
