//
//  ArtFetch.h
//  foo_simplaylist_mac
//
//  Asking for a cover: a cover file beside the track, then the host. The same for a load and a recheck. No SDK.
//

#pragma once

#include "ArtHost.h"
#include "QuitGate.h"

#include <cstdint>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

// What a worker takes to the lane. It holds nothing of the host's.
struct ArtAsked {
    ArtAnswer answer = ArtAnswer::Failed;
    bool reachable = true;
    uint64_t hash = 0;
    ArtKind kind = ArtKind::NoArt;
    SharedBytes payload;
};

class ArtFetcher {
public:
    ArtFetcher(ArtPlatform platform, const QuitGate &gate) : m_platform(std::move(platform)), m_gate(gate) {}

    // Asks, and encodes what came back, unless skipIfHash is what came back. Off main, on a worker. Bytes that aren't an
    // image are the same as none from that source. An image that won't render or can't be encoded says nothing about the
    // art.
    ArtAsked ask(ArtTrack &track, std::optional<uint64_t> skipIfHash);

private:
    // What a source had: its own bytes if it had an image. Sized is those rendered for the store, if finding them took
    // that. Bytes that turn out to be no image are the same as none from that source, and ifNotAnImage is what the fetch
    // comes to then.
    struct Found {
        ArtAnswer answer = ArtAnswer::NotFound;
        SharedBytes bytes;
        ArtPicturePtr sized;
        ArtAnswer ifNotAnImage = ArtAnswer::NotFound;
    };

    Found fetch(ArtTrack &track, std::optional<uint64_t> skipIfHash);
    Found coverFileBeside(ArtTrack &track, std::optional<uint64_t> skipIfHash);
    Found firstCoverFile(ArtTrack &track, const std::string &path, std::optional<uint64_t> skipIfHash);
    bool isFirstMention(const FileInfo &file);
    bool isFirstMention(uint64_t hash);

    const ArtPlatform m_platform;
    const QuitGate &m_gate;
    std::mutex m_mutex;
    std::set<std::pair<uint64_t, uint64_t>> m_mentioned;
    std::set<uint64_t> m_mentionedHashes;
};

}  // namespace art
JL_COMPONENT_END
