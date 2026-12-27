#include "album_art/AutoCovers.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr const char* kNoMatch = "No certain match. Try Find Cover...";
constexpr const char* kUnanswered = "Not every source answered. It will be tried again";
constexpr const char* kUnansweredOnce = "Not every source answered";
constexpr const char* kUnreadable = "The folder can't be read";
constexpr const char* kChanged = "The settings were changed meanwhile";
constexpr const char* kLeftAlone = "Automatic covers leave this folder alone";
constexpr const char* kListUnreadable = "the list of folders to leave alone can't be read. Please add them again";
constexpr const char* kLogUnusable = "the list of saved covers can't be read or written, so nothing could be undone";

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
    const FolderRefusal unreachable{kUnreadable, true};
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
    if (!writer.writable(folder)) return FolderRefusal{.why = "The folder can't be written to", .readOnly = true};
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
    mode_ = over_ ? AutoMode::Off : storedAutoMode(*p_.settings);
    wait();
}

void AutoCovers::settingsChanged() {
    if (writing_ && storedSkipFolders(*p_.settings) != writesSkip_) writes_.cancel();
    const AutoMode now = over_ ? AutoMode::Off : storedAutoMode(*p_.settings);
    if (std::exchange(mode_, now) != now) {
        stopPlaying();
        wait();
    }
    p_.covers->changed().notify();
}

void AutoCovers::quit() {
    over_ = true;
    selected_.reset();
    stopPlaying();
    dropJob();
    ++step_;
}

void AutoCovers::stopPlaying() {
    timer_.reset();
    next_.reset();
    if (job_ && !job_->selected) dropJob();
    next();
}

void AutoCovers::dropJob() {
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
        if (!on() || !playing_ || !resting_.empty()) return;
        next_ = playing_;
        next();
    });
}

// What was selected

bool AutoCovers::lookFor(std::vector<TrackInfo> albums, Ended ended) {
    if (selected_ || over_) return false;
    selected_ = Selected{.waiting = {std::make_move_iterator(albums.begin()), std::make_move_iterator(albums.end())}, .report = {.all = albums.size()}, .ended = std::move(ended)};
    if (!resting_.empty()) giveUpSelected("Nothing is saved until foobar2000 starts again: " + resting_);
    next();
    p_.covers->changed().notify();
    return true;
}

void AutoCovers::stopSelected() {
    if (!selected_) return;
    giveUpSelected("Stopped");
    if (job_ && job_->selected) dropJob();
    next();
    p_.covers->changed().notify();
}

void AutoCovers::giveUpSelected(const std::string& why) {
    if (!selected_) return;
    selected_->waiting.clear();
    if (selected_->report.ended.empty()) selected_->report.ended = why;
}

// One album

void AutoCovers::next() {
    if (selected_ && selected_->waiting.empty() && !(job_ && job_->selected)) {
        p_.executor->postMain([weak = weak_from_this(), report = std::move(selected_->report), ended = std::move(selected_->ended)] {
            if (const auto self = weak.lock(); self && !self->over_) ended(report);
        });
        selected_.reset();
    }
    if (job_) return;
    if (!on()) next_.reset();
    if (next_) return start(*std::exchange(next_, std::nullopt), false);
    if (!selected_) return;
    TrackInfo track = std::move(selected_->waiting.front());
    selected_->waiting.pop_front();
    start(std::move(track), true);
}

void AutoCovers::start(TrackInfo track, bool selected) {
    ++step_;
    const std::string folder = siblingOf(track.location, "", style_);
    job_ = Job{.track = std::move(track), .selected = selected, .folder = folder, .key = {}, .album = {}};
    // Until the file has been read nobody knows what is to be left alone.
    post([covers = p_.covers, executor = p_.executor, read = current([this] {
        if (p_.covers->usable()) check();
        else endAll(std::string("Nothing is saved: ") + kLogUnusable);
    })](WriteGate::Turn& turn) {
        if (!turn.begin()) return;
        (void)covers->load();
        executor->postMain(read);
    });
}

void AutoCovers::end(End how, const std::string& why, bool keep) {
    ++step_;
    if (keep) lines_[job_->folder] = {why, p_.clock->wall()};
    else lines_.erase(job_->folder);
    // What was cut off isn't counted, but a cover that was saved is.
    if (job_->selected && (how == End::Saved || selected_->report.ended.empty())) {
        SelectedReport& r = selected_->report;
        ++r.done;
        switch (how) {
            case End::Saved: ++r.saved; break;
            case End::Had: ++r.had; break;
            case End::Unsure: r.unsure.push_back(std::move(job_->track)); break;
            case End::Other: ++r.others[why]; break;
        }
    }
    job_.reset();
    writing_ = false;
    next();
    p_.covers->changed().notify();
}

void AutoCovers::endAll(const std::string& why, bool keep) {
    if (job_->selected) giveUpSelected(why);
    end(End::Other, why, keep);
}

