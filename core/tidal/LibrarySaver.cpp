//
//  LibrarySaver.cpp
//

#include "tidal/LibrarySaver.h"

#include "common/Codec.h"
#include "common/Text.h"
#include "tidal/DownloadTags.h"
#include "tidal/TextRules.h"
#include "tidal/TidalLog.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

using namespace std::chrono_literals;

static constexpr Millis kTrackLimit = 30s, kAlbumLimit = 60s, kStreamLimit = 60s, kTagLimit = 30s;
// A stalled transfer would hold the lane, and with it every other batch.
static constexpr Millis kDownloadIdle = 60s, kDownloadTotal = 240s, kDownloadLimit = 300s;
static constexpr Millis kCancelledLimit = 5s;  // for a request that was cancelled
static constexpr Millis kFfmpegGrace = 5s;

static void say(const std::string &message) { logInfo(("Library save: " + message).c_str()); }
static void complain(const std::string &message) { logError(("Library save: " + message).c_str()); }
static void debug(const std::string &message) { logDebug("Library save: " + message); }

struct LibrarySaver::Batch {
    std::uint64_t number = 0;
    std::vector<std::string> keys;
    SaveOptions options;
    std::string root;
    /// Null for a failed lookup: one lookup per album for the whole batch.
    std::map<std::string, Shared<Album>> albums = {};

    std::string relative(const std::string &path) const {
        for (const char separator : {'/', '\\'}) {
            if (path.starts_with(root + separator)) return path.substr(root.size() + 1);
        }
        return path;
    }
};

struct LibrarySaver::Saved {
    SaveOutcome outcome = SaveOutcome::Failed;
    std::optional<std::string> reason = {};
    /// The file on the disk: the one written, or the one already there when the
    /// track was skipped because it exists.
    std::string path = {};
    /// A raw container saved without ffmpeg.
    bool isUntagged = false;
    /// What foobar2000's tag writer puts into an .m4a.
    Metadata idTags = {};
    std::string name = {};
};

struct Pinned {
    std::string trackId;
    std::optional<Quality> quality = {};
};
/// Keys are "<trackID>" or "<trackID>|<QUALITY>". An unknown quality pins none.
static Pinned pinnedFrom(const std::string &key) {
    const std::size_t bar = key.find('|');
    if (bar == std::string::npos) return {key};
    return {key.substr(0, bar), qualityFromName(std::string_view(key).substr(bar + 1))};
}

std::optional<std::string> findFfmpeg(Files &files, Processes &processes, path::Style style) {
    if (style == path::Style::Windows) return processes.findProgram("ffmpeg");
    for (const char *const place : {"/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"}) {
        if (files.isExecutable(place)) return place;
    }
    return std::nullopt;
}

LibrarySaver::LibrarySaver(LibrarySaverDeps deps)
    : deps_(std::move(deps)), lane_(deps_.executor->makeLane("com.foobar2000.tidal.librarysaver", Priority::Default)) {}

// MARK: - Telling

void LibrarySaver::post(SaveEvent event) {
    if (isQuitting_) return;
    // Also from the main thread: observers never run inside save().
    deps_.executor->postMain([this, event = std::move(event)] {
        if (!isQuitting_) events.notify(event);
    });
}

void LibrarySaver::end(const Batch &batch, std::size_t unprocessed, SaveOutcome outcome, std::optional<std::string> reason) {
    post({.kind = SaveEvent::Kind::BatchEnded, .batch = batch.number, .count = unprocessed, .outcome = outcome, .reason = std::move(reason)});
}

// MARK: - Batches

void LibrarySaver::save(std::vector<std::string> keys, const std::string &folder, SaveOptions options) {
    if (keys.empty() || isQuitting_) return;
    const bool isLibrary = options.target == SaveTarget::Library;
    if (!isLibrary && folder.empty()) return;
    options.isFlat = options.isFlat && options.target == SaveTarget::Folder;

    const auto batch = std::make_shared<Batch>(Batch{.number = cancels_.enqueue(), .keys = std::move(keys), .options = std::move(options), .root = folder});
    post({.kind = SaveEvent::Kind::Queued, .batch = batch->number, .count = batch->keys.size()});
    lane_->post([this, batch] { run(*batch); });
}

