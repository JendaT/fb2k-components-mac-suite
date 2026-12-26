#pragma once

#include "album_art/ArtSettings.h"
#include "album_art/CoverCheck.h"
#include "album_art/CoverLog.h"
#include "album_art/EmbedRules.h"
#include "album_art/LightboxModel.h"
#include "album_art/TrackInfo.h"
#include "album_art/WriteGate.h"
#include "common/Input.h"
#include "common/Log.h"

JL_COMPONENT_BEGIN(album_art)

// Saving what was chosen in the lightbox: which questions come, where the pictures go, and what the user is told after it. The
// pictures are written as they came.

// Where to, as bits. The first two together are a SaveManual.
enum SaveOption : std::uint64_t { kSaveToFolder = 1, kSaveToTags = 2, kSaveRemember = 4 };

struct SaveQuestion {
    struct Tick { std::string title; SaveOption option; bool on = false, enabled = true; Rect box; };
    static constexpr Size kTicksSize{300, 70};                     // the boxes are in this, y down
    Prompt prompt;
    std::vector<Tick> ticks;                                       // maybe none
};
struct SavePlace { std::string title, name; std::optional<std::string> folder; };   // to begin with; none: the system's. The name's extension is the kind of file

// The dialogs. Main thread. An answer may come inside the call.
struct SaveHost {
    virtual ~SaveHost() = default;
    virtual void ask(SaveQuestion question, std::function<void(std::optional<std::uint64_t> options)> answered) = 0;   // on the panel's window; none: cancelled
    virtual void askFile(SavePlace place, bool onWindow, std::function<void(std::optional<std::string> file)> answered) = 0;   // it asks itself before it gives a file that is there
    virtual std::optional<std::string> askFolder(SavePlace place) = 0;   // waits. It may be made there
    virtual void tell(const Prompt& prompt) = 0;                   // on the panel's window
};

// What the writing needs besides Files. On the lane of the files, where nothing may wait for the main thread.
struct WriteHost {
    virtual ~WriteHost() = default;
    virtual bool hasTrash(const std::string& folder) = 0;          // a network drive mostly has none
    virtual Result<std::string> moveToTrash(const std::string& file) = 0;   // gives the new place
    virtual bool writable(const std::string& file) = 0;            // an existing one. A hint: the write itself tells
    virtual bool tagsTakePictures(const std::string& location) = 0;   // TrackInfo::location
    virtual EmbedReport embed(const std::string& location, RemoteType type, ByteView picture, WriteGate::Turn& turn) = 0;
};

// What foobar2000 makes of a save. Main thread.
struct SavedFile { ArtworkType type; std::string file; };          // in the track's folder
struct ArtHost {
    virtual ~ArtHost() = default;
    // Every panel that shows the track, and with files also one that shows another of its folder, reads its pictures again.
    // answered: what foobar2000 goes on showing in place of the files. Maybe inside the call; never if foobar2000 quits meanwhile.
    virtual void artSaved(const TrackInfo& track, std::vector<SavedFile> files, std::function<void(std::vector<ShownInstead>)> answered) = 0;
};

// The panel. After it has gone, a save that is under way goes on without it: then none of these does anything.
struct SavePanel {
    virtual ~SavePanel() = default;
    virtual std::optional<TrackInfo> track() = 0;                  // as it is now, maybe not the one that is saved for
    virtual void closeSearch(std::uint64_t search, bool forget) = 0;   // PanelSearch::close
    virtual void showSaved(const AnyPicture& picture) = 0;            // until the next fetch brings it
};

struct SaveParts {
    std::shared_ptr<SavePanel> panel;
    std::shared_ptr<SaveHost> host;
    std::shared_ptr<WriteHost> writer;
    std::shared_ptr<ArtHost> art;
    std::shared_ptr<Files> files;
    std::shared_ptr<CoverLog> covers;                              // is told of each picture that goes into the album's own folder
    std::shared_ptr<ImageCodec> codec;
    std::shared_ptr<SettingsStore> settings;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Clock> clock;
    std::shared_ptr<Log> log;
    WriteGate& gate;
};

// track, search: the one that was searched for, and PanelSearch::id then. The search is closed as soon as the user has
// decided, so that nothing is chosen from it twice. Returns at once; the disk is only touched on the gate's lane. It asks before a picture
// of the album is replaced, whatever its name and kind, also if the user doesn't want to be asked, and names each that goes.
// Of one picture, saved as asked, nothing is told: it shows in the panel. If foobar2000 shows another one, the user is told that.
void savePictures(std::vector<ChosenPicture> chosen, TrackInfo track, std::uint64_t search, SaveParts parts, path::Style style = path::kNative);

JL_COMPONENT_END
