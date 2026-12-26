#pragma once

#include "album_art/CoverFinder.h"
#include "album_art/HostGate.h"
#include "album_art/fb2k/HostAlbum.h"
#include "album_art/fb2k/TrackInfoReader.h"
#include "common/Numbers.h"
#include "common/Text.h"

#include <set>

JL_COMPONENT_BEGIN(album_art)

// Tries the matching on real albums and saves nothing: writes a report about the folders of some tracks. Only debug builds
// include this, in MatchTrial.cpp; it is all in the header so that its test can be built without one.
struct TrialParts {
    std::shared_ptr<CoverFinder> finder;
    std::shared_ptr<Files> files;
    std::string folder;                                            // for the report; it may have to be made
};
TrialParts trialParts();                                           // each platform's own files define it, for debug builds

namespace trial {

inline constexpr const char* kReport = "match-trial.tsv";
inline constexpr int kSmallest = 500;                              // pixels of the shorter side, the default of the automatic covers

inline const char* levelName(MatchLevel level) {
    switch (level) {
        case MatchLevel::Exact:    return "Exact";
        case MatchLevel::Proved:   return "Proved";
        case MatchLevel::Likely:   return "Likely";
        case MatchLevel::Possible: return "Possible";
        case MatchLevel::Wrong:    return "Wrong";
    }
    return "";
}

inline std::string nameOf(const std::string& artist, const std::string& album) { return artist + " - " + album; }

inline std::string sizeOf(const Picture& p) { return num::fixed(p.pixels.w, 0) + " x " + num::fixed(p.pixels.h, 0); }

struct Row {
    std::string folder, tracks, album, verdict, level, reason, source, found, picture, size, answered, others;

    std::string line() const {
        std::vector<std::string> cells{folder, tracks, album, verdict, level, reason, source, found, picture, size, answered, others};
        for (std::string& cell : cells) for (char& c : cell) if (c == '\t' || c == '\n' || c == '\r') c = ' ';
        return text::join(cells, "\t") + "\n";
    }
};
inline const Row kHeading{"Folder", "Tracks", "Album", "Verdict", "Level", "Reason", "Source", "Found", "Picture", "Size", "All answered", "Not taken"};

inline Row rowOf(const std::string& folder, const FolderVerdict& verdict, const FinderResult& result) {
    Row row{.folder = folder};
    if (!verdict.oneAlbum) {
        row.verdict = verdict.why;
        return row;
    }
    const AlbumFacts& album = verdict.album;
    row.tracks = std::to_string(album.tracks.size());
    row.album = nameOf(album.various ? "Various Artists" : album.artist, album.album);
    row.verdict = result.cover ? "Cover found" : "No cover";
    row.answered = result.everySourceAnswered ? "yes" : "no";
    if (result.best) {
        row.level = levelName(result.best->level);
        row.reason = result.best->reason;
    }
    if (result.cover) {
        const RemoteArtwork& a = result.cover->artwork;
        row.source = a.sourceName;
        row.found = nameOf(a.claim.artist, a.claim.album);
        row.picture = result.cover->picture.url;
        row.size = sizeOf(result.cover->picture);
    }
    std::vector<std::string> others;
    for (const auto& [a, why] : result.rejected)
        others.push_back(a.sourceName + ": " + levelName(a.match.level) + ", " + nameOf(a.claim.artist, a.claim.album) + ", " + why + ", " + a.fullUrl.value_or(""));
    row.others = text::join(others, " | ");
    return row;
}

// One album after the other. Holds no tracks of foobar2000's, only what they are called.
class MatchTrial {
public:
    explicit MatchTrial(TrialParts parts) : parts_(std::move(parts)), judge_(parts_.files) {}

    void start(metadb_handle_list_cref tracks) {
        if (hostIsShuttingDown()) return;
        if (next_ < folders_.size()) {
            say("still at work, " + std::to_string(next_) + " of " + std::to_string(folders_.size()) + " folders done");
            return;
        }
        folders_.clear();
        next_ = 0;
        report_ = kHeading.line();
        std::set<std::string> seen;
        for (t_size i = 0; i < tracks.get_count(); ++i) {
            const auto track = trackInfoOf(tracks[i]);
            if (track && track->folder && seen.insert(*track->folder).second) folders_.push_back({*track->folder, {track->location, track->subsong}});
        }
        say(std::to_string(folders_.size()) + " folders to look at");
        step();
    }

private:
    static void say(const std::string& text) { console::print(("[AlbumArt] Matching trial: " + text).c_str()); }

    void step() {
        if (next_ == folders_.size()) {
            if (next_ > 0) say("done, see " + reportPath());
            return;
        }
        judge_.read(folders_[next_].track, [this](FolderVerdict verdict) {
            if (!verdict.oneAlbum) {
                note(verdict, {});
                return;
            }
            const AlbumFacts album = verdict.album;
            parts_.finder->find(album, kSmallest, [this, verdict = std::move(verdict)](FinderResult result) { note(verdict, result); });
        });
    }

    // Written each time, so that a quit leaves what is known.
    void note(const FolderVerdict& verdict, const FinderResult& result) {
        if (hostIsShuttingDown()) return;
        report_ += rowOf(folders_[next_++].folder, verdict, result).line();
        (void)parts_.files->makeFolder(parts_.folder, true);
        const Status written = parts_.files->write(reportPath(), {reinterpret_cast<const std::uint8_t*>(report_.data()), report_.size()});
        if (!written) {
            say("the report can't be written: " + written.error().message);
            next_ = folders_.size();
            return;
        }
        step();
    }

    std::string reportPath() const { return path::join(parts_.folder, kReport); }

    struct Folder { std::string folder; HostTrack track; };
    const TrialParts parts_;
    FolderJudge judge_;
    std::vector<Folder> folders_;
    std::size_t next_ = 0;
    std::string report_;
};

}  // namespace trial

JL_COMPONENT_END