void LibrarySaver::run(Batch &batch) {
    const std::size_t count = batch.keys.size();
    if (shouldStop(batch.number)) {
        say("batch of " + std::to_string(count) + " track(s) dropped (cancelled)");
        return end(batch, count, SaveOutcome::Cancelled);
    }
    // The menu is already gated, but never download when the hidden feature
    // flag is off.
    if (!deps_.host.isEnabled()) {
        complain("library download is disabled (tidal.TI_download_on is not set)");
        return end(batch, count, SaveOutcome::Failed, "downloads are turned off");
    }
    const bool isLibrary = batch.options.target == SaveTarget::Library;
    if (isLibrary) batch.root = deps_.host.libraryRoot();
    if (batch.root.empty()) {
        complain("no library root configured (Preferences > Tidal > Library)");
        return end(batch, count, SaveOutcome::Failed, "no library folder set");
    }
    const auto root = deps_.files->stat(batch.root);
    if (!root || root.value().type != FileInfo::Type::Folder) {
        complain((isLibrary ? "library root" : "folder") + (" not reachable: " + batch.root));
        return end(batch, count, SaveOutcome::Failed, "folder not reachable: " + batch.root);
    }
    post({.kind = SaveEvent::Kind::BatchStarted, .batch = batch.number, .name = batch.root});

    if (isLibrary && !genres_) genres_.emplace(deps_.host.genreMap());
    say("starting batch of " + std::to_string(count) + " track(s) -> " + batch.root);

    std::size_t saved = 0, skipped = 0, failed = 0, cancelled = 0, unprotected = 0, unprocessed = 0;
    for (std::size_t i = 0; i < count; ++i) {
        if (shouldStop(batch.number)) {
            unprocessed = count - i;
            cancelled += unprocessed;
            say("cancelled; abandoning remaining tracks");
            break;
        }
        const std::string fallbackName = "Track " + pinnedFrom(batch.keys[i]).trackId;
        post({.kind = SaveEvent::Kind::TrackStarted, .batch = batch.number, .index = i, .name = fallbackName});
        const Saved result = saveTrack(batch, i);

        // An .m4a gets its TIDAL id through foobar2000 before its rows swap,
        // so Pull sees the tag the moment the row changes. One already there
        // (skipped) is tagged too.
        const bool hasFile = !result.path.empty();
        if (hasFile && text::lower(path::extension(result.path)) == "m4a") {
            if (!writeTags(result.path, result.idTags)) {
                ++unprotected;
                if (!isQuitting_) complain("could not write the TIDAL_TRACK_ID tag, not protected from Pull: " + batch.relative(result.path));
            }
        } else if (result.isUntagged) {
            ++unprotected;
        }

        post({.kind = SaveEvent::Kind::TrackEnded,
              .batch = batch.number,
              .index = i,
              .name = result.name.empty() ? fallbackName : result.name,
              .outcome = result.outcome,
              .reason = result.reason});
        switch (result.outcome) {
            case SaveOutcome::Saved: ++saved; break;
            case SaveOutcome::Skipped: ++skipped; break;
            case SaveOutcome::Failed: ++failed; break;
            case SaveOutcome::Cancelled: ++cancelled; break;
        }
        if (hasFile) swapRows(batch, batch.keys[i], result.path);
    }

    say("done \xE2\x80\x94 " + std::to_string(saved) + " saved, " + std::to_string(skipped) + " skipped, " + std::to_string(failed) + " failed" +
        (cancelled > 0 ? ", " + std::to_string(cancelled) + " cancelled" : ""));
    if (unprotected > 0) {
        // Pull and Push recognise a saved file by its TIDAL_TRACK_ID tag.
        say(std::to_string(unprotected) +
            " file(s) have no TIDAL_TRACK_ID tag (the tag write failed, or saved without ffmpeg); a Pull that updates their playlist replaces "
            "them with the tidal:// entries again");
    }
    // After every swap of the batch was queued, so it arrives after them.
    end(batch, unprocessed, SaveOutcome::Cancelled);
}

// MARK: - One track

static std::string shownName(const Track &track, const std::string &title) { return track.artist.value_or("?") + " - " + title; }

