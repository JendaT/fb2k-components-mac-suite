//
//  LibrarySaver.h
//
//  Saves TIDAL tracks as tagged local files into the music.hq layout, a folder
//  the user picks, or intake's income folder. Fully in the background: one
//  serial lane, one track at a time.
//

#pragma once

#include "common/Files.h"
#include "common/Http.h"
#include "common/Observers.h"
#include "common/Process.h"
#include "tidal/Arrival.h"
#include "tidal/DashCache.h"
#include "tidal/GenreMap.h"
#include "tidal/LibraryLayout.h"
#include "tidal/SaveCancelState.h"
#include "tidal/SaveTarget.h"
#include "tidal/StreamResolver.h"
#include <map>

JL_COMPONENT_BEGIN(tidal)

/// Of a transfer, for audio and covers. One that stalls would hold the lane,
/// and with it every other batch.
inline constexpr Millis kDownloadIdleTimeout{60000}, kDownloadTotalTimeout{240000};

enum class SaveOutcome { Saved, Skipped, Failed, Cancelled };

/// The rows that a batch's files replace: a playlist, by its GUID as text, and
/// the exact paths of its rows by save key.
struct SwapContext {
    std::string playlist;
    std::map<std::string, std::vector<std::string>> pathsByKey;
};

struct SaveOptions {
    SaveTarget target = SaveTarget::Library;
    /// Folder only: straight into it as "NN - Artist - Title", without album
    /// folders and covers.
    bool isFlat = false;
    std::shared_ptr<const SwapContext> swap = nullptr;
};

/// Batches are numbered from 1.
struct SaveEvent {
    enum class Kind { Queued, BatchStarted, TrackStarted, TrackEnded, BatchEnded } kind = Kind::Queued;
    std::uint64_t batch = 0;
    std::size_t count = 0;  // Queued: its tracks; BatchEnded: those that were never started
    std::size_t index = 0;  // of the track
    /// BatchStarted: the destination. TrackStarted, TrackEnded: "Track <id>"
    /// until the name is known, then "Artist - Title"; TrackStarted comes twice.
    std::string name = {};
    /// TrackEnded, and BatchEnded for the tracks that were never started.
    SaveOutcome outcome = SaveOutcome::Cancelled;
    std::optional<std::string> reason = {};
};

struct GenreQuestion {
    static constexpr const char *kSave = "Save", *kSkip = "Skip", *kCancelRemaining = "Cancel Remaining";
    static constexpr const char *kDetails =
        "Pick the music.hq genre collection this belongs to. The choice is remembered for future saves.";
    std::string title;
    std::vector<std::string> collections;  // the first is filled in
};
struct GenreAnswer {
    enum class Button { Save, Skip, CancelRemaining } button = Button::Skip;
    std::string collection = {};
};

struct TagWriteResult {
    bool isTagged = false;    // the file has the tags now
    bool wasTagged = false;   // and had them before
};

/// What the saver needs of the program around it.
struct SaverHost {
    // Any thread.
    std::function<bool()> isEnabled;
    std::function<std::string()> libraryRoot;
    std::function<std::string()> genreMap;
    std::function<void(const std::string &json)> setGenreMap;
    /// Asked once.
    std::function<std::optional<std::string>()> findFfmpeg;
    NameOrder comesBefore;
    /// Runs `task` later on the main thread, in foobar2000's own queue. A dialog
    /// that a task of the executor has opened, such as the preview of a Pull,
    /// holds up the executor's other tasks but not this queue. Events, tag
    /// writes and swaps go here, in one order.
    std::function<void(Task task)> onHostMain;

    // Main thread.
    /// Returns when it is answered.
    std::function<GenreAnswer(const GenreQuestion &question)> askForCollection;
    /// Runs `done` once, now or later.
    std::function<void(const std::string &path, const Metadata &tags, std::function<void(TagWriteResult)> done)> writeTags;
    /// Points the playlist's rows with one of `rows` as their path at the file.
    std::function<void(const std::string &playlist, const std::vector<std::string> &rows, const std::string &path)> swapRows;
};

