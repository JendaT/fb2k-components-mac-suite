#include "album_art/AutoCovers.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr const char* kNoMatch = "No certain match. Try Find Cover...";
constexpr const char* kUnanswered = "Not every source answered. It will be tried again";
constexpr const char* kLeftAlone = "Automatic covers leave this folder alone";
constexpr const char* kListUnreadable = "They rest: the list of folders to leave alone can't be read. Please add them again";
constexpr const char* kLogUnusable = "They rest: the list of saved covers can't be read or written, so nothing could be undone";

// "mac-volume://<id>/Music/Album": a drive that is mounted twice, or gets another id, is still the same folder.
std::string_view withoutDrive(std::string_view hostFolder) {
    constexpr std::string_view kScheme = "mac-volume://";
    if (!hostFolder.starts_with(kScheme)) return {};
    const auto slash = hostFolder.find('/', kScheme.size());
    return slash == hostFolder.npos ? std::string_view() : hostFolder.substr(slash);
}

bool isIn(std::string_view folder, std::string_view around, path::Style style) {
    return !folder.empty() && !around.empty() && path::isWithin(comparablePath(folder), comparablePath(around), style);
}

// Intake's mark on what it works on: ".intake.json", ".intake.<id>.json"
bool isIntakeMark(std::string_view name) { return text::startsWithAsciiCase(name, ".intake") && text::lowerAscii(name).ends_with(".json"); }

}  // namespace

std::optional<FolderRefusal> refusesCovers(Files& files, WriteHost& writer, const std::string& hostFolder, const std::string& folder, const std::vector<SkipFolder>& skip, path::Style style) {
    const FolderRefusal unreachable{"The folder can't be read", true};
    const Result<std::string> real = files.realPath(folder);
    if (!real) return unreachable;
    for (const SkipFolder& s : skip) {
        const std::string_view drive = withoutDrive(s.host);
        if (isIn(hostFolder, s.host, style) || isIn(folder, s.native, style) || (drive.size() > 1 && isIn(withoutDrive(hostFolder), drive, style))) return FolderRefusal{kLeftAlone};
        if (s.native.empty()) continue;
        if (const Result<std::string> there = files.realPath(s.native); there && isIn(real.value(), there.value(), style)) return FolderRefusal{kLeftAlone};
    }
    for (const std::string& place : {folder, path::parent(folder, style)}) {
        bool marked = false;
        const Status visited = files.visit(place, [&](const std::string& name, FileInfo::Type) {
            marked = isIntakeMark(name);
            return !marked;
        });
        if (marked) return FolderRefusal{"Intake works on this folder"};
        if (!visited) return unreachable;
    }
    const auto pictures = picturesOf(files, folder, RemoteType::Front, style);
    if (!pictures) return unreachable;
    if (!pictures.value().empty()) {
        const FolderPicture& first = pictures.value().front();
        return FolderRefusal{std::string(path::fileName(first.path, style)) + (first.damaged ? " is empty. Try Find Cover..." : " is there, but foobar2000 doesn't show it")};
    }
    if (!writer.writable(folder)) return FolderRefusal{"The folder can't be written to"};
    return std::nullopt;
}

template <class F> auto AutoCovers::current(F f) {
    return [weak = weak_from_this(), step = step_, f = std::move(f)](auto... answer) {
        const auto self = weak.lock();
        if (self && self->step_ == step) f(std::move(answer)...);
    };
}

// What plays

void AutoCovers::playing(std::optional<TrackInfo> track) {
    playing_ = std::move(track);
    wasOn_ = on();
    wait();
}

void AutoCovers::settingsChanged() {
    const bool now = on();
    if (std::exchange(wasOn_, now) != now) {
        if (now) wait();
        else stop();
    }
    p_.covers->changed().notify();
}

void AutoCovers::quit() {
    over_ = true;
    stop();
    ++step_;
}

void AutoCovers::stop() {
    timer_.reset();
    next_.reset();
    writes_.cancel();
    if (!job_ || writing_) return;
    ++step_;
    p_.host->stop();
    p_.finder->cancel();
    job_.reset();
}

void AutoCovers::wait() {
    timer_.reset();
    if (!on() || !playing_ || !playing_->folder) return;
    timer_ = p_.executor->after(kPlayedFor, [this] {
        if (!on() || !playing_) return;
        if (job_) next_ = playing_;
        else start(*playing_);
    });
}