LibrarySaver::Saved LibrarySaver::saveTrack(Batch &batch, std::size_t index) {
    const std::string trackId = pinnedFrom(batch.keys[index]).trackId;
    const Shared<Track> track = fetchTrack(trackId);
    if (!track) {
        if (shouldStop(batch.number)) return {SaveOutcome::Cancelled, "cancelled"};
        complain("metadata fetch failed for track " + trackId);
        return {SaveOutcome::Failed, "metadata fetch failed"};
    }
    const std::string name = shownName(*track, track->displayTitle());
    post({.kind = SaveEvent::Kind::TrackStarted, .batch = batch.number, .index = index, .name = name});

    // Never the track artist instead: one album would split into a folder per
    // track artist.
    const std::string albumId = track->albumId.value_or("");
    const Shared<Album> lookup = albumId.empty() ? nullptr : albumOf(batch, albumId);
    if (!lookup && shouldStop(batch.number)) return {.outcome = SaveOutcome::Cancelled, .reason = "cancelled", .name = name};
    const std::string albumTitle = track->album.value_or(""), lookupArtist = lookup ? lookup->artist.value_or("") : "";
    const auto album = saveAlbum({.trackAlbumId = albumId,
                                  .trackAlbumTitle = albumTitle,
                                  .trackTitle = track->title,
                                  .lookupArtist = lookupArtist,
                                  .lookupTitle = lookup ? std::string_view(lookup->title) : "",
                                  .lookupReleaseDate = lookup ? lookup->releaseDate : std::nullopt});
    if (!album) {
        const std::string why = albumId.empty() ? "the track has no album ID"
                                                : "album " + albumId + (lookup ? " has no artist" : " could not be looked up");
        complain("album lookup failed (" + why + "): " + name);
        return {.outcome = SaveOutcome::Failed, .reason = "album lookup failed", .name = name};
    }

    Saved result = saveTo(batch, index, *track, *album);
    result.name = name;
    result.idTags = idTags(track->id.empty() ? trackId : track->id, track->isrc.value_or(""), *album);
    return result;
}

/// Nothing: no collection was chosen.
std::optional<std::string> LibrarySaver::albumFolder(const Batch &batch, const SaveAlbum &album) {
    if (batch.options.isFlat) return batch.root;
    if (batch.options.target != SaveTarget::Library) {
        return path::join(batch.root, albumFolderName(album.artist, album.year, album.title, album.isCompilation));
    }
    const std::string name = album.isCompilation ? "VA album \"" + album.title + "\"" : album.artist;
    const std::string collection = collectionFor(genreKey(album), name, batch.root, batch.number);
    if (collection.empty()) return std::nullopt;
    const std::string folder = path::join(batch.root, collection);
    const std::string known = album.isCompilation ? "" : artistFolder(namesIn(folder), album.artist).value_or("");
    return path::join(folder, albumPath(album.artist, album.year, album.title, album.isCompilation, known));
}

