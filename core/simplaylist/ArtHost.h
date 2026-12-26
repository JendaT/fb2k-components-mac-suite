//
//  ArtHost.h
//  foo_simplaylist_mac
//
//  What the art cache needs of foobar2000 and of the platform: tracks to ask about, pictures it only carries around, the
//  folders cover files are in, and the open-path probe's marks.
//

#pragma once

#include "common/Base.h"
#include "ArtNegatives.h"
#include "ArtStore.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

// --- foobar2000 ---

struct ArtHostAnswer {
    ArtAnswer answer = ArtAnswer::Failed;
    SharedBytes bytes;  // The image file as the host has it. Only with Image.
};

// One load's or recheck's track, with an abort of its own. Used on a worker; abort and isAborting on any thread. None of
// these throw. Destroying it may call the host.
struct ArtTrack {
    struct Tags {
        std::string album, artist;
    };
    virtual ~ArtTrack() = default;
    virtual std::optional<std::string> path() = 0;
    virtual Tags tags() = 0;  // Empty where there's none, or once the host is shutting down.
    // The host's own search. Which way it failed is the answer: only a real no-art answer may end up as a negative, as an
    // unreachable volume or a read error says nothing about the art.
    virtual ArtHostAnswer askManager() = 0;
    // Whether a not-found can be believed: the track is there, or its scheme has no volume that could come back.
    virtual bool isReachable() = 0;
    virtual bool isAborting() const = 0;
    virtual void abort() = 0;
};

// The track a panel wants a cover of.
struct ArtJob {
    virtual ~ArtJob() = default;
    virtual std::unique_ptr<ArtTrack> track() const = 0;
};

// Tracks the host said have changed. Used on the store's lane.
struct ArtChange {
    virtual ~ArtChange() = default;
    virtual size_t count() const = 0;
    virtual std::optional<std::string> cover(size_t i) const = 0;  // Its artStoreKey.
    virtual std::unique_ptr<ArtTrack> track(size_t i) const = 0;
};

// --- The platform ---

// A picture in the platform's own form. What a panel is given is one of these, the same object each time.
struct ArtPicture {
    virtual ~ArtPicture() = default;
    virtual size_t bytes() const = 0;  // artImageBytes of its pixels.
};
using ArtPicturePtr = std::shared_ptr<const ArtPicture>;

// On any thread but the main one, several at once. None of these throw.
struct ArtPictures {
    struct Encoded {
        SharedBytes bytes;
        ArtKind kind = ArtKind::NoArt;
    };
    virtual ~ArtPictures() = default;
    // Whatever bytes an image file has. Null says they aren't an image. One that opens can still turn out not to render,
    // as a file cut short does. Null too, with tooLarge set, for one of more than kArtMaxSourcePixels by its headers.
    virtual ArtPicturePtr open(const SharedBytes &file, bool &tooLarge) = 0;
    // Drawn at artSizeForStore. Null if it won't render.
    virtual ArtPicturePtr forStore(const ArtPicture &source) = 0;
    // As ArtImageRules.h says. Nothing if it can't be.
    virtual std::optional<Encoded> encode(const ArtPicture &sized) = 0;
    // The store's bytes drawn at artSizeForPanel, with its wash if those are wanted (ArtWash.h). Null if they won't render.
    virtual ArtPicturePtr decode(const SharedBytes &stored, int pixels) = 0;
};

// Folders as the platform spells them. On a worker.
struct ArtFolders {
    struct File {
        std::string path;   // To open it by.
        std::string shown;  // To name it by.
    };
    virtual ~ArtFolders() = default;
    // This folder without links, if it's there and is one.
    virtual std::optional<std::string> resolve(const std::string &folder) = 0;
    // A name in a folder that resolve gave. Nothing if no file can have it.
    virtual std::optional<File> file(const std::string &folder, const std::string &name) = 0;
};

// What the open-path probe logs (docs/OPEN_PATH_PROBE.md): its names for these are in brackets.
enum class ArtMark {
    Request, RequestOver,                 // A load started, for a key in view or near it (art_req, art_req_over).
    LoadStart,                            // It has a worker (art_op).
    LoadBegin, LoadEnd,                   // Its work. End: the answer's code (art_mgr).
    LoadOverBegin, LoadOverEnd,           // The same for a key near the view (art_mgr_over).
    HostBegin, HostEnd,                   // The host's part. End: 0 the fetch, 1 whether the track is there (art_host).
    RecheckBegin, RecheckEnd,             // End: the answer's code, and 1 for the bytes that are stored (art_recheck).
    ReadBegin, ReadEnd,                   // End: 0 miss, 1 image, 2 no art, 3 corrupt, and 1 for near the view (art_store).
    SweepBegin, SweepEnd,                 // (art_sweep)
    Done, DoneOver,                       // An answer, for a key in view or not: 1 with an image (art_done, art_done_over).
    Stale,                                // Tracks changed: how many, those known, those queued (art_stale).
};
struct ArtTrace {
    virtual ~ArtTrace() = default;
    virtual void mark(ArtMark mark, int32_t a, int32_t b, int32_t c) = 0;  // Any thread.
};

struct ArtPlatform {
    std::shared_ptr<Files> files;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Clock> clock;
    std::shared_ptr<Log> log;
    std::shared_ptr<ArtPictures> pictures;
    std::shared_ptr<ArtFolders> folders;
    // The rest is the probe's, and may be empty.
    std::shared_ptr<ArtTrace> trace;
    std::function<std::optional<ArtAnswer>(const ArtTrack &)> beforeFetch;  // An answer to give in place of the host's.
    std::function<bool()> mayRecheck;

    void mark(ArtMark what, int32_t a = 0, int32_t b = 0, int32_t c = 0) const {
        if (trace) trace->mark(what, a, b, c);
    }
};

}  // namespace art
JL_COMPONENT_END