struct LibrarySaverDeps {
    ApiClient api;
    StreamResolver streams;
    DashCache &dash;
    std::shared_ptr<HttpClient> http;  // for audio and covers
    std::shared_ptr<Files> files;
    std::shared_ptr<Processes> processes;
    std::string temporaryFolder;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Clock> clock;
    SaverHost host;
    Task whileWaiting = {};  // at each look of a wait, for tests on one thread
};

/// Never destroyed: its lane may run while the program ends.
class LibrarySaver {
public:
    explicit LibrarySaver(LibrarySaverDeps deps);
    LibrarySaver(const LibrarySaver &) = delete;
    LibrarySaver &operator=(const LibrarySaver &) = delete;

    /// `keys` as saveKey() makes them. `folder` is not used for the library.
    /// Nothing happens without keys, or without a folder that is needed. Main
    /// thread.
    void save(std::vector<std::string> keys, const std::string &folder, SaveOptions options);

    /// Stops every batch queued so far: the transfer or ffmpeg that runs, then
    /// all that waits. Any thread.
    void cancelAll() { cancels_.cancelAll(); }

    /// For quitting: stops the work, and tells and asks nobody any more.
    void shutdown() { isQuitting_ = true; }

    /// Main thread.
    ObserverList<const SaveEvent &> events;

private:
    struct Batch;
    struct Saved;

    bool shouldStop(std::uint64_t batch) const { return isQuitting_ || cancels_.isCancelled(batch); }
    void post(SaveEvent event);
    void end(const Batch &batch, std::size_t unprocessed, SaveOutcome outcome, std::optional<std::string> reason = std::nullopt);
    template <class T> Waited await(Arrival<T> &arrival, std::optional<Millis> limit, const std::function<bool()> &isAborted);

    void run(Batch &batch);
    Saved saveTrack(Batch &batch, std::size_t index);
    Saved saveTo(const Batch &batch, std::size_t index, const Track &track, const SaveAlbum &album);
    std::optional<std::string> albumFolder(const Batch &batch, const SaveAlbum &album);

    Shared<Track> fetchTrack(const std::string &trackId);
    Shared<Album> albumOf(Batch &batch, const std::string &albumId);
    Shared<PlaybackInfo> resolve(const std::string &trackId, std::optional<Quality> quality);
    SharedBytes download(const std::string &url, std::uint64_t batch);
    void saveCover(const std::string &folder, const Track &track, std::uint64_t batch);

    enum class Remux { Done, Failed, Interrupted };
    Remux remux(ByteView audio, std::string_view extension, const std::string &output, Metadata tags, std::uint64_t batch);
    bool finishPart(const std::string &part, const std::string &path);

    std::string collectionFor(const std::string &key, const std::string &name, const std::string &root, std::uint64_t batch);
    std::string askForCollection(const std::string &name, std::vector<std::string> collections, std::uint64_t batch);
    bool writeTags(const std::string &path, Metadata tags);
    void swapRows(const Batch &batch, const std::string &key, const std::string &path);

    std::vector<std::string> namesIn(const std::string &folder) const;
    bool isThere(const std::string &path) const { return static_cast<bool>(deps_.files->stat(path)); }

    const LibrarySaverDeps deps_;
    const std::shared_ptr<Lane> lane_;
    SaveCancelState cancels_;
    std::atomic<bool> isQuitting_{false};

    // On the lane.
    std::optional<GenreMap> genres_;
    std::optional<std::optional<std::string>> ffmpeg_;  // inner: nowhere
};

/// Where the program is on a Mac, whose package managers' folders foobar2000's
/// PATH lacks, and what findProgram knows on Windows.
std::optional<std::string> findFfmpeg(Files &files, Processes &processes, path::Style style = path::kNative);

JL_COMPONENT_END