LibrarySaver::Saved LibrarySaver::saveTo(const Batch &batch, std::size_t index, const Track &track, const SaveAlbum &album) {
    const std::string name = shownName(track, track.title);
    const auto stopped = [&] { return shouldStop(batch.number); };
    const Saved cancelled{SaveOutcome::Cancelled, "cancelled"};

    const auto folder = albumFolder(batch, album);
    if (!folder) {
        if (stopped()) return cancelled;
        say("skipped (no collection chosen): " + name);
        return {SaveOutcome::Skipped, "no genre collection chosen"};
    }

    // Before the extension is decided.
    const auto [trackId, pinned] = pinnedFrom(batch.keys[index]);
    const Shared<PlaybackInfo> info = resolve(trackId, pinned);
    if (!info) {
        if (stopped()) return cancelled;
        complain("stream resolution failed: " + name);
        return {SaveOutcome::Failed, "stream unavailable"};
    }
    const bool isDash = info->dashSegmentCount > 0 && !info->dashMediaTemplate.value_or("").empty();
    const bool isFlac = text::upper(info->codec.value_or("")) == "FLAC";
    const bool isMp4 = isDash || !isFlac;  // the container that TIDAL gives
    if (!ffmpeg_) ffmpeg_ = deps_.host.findFfmpeg();
    const bool hasFfmpeg = ffmpeg_->has_value();

    const auto fileName = [&](std::string_view extension) {
        const std::string title = track.displayTitle();
        return batch.options.isFlat ? flatFileName(track.artist.value_or(""), title, index + 1, flatPositionWidth(batch.keys.size()), extension)
                                    : trackFileName(track.trackNumber, track.discNumber, title, extension);
    };
    const auto skippedAsThere = [&](const std::string &path) {
        say("exists, skipping: " + batch.relative(path));
        return Saved{SaveOutcome::Skipped, "exists", path};
    };

    // FLAC in segments is an fMP4, which ffmpeg remuxes to .flac; without it
    // the raw file is an .m4a.
    const std::string finished = fileName(isFlac || isDash ? (isDash && !hasFfmpeg ? "m4a" : "flac") : "m4a");
    std::string path = path::join(*folder, finished);
    if (isThere(path)) return skippedAsThere(path);

    SharedBytes audio;
    if (isDash) {
        audio = deps_.dash.blob(dashTrack(trackId, *info), [&] {
            if (deps_.whileWaiting) deps_.whileWaiting();
            return stopped();
        });
    } else if (info->streamUrl) {
        audio = download(*info->streamUrl, batch.number);
    }
    if (!audio || audio->empty()) {
        if (stopped()) return cancelled;
        complain("download failed: " + name);
        return {SaveOutcome::Failed, "download failed"};
    }

    if (const Status made = deps_.files->makeFolder(*folder, true); !made) {
        complain("cannot create " + *folder + ": " + made.error().message);
        return {SaveOutcome::Failed, "cannot create the album folder"};
    }

    bool isRemuxed = false;
    if (hasFfmpeg) {
        const std::string part = path::join(*folder, partFileName(finished));
        switch (remux(*audio, isMp4 ? "mp4" : "flac", part, downloadTags(track, album), batch.number)) {
            case Remux::Interrupted: return cancelled;
            case Remux::Failed: break;
            case Remux::Done:
                if (!finishPart(part, path)) return {SaveOutcome::Failed, "could not rename the finished file"};
                isRemuxed = true;
        }
    }
    if (!isRemuxed) {
        const std::string raw = fileName(isMp4 ? "m4a" : "flac");
        path = path::join(*folder, raw);
        if (isThere(path)) return skippedAsThere(path);
        const std::string part = path::join(*folder, partFileName(raw));
        (void)deps_.files->remove(part);  // stale from an earlier interrupted run
        if (const Status written = deps_.files->write(part, *audio, {.atomic = false}); !written) {
            (void)deps_.files->remove(part);
            complain("write failed: " + path + " (" + written.error().message + ")");
            return {SaveOutcome::Failed, "write failed"};
        }
        if (!finishPart(part, path)) return {SaveOutcome::Failed, "could not rename the finished file"};
        if (hasFfmpeg) complain("ffmpeg remux failed, saved raw container instead: " + batch.relative(path));
        else say("ffmpeg not found \xE2\x80\x94 saved raw container without tags");
    }

    // A flat folder holds many albums: one cover.jpg would show one album's
    // art for all of them.
    if (!batch.options.isFlat) saveCover(*folder, track, batch.number);
    say("saved (" + info->qualityDescription() + "): " + batch.relative(path));
    return {.outcome = SaveOutcome::Saved, .path = path, .isUntagged = !isRemuxed};
}

/// The move fails rather than replace a file that appeared meanwhile. The part
/// file never stays.
bool LibrarySaver::finishPart(const std::string &part, const std::string &path) {
    const Status moved = deps_.files->rename(part, path, false);
    if (moved) return true;
    (void)deps_.files->remove(part);
    complain("could not rename the finished file to " + path + ": " + moved.error().message);
    return false;
}

std::vector<std::string> LibrarySaver::namesIn(const std::string &folder) const {
    std::vector<std::string> names;
    (void)deps_.files->visit(folder, [&](const std::string &name, FileInfo::Type) {
        names.push_back(name);
        return true;
    });
    return names;
}

// MARK: - The genre collection

/// The existing curation on the disk wins: an artist folder in some collection
/// pins the artist there. Then the remembered choice, then the question, whose
/// answer is remembered. Empty: none.
std::string LibrarySaver::collectionFor(const std::string &key, const std::string &name, const std::string &root, std::uint64_t batch) {
    std::vector<std::string> collections = collectionNames(namesIn(root), deps_.host.comesBefore);
    if (!key.starts_with("va-album:")) {
        for (const std::string &collection : collections) {
            if (!artistFolder(namesIn(path::join(root, collection)), key)) continue;
            debug(name + " pinned to " + collection + " by existing artist folder");
            return collection;
        }
    }
    if (std::string remembered = genres_->find(key); !remembered.empty()) return remembered;

    std::string chosen = askForCollection(name, std::move(collections), batch);
    if (!chosen.empty()) {
        genres_->set(key, chosen);
        deps_.host.setGenreMap(genres_->json());
    }
    return chosen;
}

