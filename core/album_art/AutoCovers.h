#pragma once

#include "album_art/CoverFinder.h"
#include "album_art/CoverLog.h"
#include "album_art/PanelSave.h"

#include <map>
#include <set>

JL_COMPONENT_BEGIN(album_art)

struct AlbumLook {
    CoverState cover = CoverState::Unreachable;
    FolderVerdict album;                                           // only if the cover is Missing
};
// What the automatic covers need of foobar2000. Main thread.
struct AutoHost {
    virtual ~AutoHost() = default;
    // Looks at the track's cover, and then at its folder, on a worker. Ends the look before. done: later, once, unless it is stopped or foobar2000 quits.
    virtual void look(const TrackInfo& track, bool coverOnly, std::function<void(AlbumLook)> done) = 0;
    virtual void stop() = 0;
    virtual std::string nativeFolder(const std::string& hostFolder) = 0;   // as the disk names it now, or empty
};

struct AutoParts {
    std::shared_ptr<AutoHost> host;
    std::shared_ptr<CoverFinder> finder;                           // its own: nobody else asks it
    std::function<std::set<std::string>()> sources;                // the ids of those that it would ask now
    std::function<bool()> online;
    std::shared_ptr<CoverLog> covers;
    std::shared_ptr<WriteHost> writer;
    std::shared_ptr<ArtHost> art;
    std::shared_ptr<Files> files;
    std::shared_ptr<SettingsStore> settings;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Clock> clock;
    std::shared_ptr<LocalCalendar> calendar;
    std::shared_ptr<Log> log;
    WriteGate& gate;
};

struct SkipFolder { std::string host, native; };                   // one to leave alone. native: as the disk names it now, or empty
struct FolderRefusal { std::string why; bool unreachable = false; };   // unreachable: it can't be read now, which says nothing about the folder
// Why no cover may be saved into this folder, for the user, or nothing. Waits for the disk.
std::optional<FolderRefusal> refusesCovers(Files& files, WriteHost& writer, const std::string& hostFolder, const std::string& folder, const std::vector<SkipFolder>& skip, path::Style style = path::kNative);

// Looks for a cover when the album that plays has none, and saves it to the album's folder: only one that is Exact or Proved, only if the
// folder holds one album and no cover, and never over a file. Off until the user switches it on. One album at a time. In doubt it does
// nothing. Needs no panel. Holds what the host calls a track, never the track: nothing has to be let go of at the quit. Main thread;
// owned by a shared_ptr.
class AutoCovers final : public std::enable_shared_from_this<AutoCovers> {
public:
    static constexpr Millis kPlayedFor{10000};                     // before anything is done
    static constexpr Millis kAskAgain{30 * 60 * 1000};             // after a search that not every source has answered
    static constexpr int kMostErrors = 3;                          // in a row, on one drive

    explicit AutoCovers(AutoParts parts, path::Style style = path::kNative) : p_(std::move(parts)), style_(style) {}

    void playing(std::optional<TrackInfo> track);                  // another track, or none
    void settingsChanged();
    void quit();                                                   // nothing begins any more. What is being written is WriteGate's

    std::string line(const std::string& hostFolder) const;         // what there is to say about the album in this folder, or empty
    std::string state() const;                                     // of all, for the preferences

private:
    struct Job { TrackInfo track; std::string folder, key; AlbumFacts album; };   // folder: as the host names it
    struct Written { std::optional<FolderRefusal> refused; std::optional<SaveReport> report; std::uint64_t volume = 0; };

    template <class F> auto current(F f);                          // f, unless the job has ended since
    bool on() const { return !over_ && storedAutoMode(*p_.settings) != AutoMode::Off; }
    void wait();                                                   // for the track that plays
    void start(TrackInfo track);
    void check();
    void look();
    void search();
    void found(FinderResult result);
    void save(FoundCover cover);
    void written(const FoundCover& cover, const Written& result);
    void end(std::optional<std::string> line = {});
    void rest(std::string why);
    void stop();
    std::optional<std::vector<SkipFolder>> skipFolders();
    bool leftAlone() const;
    void post(std::function<void(WriteGate::Turn&)> job) { p_.gate.post(std::move(job)); }

    const AutoParts p_;
    const path::Style style_;
    bool over_ = false, wasOn_ = false;
    std::optional<TrackInfo> playing_, next_;                      // next_: of those that wait, the latest
    TimerToken timer_;
    std::uint64_t step_ = 0;                                       // goes up with each: what belongs to an older one is dropped
    std::optional<Job> job_;
    bool writing_ = false;
    CancelToken writes_;                                           // ends a write that hasn't begun
    std::string resting_;                                          // why, until foobar2000 starts again
    std::map<std::string, std::string> lines_;                     // by the host's folder
    std::map<std::string, MonoTime> unanswered_;                   // when, by albumKey
    std::map<std::uint64_t, int> errors_;                          // by FileInfo::volume
};

JL_COMPONENT_END