// One album

void AutoCovers::start(TrackInfo track) {
    if (!resting_.empty()) return;
    ++step_;
    const std::string folder = siblingOf(track.location, "", style_);
    job_ = Job{.track = std::move(track), .folder = folder, .key = {}, .album = {}};
    // Until the file has been read nobody knows what is to be left alone.
    post([covers = p_.covers, executor = p_.executor, read = current([this] {
        if (p_.covers->usable()) check();
        else end();
    })](WriteGate::Turn& turn) {
        if (!turn.begin()) return;
        (void)covers->load();
        executor->postMain(read);
    });
}

void AutoCovers::end(std::optional<std::string> line) {
    ++step_;
    if (line) lines_[job_->folder] = std::move(*line);
    else lines_.erase(job_->folder);
    job_.reset();
    writing_ = false;
    p_.covers->changed().notify();
    if (!on()) next_.reset();
    if (next_) start(*std::exchange(next_, std::nullopt));
}

void AutoCovers::rest(std::string why) {
    p_.log->line("Automatic covers: " + why);
    resting_ = std::move(why);
    next_.reset();
}

// An Undo knows the album as the track named it or as the folder did, and the two differ if the tracks name the discs of one folder.
bool AutoCovers::leftAlone() const { return p_.covers->isLeftAlone(job_->key) || p_.covers->isLeftAlone(albumKey(job_->folder, job_->track.album)); }

std::optional<std::vector<SkipFolder>> AutoCovers::skipFolders() {
    const auto stored = storedSkipFolders(*p_.settings);
    if (!stored) return std::nullopt;
    std::vector<SkipFolder> skip;
    for (const std::string& folder : *stored) skip.push_back({folder, p_.host->nativeFolder(folder)});
    return skip;
}

// First what costs least.
void AutoCovers::check() {
    ++step_;
    const auto skip = skipFolders();
    if (!skip) return end();
    p_.host->look(job_->track, true, current([this, skip = *skip](AlbumLook look) {
        if (look.cover != CoverState::Missing) return end();
        const auto answer = current([this](std::uint64_t volume, std::optional<FolderRefusal> refused) {
            const auto errors = errors_.find(volume);
            if (refused) end(refused->unreachable ? std::nullopt : std::optional(refused->why));
            else if (errors != errors_.end() && errors->second >= kMostErrors) end("Saving to this drive has failed several times. Nothing more is saved there until foobar2000 starts again");
            else this->look();
        });
        p_.executor->post(Priority::Utility, [files = p_.files, writer = p_.writer, executor = p_.executor, host = job_->folder, folder = *job_->track.folder, skip, style = style_, answer] {
            const Result<FileInfo> place = files->stat(folder);
            executor->postMain([answer, volume = place ? place.value().volume : 0, refused = refusesCovers(*files, *writer, host, folder, skip, style)] { answer(volume, refused); });
        });
    }));
}

void AutoCovers::look() {
    ++step_;
    p_.host->look(job_->track, false, current([this](AlbumLook look) {
        if (look.cover != CoverState::Missing) return end();
        if (!look.album.oneAlbum) return end(look.album.why);
        job_->album = std::move(look.album.album);
        job_->key = albumKey(job_->folder, job_->album.album);
        search();
    }));
}

void AutoCovers::search() {
    ++step_;
    if (leftAlone()) return end("A cover was undone here. Try Find Cover...");
    const std::set<std::string> sources = p_.sources();
    const int smallest = storedSmallest(*p_.settings);
    if (sources.empty()) return end("No source to ask. See Automatic Covers...");
    if (p_.covers->wasTried(job_->key, sources, smallest, p_.clock->wall())) return end(kNoMatch);
    if (const auto last = unanswered_.find(job_->key); last != unanswered_.end() && p_.clock->awake() - last->second < kAskAgain) return end(kUnanswered);
    if (!p_.online()) return end();
    p_.finder->find(job_->album, smallest, current([this, sources, smallest](FinderResult result) {
        if (result.cover && result.cover->artwork.match.level <= MatchLevel::Proved) return found(std::move(result));
        if (!result.everySourceAnswered) {
            unanswered_[job_->key] = p_.clock->awake();
            return end(kUnanswered);
        }
        post([covers = p_.covers, log = p_.log, key = job_->key, tried = Tried{p_.clock->wall(), sources, smallest}](WriteGate::Turn& turn) {
            if (!turn.begin()) return;
            if (const Status noted = covers->noteTried(key, tried); !noted) log->line("The list of saved covers can't be written: " + noted.error().message);
        });
        end(kNoMatch);
    }));
}