/// Blocks the lane while the user answers.
std::string LibrarySaver::askForCollection(const std::string &name, std::vector<std::string> collections, std::uint64_t batch) {
    if (shouldStop(batch)) return "";
    const auto arrival = std::make_shared<Arrival<GenreAnswer>>();
    deps_.executor->postMain([this, arrival, question = GenreQuestion{"Genre collection for " + name, std::move(collections)}] {
        arrival->bring(isQuitting_ ? GenreAnswer{} : deps_.host.askForCollection(question));
    });
    if (await(*arrival, std::nullopt, [this] { return isQuitting_.load(); }) != Waited::Arrived) return "";
    const GenreAnswer answer = arrival->take();
    if (answer.button == GenreAnswer::Button::CancelRemaining) cancelAll();
    const std::string_view typed = text::trim(answer.collection, text::TrimSet::Whitespace);
    return answer.button == GenreAnswer::Button::Save && !typed.empty() ? collectionFolder(typed) : "";
}

// MARK: - ffmpeg

/// The last `units` UTF-16 units of what a program said.
static std::string tailOf(const std::string &said, std::size_t units) {
    const auto wide = text::toUtf16(said);
    if (!wide) return "";
    return wide->size() > units ? text::fromUtf16(std::u16string_view(*wide).substr(wide->size() - units)) : said;
}

/// Stream-copies the audio with the tags to `output`, a ".part" name. On
/// anything but Done, `output` is left absent.
LibrarySaver::Remux LibrarySaver::remux(ByteView audio, std::string_view extension, const std::string &output, Metadata tags, std::uint64_t batch) {
    // A stale part file from an earlier interrupted run never survives.
    (void)deps_.files->remove(output);
    const std::string input =
        path::join(deps_.temporaryFolder, "jl-tidal-save-" + Uuid::random().text(true) + "." + std::string(extension));
    if (!deps_.files->write(input, audio)) return Remux::Failed;

    const auto arrival = std::make_shared<Arrival<ProcessResult>>();
    const auto started = deps_.processes->start(
        {.program = **ffmpeg_, .arguments = ffmpegArguments(input, output, std::move(tags)), .killAfter = kFfmpegGrace},
        [arrival](ProcessResult result) { arrival->bring(std::move(result)); });
    if (!started) {
        complain("ffmpeg launch failed: " + started.error().message);
        (void)deps_.files->remove(input);
        return Remux::Failed;
    }
    const bool isInterrupted = await(*arrival, std::nullopt, [&] { return shouldStop(batch); }) != Waited::Arrived;
    if (isInterrupted) {
        started.value()->terminateTree();
        await(*arrival, std::nullopt, {});
    }
    (void)deps_.files->remove(input);

    if (isInterrupted) {
        (void)deps_.files->remove(output);
        say("ffmpeg stopped (cancelled)");
        return Remux::Interrupted;
    }
    const ProcessResult result = arrival->take();
    if (result.signalled || result.exitCode != 0) {
        complain("ffmpeg exit " + std::to_string(result.exitCode) + ": " + tailOf(result.errors, 500));
        (void)deps_.files->remove(output);
        return Remux::Failed;
    }
    return Remux::Done;
}

// MARK: - Through foobar2000

/// Waits for the write, so the swap and the end of the batch stay after it.
/// Whether the file carries the tags then. A Cancel doesn't interrupt it.
bool LibrarySaver::writeTags(const std::string &path, Metadata tags) {
    if (isQuitting_ || tags.empty() || tags.front().first != kMetadataTrackId) return false;
    const auto arrival = std::make_shared<Arrival<TagWriteResult>>();
    deps_.executor->postMain([this, arrival, path, tags = std::move(tags)] {
        if (isQuitting_) return arrival->bring({});
        deps_.host.writeTags(path, tags, [arrival](TagWriteResult result) { arrival->bring(result); });
    });
    switch (await(*arrival, kTagLimit, [this] { return isQuitting_.load(); })) {
        case Waited::Aborted: return false;
        case Waited::TimedOut: complain("tag write did not finish within 30 s: " + path); return false;
        case Waited::Arrived: break;
    }
    const TagWriteResult result = arrival->take();
    if (result.wasTagged) debug("tag already present: " + path);
    return result.isTagged;
}

void LibrarySaver::swapRows(const Batch &batch, const std::string &key, const std::string &path) {
    if (!batch.options.swap || isQuitting_) return;
    const auto rows = batch.options.swap->pathsByKey.find(key);
    if (rows == batch.options.swap->pathsByKey.end() || rows->second.empty()) return;
    deps_.executor->postMain([this, swap = batch.options.swap, &wanted = rows->second, path] {
        if (!isQuitting_) deps_.host.swapRows(swap->playlist, wanted, path);
    });
}

