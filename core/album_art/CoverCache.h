#pragma once

#include "album_art/ArtSettings.h"
#include "album_art/CoverLog.h"

JL_COMPONENT_BEGIN(album_art)

// A cover that is shown though it was saved nowhere near the album.
struct ShownCover {
    std::string location;                                          // the track it was found for, as the host calls it
    std::uint32_t subsong = 0;
    std::string key;                                               // albumKey with the album as that track names it
    std::string album;                                             // as the folder names it
    std::string source;                                            // RemoteArtwork::sourceName
    WallTime when{};
    // CoverCache::add sets these.
    Size pixels;
    std::string file;                                              // its name
    std::uint64_t size = 0;

    std::string folder() const;                                    // as the host names it
};

// The pictures of these covers, in a folder of the system's caches: any of it may go at any time and is only looked for again.
// What is marked "lane" waits for the disk and is called on the lane of the files, in a turn that has begun; the rest on any thread.
class CoverCache {
public:
    static constexpr std::uint64_t kMost = 500'000'000;            // bytes. Above it the oldest go

    CoverCache(std::shared_ptr<Files> files, std::string folder, std::shared_ptr<Clock> clock, path::Style style = path::kNative, std::uint64_t most = kMost)
        : files_(std::move(files)), folder_(std::move(folder)), clock_(std::move(clock)), style_(style), most_(most) {}

    // Lane. Reads the index, once; the others here do it first if nobody has. What the index doesn't name goes, all of it if
    // the index is damaged.
    void load();
    Status add(ShownCover cover, const Picture& picture);          // lane. In place of the one with its key. An error: there is none for this key now
    void removeIn(const std::string& folder);                      // lane. ShownCover::folder
    std::vector<ShownCover> clear();                               // lane. Gives those that were there

    std::optional<ShownCover> find(const std::string& key) const;
    std::optional<ShownCover> latestIn(const std::string& folder) const;
    std::vector<ShownCover> all() const;                           // the oldest first
    std::uint64_t size() const;                                    // of all, in bytes
    std::string pathOf(const ShownCover& cover) const;
    // Waits for the disk, but nobody waits for it meanwhile. Nothing: the system has removed it, and it is forgotten.
    std::optional<Bytes> read(const ShownCover& cover);

private:
    std::string indexFile() const { return path::join(folder_, "covers.json", style_); }
    Status writeIndex(const std::vector<ShownCover>& covers);
    void drop(const std::function<bool(const ShownCover&)>& which);

    const std::shared_ptr<Files> files_;
    const std::string folder_;
    const std::shared_ptr<Clock> clock_;
    const path::Style style_;
    const std::uint64_t most_;
    bool asked_ = false;                                           // on the lane
    mutable std::mutex mutex_;
    std::vector<ShownCover> covers_;                               // the oldest first
};

// The cover to show for a track that foobar2000 has found none for. Nothing while the automatic covers are off, and for an album
// whose cover the user has undone. Any thread, without a wait.
std::optional<ShownCover> coverToShow(const TrackInfo& track, const CoverCache& shown, const CoverLog& covers, SettingsStore& settings, path::Style style = path::kNative);
bool isLeftAlone(const ShownCover& cover, const CoverLog& covers);

std::string shownLine(const ShownCover& cover);                    // "Cover from TIDAL, 1400 x 1400, not saved"

JL_COMPONENT_END
