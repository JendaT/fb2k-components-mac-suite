#pragma once

#include "album_art/AlbumMatch.h"
#include "album_art/CoverWriter.h"
#include "common/Executor.h"
#include "common/Observers.h"

#include <map>
#include <mutex>
#include <set>

JL_COMPONENT_BEGIN(album_art)

enum class SavedBy : int { Hand = 0, Automatic = 1 };              // the numbers are stored

// A picture that was saved to an album's folder, with what an Undo needs.
struct SavedCover {
    struct Old { std::string name, now; bool trash = false; };     // a picture it replaced. now: its place in the Trash, or its name in the folder
    std::string id;
    std::string location;                                          // a track beside it, as the host calls it: the disk may be mounted under another name by then
    std::uint32_t subsong = 0;
    std::string artist, album;
    RemoteType type = RemoteType::Front;
    std::string file;                                              // its name
    std::uint64_t size = 0;
    std::string hash;                                              // SHA-256, lower-case hex
    Size pixels;
    std::string source;                                            // RemoteArtwork::sourceName
    MatchLevel level = MatchLevel::Possible;
    SavedBy by = SavedBy::Hand;
    WallTime when{};
    std::vector<Old> old;

    std::string folder() const;                                    // as the host names it
};
SavedCover savedCoverOf(const TrackInfo& track, const RemoteArtwork& artwork, const Picture& picture, const SaveReport& report, SavedBy by, WallTime when, path::Style style = path::kNative);

// An album's folder as the host names it, with the album's title: two discs in two folders are two.
std::string albumKey(const std::string& folder, const std::string& album);

// A search that ended without a cover.
struct Tried {
    WallTime when{};
    std::set<std::string> sources;                                 // ArtworkSource::id
    int smallest = 0;                                              // pixels
};

// What was saved, which albums were tried without a result and which are to be left alone, in one file. All that changes it or
// waits for the disk is called on the lane of the files, in a turn that has begun; the rest on any thread.
class CoverLog {
public:
    static constexpr std::size_t kMostSaved = 200;
    static constexpr std::chrono::days kTriedFor{30};

    CoverLog(std::shared_ptr<Files> files, std::string file, std::shared_ptr<Executor> executor, path::Style style = path::kNative)
        : files_(std::move(files)), file_(std::move(file)), executor_(std::move(executor)), style_(style) {}

    // Reads the file, once; the others below do it first if nobody has. A damaged one is renamed and a new one begun. One that
    // can't be read, or not be renamed, is never written over: then this and the others give the error, and what they are told is known
    // until foobar2000 quits.
    Status load();
    Status add(SavedCover cover);
    Status undone(const std::string& id);                          // the cover goes from the list. If it was a front cover, the album is left alone from now on
    Status noteTried(const std::string& key, Tried tried);

    bool usable() const;                                           // false once reading it or writing the last change has failed
    std::vector<SavedCover> saved() const;                         // the latest first
    std::optional<SavedCover> find(const std::string& id) const;
    std::optional<SavedCover> latestIn(const std::string& folder, std::optional<RemoteType> type = std::nullopt) const;   // nothing: of any type
    bool isLeftAlone(const std::string& key) const;
    // Whether a search now has no better chance: it was at most kTriedFor ago, with all these sources and no larger pictures wanted.
    bool wasTried(const std::string& key, const std::set<std::string>& sources, int smallest, WallTime now) const;

    ObserverList<>& changed() { return changed_; }                 // main thread. Also for what else the pages show of the automatic covers

private:
    Status read();
    Status write();
    void tell();

    const std::shared_ptr<Files> files_;
    const std::string file_;
    const std::shared_ptr<Executor> executor_;
    const path::Style style_;
    ObserverList<> changed_;
    bool asked_ = false;                                           // these two on the lane
    std::optional<Error> unusable_;
    mutable std::mutex mutex_;                                     // for the rest
    bool usable_ = true;
    std::vector<SavedCover> saved_;                                // the oldest first
    std::map<std::string, Tried> tried_;
    std::set<std::string> leftAlone_;
};

// The list in the preferences.
struct SavedRow { std::string id, album, source, size, time, tip; };
std::vector<SavedRow> savedRows(const CoverLog& covers, const LocalCalendar& calendar);

std::string sizeText(Size pixels);                                 // "1400 x 1300"
std::string savedLine(const SavedCover& cover);                    // "Cover saved from TIDAL, 1400 x 1400"

JL_COMPONENT_END
