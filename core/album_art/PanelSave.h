#pragma once

#include "album_art/EmbedRules.h"
#include "album_art/LightboxModel.h"
#include "album_art/TrackInfo.h"
#include "common/Input.h"
#include "common/Log.h"

JL_COMPONENT_BEGIN(album_art)

// Saving what was chosen in the lightbox: which questions come, where the pictures go, and what the panel says after it.
inline constexpr double kFileJpegQuality = 0.9;                    // the tags' is kEmbedJpegQuality

// Where to, as bits: so the choice is stored.
enum SaveOption : std::uint64_t { kSaveToFolder = 1, kSaveToTags = 2, kSaveRemember = 4 };

// The choice of a user who doesn't want to be asked. Each platform has its own store for it, under these names.
struct SaveChoice {
    static constexpr const char *kOptionsKey = "ArtworkDefaultSaveOptions", *kAskKey = "ArtworkShowSaveConfirmation";
    virtual ~SaveChoice() = default;
    virtual bool asks() = 0;                                       // true if nothing is stored
    virtual std::uint64_t options() = 0;                           // 0 if nothing is stored
    virtual void remember(std::uint64_t options) = 0;              // and asks no more
    virtual void reset() = 0;                                      // asks again, and forgets the options
};

struct SaveQuestion {
    struct Tick { std::string title; SaveOption option; bool on = false, enabled = true; Rect box; };
    static constexpr Size kTicksSize{300, 70};                     // the boxes are in this, y down
    Prompt prompt;
    std::vector<Tick> ticks;                                       // maybe none
};
struct SavePlace { std::string title, name; std::optional<std::string> folder; };   // to begin with; none: the system's

// The dialogs and the files. Main thread. An answer may come inside the call.
struct SaveHost {
    virtual ~SaveHost() = default;
    virtual void ask(SaveQuestion question, std::function<void(std::optional<std::uint64_t> options)> answered) = 0;   // on the panel's window; none: cancelled
    virtual void askFile(SavePlace place, bool onWindow, std::function<void(std::optional<std::string> file)> answered) = 0;   // for a .jpg
    virtual std::optional<std::string> askFolder(SavePlace place) = 0;   // waits. It may be made there
    virtual int askAndWait(const Prompt& prompt) = 0;

    virtual bool exists(const std::string& file) = 0;
    virtual bool writable(const std::string& file) = 0;            // an existing one. A hint: the write itself tells
    virtual Bytes jpeg(const AnyPicture& picture, double quality) = 0;   // empty: it can't be made
    virtual std::optional<std::string> write(const std::string& file, ByteView data) = 0;   // whole or not at all. Why not, if it failed
    virtual EmbedReport embed(const std::string& location, RemoteType type, ByteView jpeg) = 0;   // TrackInfo::location
};

// The panel. After it has gone, a save that is under way goes on without it: then none of these does anything.
struct SavePanel {
    virtual ~SavePanel() = default;
    virtual std::optional<TrackInfo> track() = 0;                  // as it is now, maybe not the one that is saved for
    virtual void stopSearch() = 0;                                 // its results stay
    virtual void showSaved(const AnyPicture& picture) = 0;            // until the next fetch brings it
    virtual void refresh() = 0;
    virtual void forgetResults() = 0;                              // of the search
    virtual void showError(const std::string& message) = 0;        // in the footer
    virtual void showPassingError(const std::string& message) = 0;
    virtual void hideFooter() = 0;
};

struct SaveParts {
    std::shared_ptr<SavePanel> panel;
    std::shared_ptr<SaveHost> host;
    std::shared_ptr<SaveChoice> choice;
    std::shared_ptr<Log> log;
};

// track: the one that was searched for. One picture and several go two ways, with other questions and other words. Both ask
// before a file is replaced, also if the user doesn't want to be asked.
void savePictures(std::vector<ChosenPicture> chosen, TrackInfo track, SaveParts parts, path::Style style = path::kNative);

JL_COMPONENT_END