// The search took a while: all is looked at again.
void AutoCovers::found(FinderResult result) {
    ++step_;
    p_.host->look(job_->track, false, current([this, cover = std::move(*result.cover)](AlbumLook look) {
        if (look.cover != CoverState::Missing) return end();
        if (!look.album.oneAlbum) return end(look.album.why);
        const AlbumFacts& now = look.album.album;
        if (now.artist != job_->album.artist || now.album != job_->album.album || now.tracks.size() != job_->album.tracks.size()) return end();   // the next track begins afresh
        save(cover);
    }));
}

void AutoCovers::save(FoundCover cover) {
    ++step_;
    const auto skip = skipFolders();
    if (!skip || !p_.covers->usable() || leftAlone()) return end();
    writing_ = true;
    writes_ = {};
    TrackInfo track = job_->track;                                 // as the list shows it
    track.albumArtist = job_->album.various ? "Various Artists" : job_->album.artist;
    track.album = job_->album.album;
    post([p = p_, off = writes_, track, cover, skip = *skip, host = job_->folder, name = storedCoverName(*p_.settings), style = style_,
          answer = current([this, cover](const Written& result) { written(cover, result); })](WriteGate::Turn& turn) {
        Written result;
        const std::string& folder = *track.folder;
        const Result<FileInfo> song = p.files->stat(*track.file);
        if (song) result.volume = song.value().volume;
        result.refused = song && !off.cancelled() ? refusesCovers(*p.files, *p.writer, host, folder, skip, style) : FolderRefusal{"The folder can't be read", true};
        if (!result.refused) {
            if (!turn.begin()) return;
            result.report = saveCover(*p.files, {}, {.folder = folder, .type = RemoteType::Front, .picture = cover.picture, .name = name, .replace = {}}, style);
            // If the list can't be written, the log is no longer usable(), and nothing more is saved
            if (result.report->end == SaveEnd::Saved) (void)p.covers->add(savedCoverOf(track, cover.artwork, cover.picture, *result.report, SavedBy::Automatic, p.clock->wall(), style));
        }
        p.executor->postMain([answer, result = std::move(result)] { answer(result); });
    });
}

void AutoCovers::written(const FoundCover& cover, const Written& result) {
    ++step_;
    if (!result.report) return end(result.refused->unreachable ? std::nullopt : std::optional(result.refused->why));
    const SaveReport& report = *result.report;
    const std::string name(path::fileName(report.path, style_));
    // The log is the system's, so it gets names and no paths.
    if (report.end == SaveEnd::Exists) return end();
    if (report.end != SaveEnd::Saved) {
        p_.log->line("Failed to save " + name + " automatically: " + report.message);
        ++errors_[result.volume];
        return end("Not saved: " + report.message);
    }
    errors_.erase(result.volume);
    p_.log->line("Saved " + name + " automatically, from " + cover.artwork.sourceName);
    p_.host->look(job_->track, true, current([this, report, name](AlbumLook look) {
        if (look.cover == CoverState::Missing) rest("They rest until foobar2000 starts again: it doesn't show " + name + ", which was saved last");
        p_.art->artSaved(job_->track, {{ArtworkType::Front, report.path}}, [](std::vector<ShownInstead>) {});
        end();
    }));
}

// What the user sees

std::string AutoCovers::line(const std::string& hostFolder) const {
    if (const auto saved = p_.covers->latestIn(hostFolder)) return savedLine(*saved);
    const auto found = lines_.find(hostFolder);
    return found == lines_.end() ? "" : found->second;
}

std::string AutoCovers::state() const {
    if (!on()) return "Nothing is saved automatically";
    if (!resting_.empty()) return resting_;
    if (!storedSkipFolders(*p_.settings)) return kListUnreadable;
    if (!p_.covers->usable()) return kLogUnusable;
    for (const SavedCover& c : p_.covers->saved()) if (c.by == SavedBy::Automatic) return "Last: " + c.album + ", from " + c.source + ", " + p_.calendar->displayDate(c.when);
    return "Nothing saved yet";
}

JL_COMPONENT_END