// MARK: - From TIDAL

/// `limit` nothing: as long as it takes.
template <class T> Waited LibrarySaver::await(Arrival<T> &arrival, std::optional<Millis> limit, const std::function<bool()> &isAborted) {
    const MonoTime start = deps_.clock->awake();
    while (!arrival.wait(lookInterval.load())) {
        if (deps_.whileWaiting) deps_.whileWaiting();
        if (arrival.wait(Millis(0))) break;
        if (isAborted && isAborted()) return Waited::Aborted;
        if (limit && deps_.clock->awake() - start >= *limit) return Waited::TimedOut;
    }
    return Waited::Arrived;
}

Shared<Track> LibrarySaver::fetchTrack(const std::string &trackId) {
    const auto arrival = std::make_shared<Arrival<Shared<Track>>>();
    deps_.streams.fetchTrack(trackId, [arrival](const Shared<Track> &track, const std::optional<Failure> &) { arrival->bring(track); });
    return await(*arrival, kTrackLimit, {}) == Waited::Arrived ? arrival->take() : nullptr;
}

/// A failure is kept, too, so the album's other tracks fail at once instead of
/// each waiting out the retries again. A Cancel is not.
Shared<Album> LibrarySaver::albumOf(Batch &batch, const std::string &albumId) {
    if (const auto known = batch.albums.find(albumId); known != batch.albums.end()) return known->second;
    if (shouldStop(batch.number)) return nullptr;

    struct Answer {
        Shared<Album> album;
        std::string failure;
    };
    const auto arrival = std::make_shared<Arrival<Answer>>();
    deps_.api.album(albumId, [arrival](const Album *album, const std::optional<Failure> &failure) {
        arrival->bring({album ? std::make_shared<const Album>(*album) : nullptr, failure ? failure->message : "no album"});
    });
    switch (await(*arrival, kAlbumLimit, [&] { return shouldStop(batch.number); })) {
        case Waited::Aborted: return nullptr;
        case Waited::TimedOut:
            complain("album " + albumId + " lookup did not finish within 60 s");
            return batch.albums[albumId] = nullptr;
        case Waited::Arrived: break;
    }
    const Answer answer = arrival->take();
    if (!answer.album) complain("album " + albumId + " lookup failed: " + answer.failure);
    return batch.albums[albumId] = answer.album;
}

/// At the quality the playlist entry pins, so the saved file matches what the
/// entry plays.
Shared<PlaybackInfo> LibrarySaver::resolve(const std::string &trackId, std::optional<Quality> quality) {
    const auto arrival = std::make_shared<Arrival<Shared<PlaybackInfo>>>();
    const StreamDone done = [arrival](const Shared<PlaybackInfo> &info, const std::optional<Failure> &) { arrival->bring(info); };
    if (quality) deps_.streams.resolveStream(trackId, *quality, done);
    else deps_.streams.resolveStream(trackId, done);
    return await(*arrival, kStreamLimit, {}) == Waited::Arrived ? arrival->take() : nullptr;
}

SharedBytes LibrarySaver::download(const std::string &url, std::uint64_t batch) {
    HttpRequest request;
    request.url = url;
    request.idleTimeout = kDownloadIdle;
    request.totalTimeout = kDownloadTotal;
    const CancelToken cancel;
    const auto arrival = std::make_shared<Arrival<SharedBytes>>();
    deps_.http->send(std::move(request), cancel, [arrival](Result<HttpResponse> r) {
        const bool isGood = r && r.value().status >= 200 && r.value().status < 300;
        arrival->bring(isGood ? std::make_shared<const Bytes>(std::move(r.value().body)) : nullptr);
    });
    if (await(*arrival, kDownloadLimit, [&] { return shouldStop(batch); }) == Waited::Arrived) return arrival->take();
    cancel.cancel();
    await(*arrival, kCancelledLimit, {});
    return nullptr;
}

/// The 1280 px picture, else the one the track names.
void LibrarySaver::saveCover(const std::string &folder, const Track &track, std::uint64_t batch) {
    const std::string path = path::join(folder, "cover.jpg");
    if (isThere(path) || !track.albumArtUrl) return;
    SharedBytes image = download(replaceText(*track.albumArtUrl, "640x640", "1280x1280"), batch);
    if ((!image || image->empty()) && !shouldStop(batch)) image = download(*track.albumArtUrl, batch);
    if (image && !image->empty()) (void)deps_.files->write(path, *image);
}

JL_COMPONENT_END
