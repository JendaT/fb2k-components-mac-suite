#pragma once

#include "album_art/CoverCache.h"
#include "album_art/CoverFinder.h"
#include "album_art/CoverLog.h"
#include "album_art/PanelSave.h"

#include <deque>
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
    std::shared_ptr<CoverCache> shown;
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
// unreachable: it can't be read now, which says nothing about the folder. readOnly: nothing else speaks against it
struct FolderRefusal { std::string why; bool unreachable = false, readOnly = false; };
// Why no cover may be saved into this folder, for the user, or nothing. Waits for the disk.
std::optional<FolderRefusal> refusesCovers(Files& files, WriteHost& writer, const std::string& hostFolder, const std::string& folder, const std::vector<SkipFolder>& skip, path::Style style = path::kNative);

// What became of the albums that the user had selected.
struct SelectedReport {
    std::size_t all = 0, done = 0;
    int saved = 0, had = 0;                                        // had: one already
    std::vector<TrackInfo> unsure;                                 // a track of each album without a certain match
    std::map<std::string, int> others;                             // why nothing was saved, and for how many
    std::string ended;                                             // why it ended before the last one, or empty
};

// Looks for a cover when the album that plays has none, and saves it to the album's folder: only one that is Exact or Proved, only if the
// folder holds one album and no cover, and never over a file. Off until the user switches it on. One album at a time. In doubt it does
// nothing. With AutoMode::Show the cover is only shown, from CoverCache, and so is one that can't be written to the folder.
// Saves covers for albums that the user selected too, also while it is off. Needs no panel. Holds what the host calls a track, never
// the track: nothing has to be let go of at the quit. Main thread; owned by a shared_ptr.
class AutoCovers final : public std::enable_shared_from_this<AutoCovers> {
public:
    static constexpr Millis kPlayedFor{10000};                     // before anything is done
    static constexpr Millis kAskAgain{30 * 60 * 1000};             // after a search that not every source has answered
    static constexpr int kMostErrors = 3;                          // in a row, on one drive

    explicit AutoCovers(AutoParts parts, path::Style style = path::kNative) : p_(std::move(parts)), style_(style) {}

    void playing(std::optional<TrackInfo> track);                  // another track, or none
    void settingsChanged();
    void quit();                                                   // nothing begins any more. What is being written is WriteGate's

    // These albums, of each one track, one after the other: without the ten seconds, and also those tried before. The album that plays
    // goes before the next of them. ended: once, later, but not after the quit. False: nothing begins, as others are at work.
    using Ended = std::function<void(const SelectedReport& report)>;
    bool lookFor(std::vector<TrackInfo> albums, Ended ended);
    void stopSelected();                                           // a cover that is being written is finished
    std::string selected() const;                                  // "12 of 34, 7 saved", or empty: none are at work

    std::string line(const std::string& hostFolder) const;         // what there is to say about the front cover of the album in this folder, or empty
    std::string state() const;                                     // of all, for the preferences

private:
    struct Job { TrackInfo track; bool selected = false, unwritable = false; std::string folder, key; AlbumFacts album; };   // folder: as the host names it
    struct Selected { std::deque<TrackInfo> waiting; SelectedReport report; Ended ended; };
    enum class End { Saved, Had, Unsure, Other };
    struct Written { std::optional<FolderRefusal> refused; std::optional<SaveReport> report; std::uint64_t volume = 0; };

    template <class F> auto current(F f);                          // f, unless the job has ended since
    bool on() const { return !over_ && storedAutoMode(*p_.settings) != AutoMode::Off; }
    bool onlyShows() const { return !job_->selected && (job_->unwritable || storedAutoMode(*p_.settings) == AutoMode::Show); }
    std::string shownKey() const { return albumKey(job_->folder, job_->track.album); }
    void wait();                                                   // for the track that plays
    void next();
    void start(TrackInfo track, bool selected);
    void check();
    bool hasOrHides(const AlbumLook& look);                        // the end, as there is a cover, or nobody can tell
    void look();
    void search();
    void found(FinderResult result);
    void save(FoundCover cover);
    void written(const FoundCover& cover, const Written& result);
    void show(FoundCover cover, const std::string& notSaved = {});   // notSaved: why, if it was to be saved
    void forgetShown();                                            // the album's folder has a cover
    void end(End how, const std::string& why = {}, bool keep = false);   // keep: `why` is the album's line() from now on
    void endAll(const std::string& why, bool keep = false);        // the same, and what it is keeps the other selected ones from a cover too
    void giveUpSelected(const std::string& why);                   // those that wait
    void rest(std::string why);
    void dropJob();                                                // unless it is being written
    void stopPlaying();
    std::optional<std::vector<SkipFolder>> skipFolders();
    bool leftAlone() const;
    void post(std::function<void(WriteGate::Turn&)> job) { p_.gate.post(std::move(job)); }

    const AutoParts p_;
    const path::Style style_;
    bool over_ = false;
    AutoMode mode_ = AutoMode::Off;                                // as it was last
    std::optional<TrackInfo> playing_, next_;                      // next_: of those that wait, the latest
    TimerToken timer_;
    std::uint64_t step_ = 0;                                       // goes up with each: what belongs to an older one is dropped
    std::optional<Job> job_;
    std::optional<Selected> selected_;
    bool writing_ = false;
    CancelToken writes_;                                           // ends a write that hasn't begun
    std::optional<std::vector<std::string>> writesSkip_;           // storedSkipFolders when it was posted
    std::string resting_;                                          // what went wrong; until foobar2000 starts again
    struct Line { std::string why; WallTime when{}; };
    std::map<std::string, Line> lines_;                            // by the host's folder
    std::map<std::string, MonoTime> unanswered_;                   // when, by albumKey
    std::map<std::uint64_t, int> errors_;                          // by FileInfo::volume
};

JL_COMPONENT_END