void AutoCovers::rest(std::string why) {
    p_.log->line("Automatic covers rest until foobar2000 starts again: " + why);
    resting_ = std::move(why);
    next_.reset();
    giveUpSelected("Nothing more is saved until foobar2000 starts again: " + resting_);
}

// An Undo knows the album as the track named it or as the folder did, and the two differ if the tracks name the discs of one folder.
bool AutoCovers::leftAlone() const { return p_.covers->isLeftAlone(job_->key) || p_.covers->isLeftAlone(shownKey()); }

std::optional<std::vector<SkipFolder>> AutoCovers::skipFolders() {
    const auto stored = storedSkipFolders(*p_.settings);
    if (!stored) return std::nullopt;
    std::vector<SkipFolder> skip;
    for (const std::string& folder : *stored) skip.push_back({folder, p_.host->nativeFolder(folder)});
    return skip;
}

bool AutoCovers::hasOrHides(const AlbumLook& look) {
    if (look.cover == CoverState::Missing) return false;
    if (look.cover == CoverState::Unreachable) end(End::Other, kUnreadable);
    else {
        if (look.cover == CoverState::Has) forgetShown();
        end(End::Had);
    }
    return true;
}

// First what costs least.
void AutoCovers::check() {
    ++step_;
    const auto skip = skipFolders();
    if (!skip) return endAll(std::string("Nothing is saved: ") + kListUnreadable);
    p_.host->look(job_->track, true, current([this, skip = *skip](AlbumLook look) {
        if (hasOrHides(look)) return;
        const auto answer = current([this](std::uint64_t volume, std::optional<FolderRefusal> refused) {
            const auto errors = errors_.find(volume);
            const bool resting = errors != errors_.end() && errors->second >= kMostErrors;
            if (refused && (job_->selected || !refused->readOnly)) return end(End::Other, refused->why, !refused->unreachable);
            if (resting && job_->selected) return end(End::Other, "Saving to this drive has failed several times. Nothing more is saved there until foobar2000 starts again", true);
            job_->unwritable = refused || resting;
            if (onlyShows()) {
                const auto shown = p_.shown->find(shownKey());
                if (shown && std::min(shown->pixels.w, shown->pixels.h) >= storedSmallest(*p_.settings)) return end(End::Other);
            }
            this->look();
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
        if (hasOrHides(look)) return;
        if (!look.album.oneAlbum) return end(End::Other, look.album.why, true);
        job_->album = std::move(look.album.album);
        job_->key = albumKey(job_->folder, job_->album.album);
        search();
    }));
}

void AutoCovers::search() {
    ++step_;
    if (leftAlone()) return end(End::Other, "A cover was undone here. Try Find Cover...", true);
    const std::set<std::string> sources = p_.sources();
    const int smallest = storedSmallest(*p_.settings);
    if (sources.empty()) return endAll("No source to ask. See Automatic Covers...", true);
    if (!job_->selected) {
        if (p_.covers->wasTried(job_->key, sources, smallest, p_.clock->wall())) return end(End::Unsure, kNoMatch, true);
        if (const auto last = unanswered_.find(job_->key); last != unanswered_.end() && p_.clock->awake() - last->second < kAskAgain) return end(End::Other, kUnanswered, true);
    }
    if (!p_.online()) return endAll("There is no network");
    p_.finder->find(job_->album, smallest, current([this, sources, smallest](FinderResult result) {
        if (result.cover && result.cover->artwork.match.level <= MatchLevel::Proved) return found(std::move(result));
        if (!result.everySourceAnswered) {
            unanswered_[job_->key] = p_.clock->awake();
            return end(End::Other, job_->selected ? kUnansweredOnce : kUnanswered, true);
        }
        post([covers = p_.covers, log = p_.log, key = job_->key, tried = Tried{p_.clock->wall(), sources, smallest}](WriteGate::Turn& turn) {
            if (!turn.begin()) return;
            if (const Status noted = covers->noteTried(key, tried); !noted) log->line("The list of saved covers can't be written: " + noted.error().message);
        });
        end(End::Unsure, kNoMatch, true);
    }));
}

// The search took a while: all is looked at again.
void AutoCovers::found(FinderResult result) {
    ++step_;
    p_.host->look(job_->track, false, current([this, cover = std::move(*result.cover)](AlbumLook look) {
        if (hasOrHides(look)) return;
        if (!look.album.oneAlbum) return end(End::Other, look.album.why, true);
        const AlbumFacts& now = look.album.album;
        if (now.artist != job_->album.artist || now.album != job_->album.album || now.tracks.size() != job_->album.tracks.size()) return end(End::Other, "The folder has changed meanwhile");   // the next track begins afresh
        save(cover);
    }));
}

void AutoCovers::save(FoundCover cover) {
    ++step_;
    const auto skip = skipFolders();
    if (!skip || !p_.covers->usable() || leftAlone()) return end(End::Other, "It was to be left alone meanwhile");
    writesSkip_ = storedSkipFolders(*p_.settings);
    if (onlyShows()) return show(std::move(cover));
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
        if (!song) result.refused = FolderRefusal{kUnreadable, true};
        else if (!off.cancelled()) result.refused = refusesCovers(*p.files, *p.writer, host, folder, skip, style);
        if (off.cancelled()) result.refused = FolderRefusal{kChanged, true};   // looking at the folder takes a while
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
    const bool mayShow = !job_->selected && on() && !writes_.cancelled();
    if (!result.report) return result.refused->readOnly && mayShow ? show(cover) : end(End::Other, result.refused->why, !result.refused->unreachable);
    const SaveReport& report = *result.report;
    const std::string name(path::fileName(report.path, style_));
    // The log is the system's, so it gets names and no paths.
    if (report.end == SaveEnd::Exists) return end(End::Had);
    if (report.end != SaveEnd::Saved) {
        p_.log->line("Failed to save " + name + " automatically: " + report.message);
        ++errors_[result.volume];
        return mayShow ? show(cover, report.message) : end(End::Other, "Not saved: " + report.message, true);
    }
    errors_.erase(result.volume);
    p_.log->line("Saved " + name + " automatically, from " + cover.artwork.sourceName);
    p_.host->look(job_->track, true, current([this, report, name](AlbumLook look) {
        forgetShown();
        if (look.cover == CoverState::Missing) rest("it doesn't show " + name + ", which was saved last");
        p_.art->artSaved(job_->track, {{ArtworkType::Front, report.path}}, [](std::vector<ShownInstead>) {});
        end(End::Saved);
    }));
}

void AutoCovers::show(FoundCover cover, const std::string& notSaved) {
    ++step_;
    writing_ = true;
    writes_ = {};
    ShownCover shown{.location = job_->track.location, .subsong = job_->track.subsong, .key = shownKey(), .album = job_->album.album, .source = cover.artwork.sourceName, .when = p_.clock->wall()};
    post([cache = p_.shown, executor = p_.executor, off = writes_, shown, picture = std::move(cover.picture), answer = current([this, shown, notSaved](bool kept) {
        ++step_;
        if (!kept) return end(End::Other, notSaved.empty() ? "" : "Not saved: " + notSaved, !notSaved.empty());
        p_.log->line("Shows a cover without saving it, from " + shown.source);
        if (const auto now = p_.shown->find(shown.key)) p_.art->artSaved(job_->track, {{ArtworkType::Front, p_.shown->pathOf(*now)}}, [](std::vector<ShownInstead>) {});
        end(End::Other, notSaved.empty() ? "" : "Not saved, only shown: " + notSaved, !notSaved.empty());
    })](WriteGate::Turn& turn) {
        if (!turn.begin()) return;
        const bool kept = !off.cancelled() && cache->add(shown, picture);
        executor->postMain([answer, kept] { answer(kept); });
    });
}

void AutoCovers::forgetShown() {
    if (!p_.shown->latestIn(job_->folder)) return;
    post([cache = p_.shown, folder = job_->folder](WriteGate::Turn& turn) { if (turn.begin()) cache->removeIn(folder); });
}

// What the user sees

std::string AutoCovers::line(const std::string& hostFolder) const {
    // A saved one may have been deleted since: what was found out later counts.
    const auto saved = p_.covers->latestIn(hostFolder, RemoteType::Front);
    const auto isLater = [&](WallTime when) { return !saved || when > saved->when; };
    const auto found = lines_.find(hostFolder);
    if (found != lines_.end() && isLater(found->second.when)) return found->second.why;
    const auto shown = on() ? p_.shown->latestIn(hostFolder) : std::nullopt;
    if (shown && isLater(shown->when) && !isLeftAlone(*shown, *p_.covers)) return shownLine(*shown);
    return saved ? savedLine(*saved) : "";
}

std::string AutoCovers::selected() const {
    if (!selected_) return "";
    const SelectedReport& r = selected_->report;
    return std::to_string(r.done) + " of " + std::to_string(r.all) + ", " + std::to_string(r.saved) + " saved";
}

std::string AutoCovers::state() const {
    if (!on()) return "Nothing is saved automatically";
    if (!resting_.empty()) return "They rest until foobar2000 starts again: " + resting_;
    if (!storedSkipFolders(*p_.settings)) return std::string("They rest: ") + kListUnreadable;
    if (!p_.covers->usable()) return std::string("They rest: ") + kLogUnusable;
    const std::vector<SavedCover> all = p_.covers->saved();
    const auto saved = std::ranges::find(all, SavedBy::Automatic, &SavedCover::by);
    const std::vector<ShownCover> shown = p_.shown->all();
    if (!shown.empty() && (saved == all.end() || shown.back().when > saved->when)) {
        const ShownCover& c = shown.back();
        return "Last: " + c.album + ", from " + c.source + ", not saved, " + p_.calendar->displayDate(c.when);
    }
    if (saved != all.end()) return "Last: " + saved->album + ", from " + saved->source + ", " + p_.calendar->displayDate(saved->when);
    return storedAutoMode(*p_.settings) == AutoMode::Show ? "Nothing shown yet" : "Nothing saved yet";
}

JL_COMPONENT_END
