//
//  LinkEngine.cpp
//  foo_plorg
//
//  One job runs at a time: a run reads all links' remote playlists in the
//  background, comes back, checks that the foobar2000 playlists are still what
//  was compared, decides about each link, changes foobar2000's playlists, and
//  then has the remote written once for all links.
//

#include "plorg/LinkEngine.h"

#include "common/PlaylistKinds.h"
#include "common/Text.h"
#include "plorg/LinkStore.h"
#include "plorg/PathCodec.h"
#include "plorg/PlorgSettings.h"
#include "plorg/TraktorSync.h"

#include <algorithm>
#include <exception>
#include <unordered_map>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

using StringList = std::vector<std::string>;

constexpr const char *kStateOk = "ok", *kStateCreate = "createPending";
constexpr Millis kEditDelay(30000), kSaveDelay(1000);

constexpr const char *kLibraryLoading = "The Media Library is still loading.";
constexpr const char *kPlaylistGone = "The foobar2000 playlist is gone.";
constexpr const char *kLinkGone = "The link is gone.";
constexpr const char *kSkipped = "Skipped until one of the playlists changes.";
constexpr const char *kTrackNotFound = "One of the tracks can't be found here.";
constexpr const char *kMoved = "A track seems to have moved to a place plorg doesn't know. Check the Traktor folders in the preferences.";

const LinkLines &noLines() {
    static const LinkLines none = std::make_shared<const std::vector<LinkLine>>();
    return none;
}

std::set<std::string> keysOf(const std::map<std::string, std::string> &map) {
    std::set<std::string> out;
    for (const auto &item : map) out.insert(item.first);
    return out;
}

int64_t secondsNow(const Clock &clock) {
    return static_cast<int64_t>(unixSeconds(clock.wall()));
}

StringList nativesOfTracks(const HubTracks &tracks) {
    StringList out;
    out.reserve(tracks.count());
    for (size_t i = 0; i < tracks.count(); i++) {
        const TrackPlace place = tracks.place(i);
        out.push_back(hubNative(place.location, place.subsong));
    }
    return out;
}

LinkLines waitingOf(const LinkReview &review, const LinkPlan &plan) {
    LinkPlan waiting;
    waiting.waitingHub = plan.waitingHub;
    waiting.waitingRemote = plan.waitingRemote;
    return review.lines(waiting);
}

std::string firstSyncFor(LinkStart start) {
    switch (start) {
        case LinkStart::Remote: return "remote";
        case LinkStart::Foobar: return "hub";
        case LinkStart::Both: break;
    }
    return "merge";
}

void setRemote(LinkRecord &link, const std::string &name, const StringList &folder) {
    std::string path;
    for (const std::string &part : folder) path += part + " / ";
    link.remoteName = name;
    link.remotePath = path + name;
    link.createFolderPath = folder;
}

void setRemote(LinkRecord &link, const RemoteNode &playlist) {
    link.state = kStateOk;
    link.remoteId = playlist.remoteId;
    setRemote(link, playlist.name, playlist.path);
}

} // namespace

LinkEngine::Status::Status() : waitingLines(noLines()) {}

LinkEngine::LinkEngine(Services services) : services_(std::move(services)) {
    storeLane_ = services_.executor->makeLane("com.foobar2000.plorg.links", Priority::Default);
}

// --- Start and stop ---------------------------------------------------------------

void LinkEngine::start(std::string storePath, std::string profile) {
    if (started_) return;
    started_ = true;
    storePath_ = std::move(storePath);
    profile_ = std::move(profile);
    settingsChanged();
}

void LinkEngine::stop() {
    if (!started_ || stopped_) return;
    stopped_ = true;
    services_.hub->quit();
    editTimer_.reset();
    switchOff();
    storeLane_->runAndWait([] {});
}

void LinkEngine::settingsChanged() {
    if (!started_ || stopped_) return;
    const bool on = services_.settings->getBool(settings::kTraktorEnabled, settings::kDefaultTraktorEnabled);
    if (on && !active_) {
        switchOn();
    } else if (!on && active_) {
        switchOff();
    } else if (active_) {
        remote_->settingsChanged();
        if (!store_.links.empty()) requestRun(true, Suggest::No);
    }
    if (!on) {
        problem_.reset();
        writeKinds();
    }
    changed.notify();
}

void LinkEngine::switchOn() {
    problem_.reset();
    if (!services_.ids->available()) {
        problem_ = "This version of foobar2000 is too old for linked playlists.";
        writeKinds();
        return;
    }
    // What was saved when links were switched off must be there first.
    storeLane_->runAndWait([] {});
    std::string err;
    switch (loadLinks(*services_.files, storePath_, profile_, store_, err)) {
        case LinkLoad::Ok:
        case LinkLoad::Empty:
            break;
        case LinkLoad::OtherProfile:
            problem_ = "Links are off: plorg_links.json belongs to another foobar2000 profile.";
            writeKinds();
            return;
        case LinkLoad::Damaged:
            problem_ = "Links are off: " + err + ".";
            services_.log->line("Playlist links are off: " + err);
            writeKinds();
            return;
    }
    active_ = true;
    activation_.renew();

    const bool crashed = store_.sessionRunning;
    for (LinkRecord &link : store_.links) {
        const std::optional<size_t> playlist = playlistOf(link.hubGuid);
        if (!playlist) continue;
        link.hubName = services_.playlists->name(*playlist);
        if (!crashed) continue;
        distrustHub(link, nativesOf(*playlist));
        untrusted_.insert(link.linkId);
    }
    remote_ = services_.makeRemote();
    remote_->start({.closed = [this](int64_t openedAt) { remoteClosed(openedAt); },
                    .canPlaceMore = [this] { if (someLinkRetries()) requestRun(false, Suggest::No); },
                    .changed = [this] { changed.notify(); }});
    linksChanged();
    if (store_.links.empty()) return;
    save();
    requestRun(false, Suggest::No);
}

void LinkEngine::switchOff() {
    if (!active_) return;
    active_ = false;
    activation_.renew();
    remote_->stop();
    remote_.reset();
    if (store_.sessionRunning) {
        store_.sessionRunning = false;
        writeStore();
    }
    store_ = LinkStoreData();
    status_.clear();
    untrusted_.clear();
    inFlight_.clear();
    reviews_.clear();
    jobs_.clear();
    busy_ = false;
    runQueued_ = false;
    runForced_ = false;
    runSuggest_ = Suggest::No;
    linked_.clear();
    // The linked marks stay: stop() comes here at quit, and the next launch
    // should show linked playlists from the first draw. settingsChanged()
    // clears them when the user turns links off.
}

// --- Storing ------------------------------------------------------------------------

void LinkEngine::save() {
    store_.sessionRunning = !store_.links.empty();
    writeStore();
}

void LinkEngine::saveSoon() {
    if (saveTimer_) return;
    saveTimer_ = services_.executor->after(kSaveDelay, [this] {
        saveTimer_.reset();
        if (active_) save();
    });
}

void LinkEngine::writeStore() {
    storeLane_->post([files = services_.files, disk = services_.disk, log = services_.log, path = storePath_, profile = profile_,
                      data = std::make_shared<const LinkStoreData>(store_), stored = stored_] {
        std::string err;
        const bool ok = saveLinks(*files, *disk, path, profile, *data, err);
        stored->store(ok);
        if (!ok) log->line("Can't save the playlist links: " + err);
    });
}

// The set of links changed.
void LinkEngine::linksChanged() {
    linked_.clear();
    for (const LinkRecord &link : store_.links) {
        const std::optional<Uuid> id = Uuid::parse(link.hubGuid);
        if (id && *id != Uuid{}) linked_.insert(*id);
    }
    writeKinds();
    changed.notify();
}

// The "linked" marks that SimPlaylist reads to show linked playlists in their
// own style. plorg is the family's only writer. Written only when the text
// changes.
void LinkEngine::writeKinds() {
    std::vector<kinds::Mark> marks;
    for (const LinkRecord &link : store_.links) {
        const std::optional<Uuid> id = Uuid::parse(link.hubGuid);
        if (id && *id != Uuid{}) marks.push_back({id->text(true), "linked:" + link.kind});
    }
    // The key holds other components' marks too, which writing after a failed
    // read would delete. Such a read gives the fallback: one that is never stored.
    const std::string unread("\0", 1);
    std::string now = services_.settings->getString(kinds::kKindsKey, unread);
    if (now == unread) {
        if (services_.settings->presence(kinds::kKindsKey) != SettingsStore::Presence::Absent) {
            services_.log->line(kMarksNotWritten);
            return;
        }
        now.clear();
    }
    const std::string next = kinds::replaceFamily(now, kinds::kLinkedFamily, marks);
    if (next != now) services_.settings->setString(kinds::kKindsKey, next);
}

LinkRecord *LinkEngine::record(const std::string &linkId) {
    for (LinkRecord &link : store_.links) {
        if (link.linkId == linkId) return &link;
    }
    return nullptr;
}

// --- Jobs -----------------------------------------------------------------------------

// One after the other. A job ends with jobDone().
void LinkEngine::enqueue(Task job) {
    jobs_.push_back(std::move(job));
    nextJob();
}

void LinkEngine::nextJob() {
    if (busy_ || jobs_.empty()) return;
    busy_ = true;
    const Task job = std::move(jobs_.front());
    jobs_.pop_front();
    job();
}

void LinkEngine::jobDone() {
    busy_ = false;
    services_.executor->postMain(activation_.guard([this] { nextJob(); }));
}

// Soon; asking again before it starts makes no second one.
void LinkEngine::requestRun(bool force, Suggest suggest) {
    if (!active_ || store_.links.empty()) return;
    runForced_ = runForced_ || force;
    runSuggest_ = std::max(runSuggest_, suggest);
    // Not while the Media Library loads, its tracks would look missing: see
    // libraryLoaded().
    if (runQueued_ || !services_.hub->libraryReady()) return;
    runQueued_ = true;
    enqueue([this] {
        const bool forced = std::exchange(runForced_, false);
        const Suggest how = std::exchange(runSuggest_, Suggest::No);
        runQueued_ = false;
        run({}, forced, how, [](const Results &) {});
    });
}

// The library is needed for what it knows about tracks.
LinkReadJobPtr LinkEngine::newReadJob() {
    const auto job = std::make_shared<LinkReadJob>();
    job->library = services_.hub->library();
    job->libraryGeneration = libraryGeneration_;
    return job;
}

// --- Noticing changes --------------------------------------------------------------------

std::optional<Uuid> LinkEngine::linkedAt(size_t playlist) {
    if (linked_.empty()) return std::nullopt;
    const std::optional<Uuid> id = services_.ids->at(playlist);
    return id && linked_.count(*id) > 0 ? id : std::nullopt;
}

std::optional<size_t> LinkEngine::playlistOf(const std::string &id) {
    const std::optional<Uuid> uuid = Uuid::parse(id);
    return uuid && *uuid != Uuid{} ? services_.ids->find(*uuid) : std::nullopt;
}

std::vector<std::string> LinkEngine::nativesOf(size_t playlist) {
    return nativesOfTracks(*services_.hub->tracks(playlist));
}

void LinkEngine::playlistEdited(size_t playlist) {
    if (const std::optional<Uuid> id = linkedAt(playlist)) edited(*id);
}

void LinkEngine::edited(const Uuid &playlist) {
    bool any = false, news = false;
    for (const LinkRecord &link : store_.links) {
        if (link.linkId == editing_ || Uuid::parse(link.hubGuid) != playlist) continue;
        any = true;
        Status &status = status_[link.linkId];
        status.edited = true;
        if (status.state != LinkState::InSync) continue;
        wait(status, "", true);
        news = true;
    }
    if (any) runAfterEdits();
    if (news) services_.executor->postMain(alive_.guard([this] { changed.notify(); }));
}

// When no linked playlist was edited for a while.
void LinkEngine::runAfterEdits() {
    lastEdit_ = services_.clock->awake();
    if (!editTimer_ && !stopped_) waitForEdits(kEditDelay);
}

void LinkEngine::waitForEdits(MonoTime delay) {
    editTimer_ = services_.executor->after(std::chrono::duration_cast<Millis>(delay), [this] {
        const MonoTime left = lastEdit_ + kEditDelay - services_.clock->awake();
        if (left > Millis(100)) return waitForEdits(left);
        editTimer_.reset();
        // While the remote can't be written there is no hurry: it is compared
        // when that changes.
        if (active_ && !remote_->whyNotWritable()) requestRun(false, Suggest::No);
        changed.notify();
    });
}

void LinkEngine::itemsReplaced(size_t playlist, const Replacements &replaced) {
    const std::optional<Uuid> id = linkedAt(playlist);
    if (!id) return;
    for (LinkRecord &link : store_.links) {
        if (Uuid::parse(link.hubGuid) != id) continue;
        replaceHubItems(link, replaced);
        const auto writing = inFlight_.find(link.linkId);
        if (writing != inFlight_.end()) replaceItems(writing->second.hub, replaced);
    }
    edited(*id);
    saveSoon();
}

void LinkEngine::playlistRenamed(size_t playlist, const std::string &name) {
    const std::optional<Uuid> id = linkedAt(playlist);
    if (!id || !text::isValidUtf8(name)) return;
    for (LinkRecord &link : store_.links) {
        if (Uuid::parse(link.hubGuid) == id) link.hubName = name;
    }
    saveSoon();
    services_.executor->postMain(alive_.guard([this] { changed.notify(); }));
}

void LinkEngine::playlistsRemoved() {
    if (linked_.empty()) return;
    services_.executor->postMain(alive_.guard([this] { lookForPlaylists(); }));
}

void LinkEngine::lookForPlaylists() {
    if (!active_) return;
    for (const LinkRecord &link : store_.links) {
        if (!playlistOf(link.hubGuid)) markPlaylistGone(link);
    }
    changed.notify();
}

void LinkEngine::libraryLoaded() {
    services_.executor->postMain(alive_.guard([this] {
        libraryGeneration_++;
        requestRun(false, Suggest::No);
    }));
}

void LinkEngine::libraryChanged() {
    libraryGeneration_++;
    if (!linked_.empty() && someLinkRetries()) runAfterEdits();
}

bool LinkEngine::someLinkRetries() const {
    return std::any_of(status_.begin(), status_.end(), [](const auto &status) { return status.second.retry; });
}

void LinkEngine::remoteClosed(int64_t openedAt) {
    for (LinkRecord &link : store_.links) {
        if (link.kind != remote_->kind()) continue;
        if (link.preWriteValid && link.preWriteTime >= openedAt) link.preWriteDoubtful = true;
    }
    requestRun(false, Suggest::IfWanted);
}

// --- State of a link ------------------------------------------------------------------------

void LinkEngine::wait(Status &status, std::string sentence, bool forRemote) {
    status.state = LinkState::Waiting;
    status.forRemote = forRemote;
    status.sentence = std::move(sentence);
}

void LinkEngine::setState(const LinkRecord &link, LinkState state, std::string sentence) {
    Status &status = status_[link.linkId];
    status.state = state;
    status.sentence = std::move(sentence);
    status.forRemote = false;
    if (state != LinkState::Suggested) reviews_.erase(link.linkId);
}

void LinkEngine::markPlaylistGone(const LinkRecord &link) {
    setState(link, LinkState::Broken, kPlaylistGone);
}

// Both sides are as they should be.
void LinkEngine::markInSync(const LinkRecord &link, const LinkLines &waitingLines) {
    Status &status = status_[link.linkId];
    const LinkLines lines = waitingLines;
    const size_t waiting = lines->size();
    status.waitingLines = lines;
    status.retry = waiting > 0;
    if (status.edited) {  // again already
        reviews_.erase(link.linkId);
        wait(status, "", true);
        return;
    }
    std::string sentence = "In sync.";
    if (waiting > 0) sentence = "In sync, except for " + text::counted(static_cast<int64_t>(waiting), "track", "tracks") + ".";
    setState(link, LinkState::InSync, std::move(sentence));
}

// --- A run -----------------------------------------------------------------------------------

// Compares all links and does what can be done. choices: what the user decided
// in the review; the results are only about those.
void LinkEngine::run(std::vector<LinkChoice> choices, bool force, Suggest suggest, Finish finish) {
    const auto results = std::make_shared<Results>();
    if (!services_.hub->libraryReady()) {
        for (const LinkChoice &choice : choices) results->push_back({choice.review->linkId, LinkOutcome::Failed, kLibraryLoading});
        finish(*results);
        jobDone();
        return;
    }

    std::set<std::string> chosen;
    for (const LinkChoice &choice : choices) {
        const std::string &linkId = choice.review->linkId;
        chosen.insert(linkId);
        if (!record(linkId)) results->push_back({linkId, LinkOutcome::Failed, kLinkGone});
    }

    const LinkReadJobPtr job = newReadJob();
    job->force = force || !choices.empty();
    for (const LinkRecord &link : store_.links) {
        if (link.kind != remote_->kind()) continue;
        const std::optional<size_t> playlist = playlistOf(link.hubGuid);
        const WhyNot why = playlist ? whyNotUsable(*playlist) : kPlaylistGone;
        if (why) {
            setState(link, playlist ? LinkState::Waiting : LinkState::Broken, *why);
            if (chosen.count(link.linkId)) results->push_back({link.linkId, LinkOutcome::Failed, *why});
            continue;
        }
        LinkReadRequest request;
        request.link = link;
        request.tracks = services_.hub->tracks(*playlist);
        request.hub = nativesOfTracks(*request.tracks);
        job->requests.push_back(std::move(request));
        status_[link.linkId].edited = false;
    }
    if (job->requests.empty()) {
        changed.notify();
        finish(*results);
        jobDone();
        return;
    }

    remote_->read(job, activation_.guard([this, job, choices = std::move(choices), suggest, results, finish = std::move(finish)](const LinkReadResultPtr &read) {
        finishRun(*job, read, choices, suggest, results, finish);
    }));
}

void LinkEngine::finishRun(const LinkReadJob &job, const LinkReadResultPtr &read, const std::vector<LinkChoice> &choices, Suggest suggest,
                           std::shared_ptr<Results> results, Finish finish) {
    std::map<std::string, const LinkChoice *> choiceOf;
    for (const LinkChoice &choice : choices) choiceOf[choice.review->linkId] = &choice;
    std::set<std::string> reviewedBefore;
    for (const auto &review : reviews_) reviewedBefore.insert(review.first);

    std::vector<LinkWrite> writes;
    StringList chosenWrites;
    for (const LinkReadRequest &request : job.requests) {
        LinkRecord *link = record(request.link.linkId);
        const auto chosen = choiceOf.find(request.link.linkId);
        const LinkChoice *choice = chosen == choiceOf.end() ? nullptr : chosen->second;
        if (!link) {
            if (choice) results->push_back({request.link.linkId, LinkOutcome::Failed, kLinkGone});
            continue;
        }
        std::string message;
        const size_t before = writes.size();
        const LinkOutcome outcome = handle(*link, request, read->links[link->linkId], choice, writes, message);
        if (!choice) continue;
        if (writes.size() > before) chosenWrites.push_back(link->linkId);
        else results->push_back({link->linkId, outcome, message});
    }

    const auto end = [this, reviewedBefore = std::move(reviewedBefore), suggest, results, finish = std::move(finish)] {
        save();
        changed.notify();
        const bool news = std::any_of(reviews_.begin(), reviews_.end(), [&](const auto &review) { return !reviewedBefore.count(review.first); });
        const bool wanted = suggest == Suggest::Yes ||
            (suggest == Suggest::IfWanted && services_.settings->getBool(settings::kTraktorSuggest, settings::kDefaultTraktorSuggest));
        finish(*results);
        jobDone();
        if (news && wanted) reviewSuggested.notify();
    };
    if (writes.empty()) {
        read->session.reset();
        end();
        return;
    }

    const int64_t now = secondsNow(*services_.clock);
    for (const LinkWrite &write : writes) rememberWrite(*record(write.linkId), read->links[write.linkId].remoteNatives, now);
    save();
    changed.notify();

    remote_->write(std::move(writes), std::move(read->session),
        [lane = storeLane_, stored = stored_] {
            // Should foobar2000 crash now, the links must know about this write.
            lane->runAndWait([] {});
            return stored->load();
        },
        activation_.guard([this, read, chosenWrites, results, end](const LinkWriteResultPtr &written) {
            finishWrite(*written, *read);
            for (const std::string &linkId : chosenWrites) {
                const std::string &problem = written->links[linkId].problem;
                results->push_back({linkId, problem.empty() ? LinkOutcome::Done : LinkOutcome::Later, problem});
            }
            end();
        }));
}

LinkPlanInput LinkEngine::inputFor(const LinkRecord &link, const LinkRead &read) {
    LinkPlanInput input;
    input.hub = read.hubIds;
    input.remote = read.remoteIds;
    input.baseHub = idsOf(link.baseHub);
    input.baseRemote = idsOf(link.baseRemote);
    input.firstSync = !link.firstSync.empty();
    input.notInRemote = keysOf(read.notInRemote);
    input.notInHub = keysOf(read.notInHub);
    input.remoteDuplicates = remote_->allowsDuplicates();
    return input;
}

// Decides about one link, and changes its foobar2000 playlist if that was
// chosen. What its remote playlist shall hold goes into writes.
LinkOutcome LinkEngine::handle(LinkRecord &link, const LinkReadRequest &request, const LinkRead &read, const LinkChoice *choice,
                               std::vector<LinkWrite> &writes, std::string &message) {
    Status &status = status_[link.linkId];
    switch (read.state) {
        case LinkRead::State::Unchanged:
            markInSync(link, noLines());
            return LinkOutcome::Done;
        case LinkRead::State::Failed:
            message = read.problem;
            setState(link, LinkState::Waiting, message);
            status.retry = true;
            return LinkOutcome::Failed;
        case LinkRead::State::Gone:
            message = "The " + remote_->displayName() + " playlist is gone.";
            setState(link, LinkState::Broken, message);
            return LinkOutcome::Failed;
        case LinkRead::State::New:
        case LinkRead::State::Read:
            break;
    }

    // The playlist must still be what was compared.
    const std::optional<size_t> playlist = playlistOf(link.hubGuid);
    if (!playlist) {
        markPlaylistGone(link);
        message = status.sentence;
        return LinkOutcome::Failed;
    }
    if (nativesOf(*playlist) != request.hub) {
        status.edited = true;
        runAfterEdits();
        message = "The playlist has changed meanwhile.";
        return LinkOutcome::Changed;
    }

    const bool isNew = read.state == LinkRead::State::New;
    if (isNew && link.state != kStateCreate) {
        revertWrite(link);
        link.state = kStateCreate;
    } else if (writeWasLost(link, read.remoteNatives)) {
        revertWrite(link);
    }
    if (!isNew) {
        link.state = kStateOk;
        setRemote(link, read.name, read.folderPath);
    }
    const bool remoteChanged = read.remoteNatives != plorg::nativesOf(link.baseRemote);
    // It is history once the remote has changed, or has been opened and closed
    // again without undoing it.
    if (remoteChanged || link.preWriteDoubtful) forgetWrite(link);

    LinkItems hub = linkItems(read.hubIds, request.hub);
    const LinkItems remote = linkItems(read.remoteIds, read.remoteNatives);
    const auto review = std::make_shared<LinkReview>();
    review->linkId = link.linkId;
    review->remoteName = remote_->displayName();
    review->notes = notesFor(link, read);
    review->suggestedMode = suggestedMode(link);
    review->input = inputFor(link, read);
    review->labels = read.labels;
    review->notInRemote = read.notInRemote;
    review->notInHub = read.notInHub;
    review->fingerprint = listsFingerprint(request.hub, read.remoteNatives);
    review->remoteIsNew = isNew;

    LinkPlan plan = choice ? review->plan(choice->mode, choice->order) : review->plan(review->suggestedMode, LinkOrder::Auto);
    if (plan.paused || looksMoved(hub, link.baseHub, read.remoteIds) || looksMoved(remote, link.baseRemote, read.hubIds)) {
        message = kMoved;
        setState(link, LinkState::Waiting, message);
        status.retry = true;
        return LinkOutcome::Failed;
    }

    LinkFacts facts;
    facts.firstSync = review->input.firstSync;
    facts.remoteIsNew = isNew;
    facts.remoteChanged = remoteChanged;
    facts.hubUntrusted = untrusted_.count(link.linkId) > 0;
    facts.lostWrite = link.lostWrite;
    facts.unconfirmed = read.unconfirmed;
    facts.approvedRemovals = link.approvedRemovals;
    const LinkAction action = decideLink(plan, facts);

    if (choice && !sameOutcome(plan, choice->review->plan(choice->mode, choice->order))) {
        message = "The playlists have changed. Look at the changes again.";
        if (action == LinkAction::Review) suggest(review, link);
        else requestRun(true, Suggest::No);
        return LinkOutcome::Changed;
    }
    if (!choice && action == LinkAction::Review) {
        if (link.skipped == review->fingerprint) {
            setState(link, LinkState::Waiting, kSkipped);
            return LinkOutcome::Done;
        }
        link.skipped.clear();
        suggest(review, link);
        return LinkOutcome::Done;
    }

    // From here on something is done. Settle, Write, or what the user chose.
    const bool writeRemote = plan.remoteChanged || isNew;
    const WhyNot whyNotWritable = writeRemote ? remote_->whyNotWritable() : std::nullopt;
    if (!choice && whyNotWritable) {
        setState(link, LinkState::Waiting, "");
        status.forRemote = true;
        return LinkOutcome::Later;
    }
    if (plan.hubChanged) {
        if (const WhyNot why = changePlaylist(*playlist, hub, plan, read, link)) {
            message = *why;
            setState(link, LinkState::Waiting, message);
            status.retry = true;
            return LinkOutcome::Failed;
        }
    }
    LinkBases bases = basesAfter(plan, hub, remote, link.baseHub);
    link.baseHub = std::move(bases.hub);
    link.baseRemote = std::move(bases.remote);
    link.skipped.clear();
    if (choice || action == LinkAction::Settle) {
        // The user has seen what there was to see.
        link.firstSync.clear();
        link.lostWrite = false;
        untrusted_.erase(link.linkId);
    }
    if (choice) link.approvedRemovals = plan.removeRemote;
    status.waitingLines = waitingOf(*review, plan);
    status.retry = !status.waitingLines->empty();

    if (!writeRemote) {
        link.approvedRemovals.clear();
        link.remoteStamp = read.stamp;
        link.lastSync = secondsNow(*services_.clock);
        markInSync(link, status.waitingLines);
        return LinkOutcome::Done;
    }
    setState(link, LinkState::Waiting, "");
    status.forRemote = true;
    if (whyNotWritable) {
        message = *whyNotWritable;
        return LinkOutcome::Later;
    }
    writes.push_back({.linkId = link.linkId, .ids = plan.newRemote, .folderPath = link.createFolderPath, .name = link.remoteName});
    inFlight_[link.linkId] = {std::move(plan), std::move(hub)};
    return LinkOutcome::Later;
}

void LinkEngine::suggest(const LinkReviewPtr &review, const LinkRecord &link) {
    reviews_[link.linkId] = review;
    setState(link, LinkState::Suggested, "There are changes to look at.");
    Status &status = status_[link.linkId];
    status.waitingLines = waitingOf(*review, review->plan(review->suggestedMode, LinkOrder::Auto));
    status.retry = !status.waitingLines->empty();
}

std::vector<std::string> LinkEngine::notesFor(const LinkRecord &link, const LinkRead &read) {
    StringList notes;
    if (!link.firstSync.empty()) notes.push_back("This is the first sync.");
    if (read.state == LinkRead::State::New) notes.push_back("The playlist will be made in Traktor.");
    if (link.lostWrite) notes.push_back("Traktor saved over plorg's last change.");
    if (untrusted_.count(link.linkId)) notes.push_back("foobar2000 didn't quit properly last time, so this playlist may be an older one.");
    if (!read.unconfirmed.empty()) notes.push_back("Some TIDAL tracks were matched by artist and title. Check that they are right.");
    return notes;
}

// The other half, after the remote was written.
void LinkEngine::finishWrite(const LinkWriteResult &result, const LinkReadResult &read) {
    const int64_t now = secondsNow(*services_.clock);
    if (!result.stamp.empty()) {
        // The others' playlists are as they were in the file before.
        for (LinkRecord &link : store_.links) {
            const auto before = read.links.find(link.linkId);
            if (before == read.links.end() || before->second.stamp.empty()) continue;
            if (link.remoteStamp == before->second.stamp) link.remoteStamp = result.stamp;
        }
    }
    for (const auto &[linkId, written] : result.links) {
        const auto writing = inFlight_.find(linkId);
        LinkRecord *link = record(linkId);
        if (!link || writing == inFlight_.end()) continue;
        if (!written.problem.empty()) {
            setState(*link, LinkState::Waiting, written.problem);
            status_[link->linkId].retry = true;
            continue;
        }
        LinkBases bases = basesAfter(writing->second.plan, writing->second.hub, written.remote, link->baseHub);
        link->baseHub = std::move(bases.hub);
        link->baseRemote = std::move(bases.remote);
        link->state = kStateOk;
        link->approvedRemovals.clear();
        link->remoteStamp = result.stamp;
        link->preWriteTime = now;
        link->lastSync = now;
        if (!written.name.empty()) setRemote(*link, written.name, written.folderPath);
        markInSync(*link, status_[link->linkId].waitingLines);
    }
    inFlight_.clear();
}

// --- Changing a foobar2000 playlist -------------------------------------------------------------

// Makes the playlist hold plan.newHub. items: what it holds now, and after it
// worked what it holds then. Otherwise why it did not.
LinkEngine::WhyNot LinkEngine::changePlaylist(size_t playlist, LinkItems &items, const LinkPlan &plan, const LinkRead &read, const LinkRecord &link) {
    if (const WhyNot why = whyNotUsable(playlist)) return why;
    const ListEdit edit = editList(idsOf(items), plan.newHub);
    LinkHub &hub = *services_.hub;

    const HubTracksPtr tracks = hub.tracks(playlist);
    std::unordered_map<std::string, TrackPlace> known;  // for further copies
    for (size_t i = 0; i < items.size(); i++) known.emplace(items[i].id, tracks->place(i));
    std::vector<TrackPlace> places;
    std::vector<size_t> newRows;
    for (const size_t at : edit.append) {
        const std::string &id = plan.newHub[at];
        const auto here = known.find(id);
        const auto location = read.hubLocations.find(id);
        if (here != known.end()) {
            places.push_back(here->second);
        } else if (location != read.hubLocations.end()) {
            newRows.push_back(places.size());
            places.push_back({location->second, 0});
            known.emplace(id, places.back());
        } else {
            return kTrackNotFound;
        }
    }
    const std::optional<HubTracksPtr> added = hub.tracksAt(places);
    if (!added) return kTrackNotFound;
    std::erase_if(newRows, [&](size_t row) { return (*added)->hasInfo(row); });

    StringList list, wanted;
    size_t removed = 0;
    for (size_t i = 0; i < items.size(); i++) {
        if (removed < edit.remove.size() && edit.remove[removed] == i) removed++;
        else list.push_back(items[i].native);
    }
    for (std::string &native : nativesOfTracks(**added)) list.push_back(std::move(native));
    if (edit.order.empty()) wanted = std::move(list);
    else for (const size_t from : edit.order) wanted.push_back(list[from]);

    editing_ = link.linkId;
    bool ok = true;
    try {
        hub.backUp(playlist);
        if (!edit.remove.empty()) ok = hub.remove(playlist, edit.remove);
        if (ok && !places.empty()) ok = hub.insert(playlist, services_.playlists->trackCount(playlist), **added);
        if (ok && !edit.order.empty()) ok = hub.reorder(playlist, edit.order);
    } catch (const std::exception &e) {
        services_.log->line(std::string("Changing a linked playlist failed: ") + e.what());
        ok = false;
    }
    editing_.clear();
    if (!newRows.empty()) hub.loadTags(**added, newRows);

    if (!ok || nativesOf(playlist) != wanted) {
        services_.log->line("A linked playlist did not take all changes: " + link.hubName);
        return "The playlist in foobar2000 did not take all changes.";
    }
    items = linkItems(plan.newHub, wanted);
    return std::nullopt;
}

// --- For the dialogs: links ------------------------------------------------------------------------

LinkInfo LinkEngine::infoOf(const LinkRecord &link) {
    const Status &status = status_[link.linkId];
    LinkInfo out;
    out.state = status.state;
    out.remoteName = "Traktor";
    out.remotePath = link.remotePath;
    out.sentence = status.forRemote ? remote_->whyNotWritable().value_or("Changes for Traktor are written in a moment.") : status.sentence;
    out.id = link.linkId;
    out.playlistId = link.hubGuid;
    out.playlistName = link.hubName;
    out.remoteId = link.remoteId;
    return out;
}

std::vector<LinkInfo> LinkEngine::links() {
    std::vector<LinkInfo> out;
    for (const LinkRecord &link : store_.links) out.push_back(infoOf(link));
    return out;
}

std::optional<LinkInfo> LinkEngine::linkOf(const std::string &playlistName) {
    for (const LinkRecord &link : store_.links) {
        if (link.hubName == playlistName) return infoOf(link);
    }
    return std::nullopt;
}

LinkLines LinkEngine::waitingLines(const std::string &linkId) {
    const auto status = status_.find(linkId);
    return status == status_.end() ? noLines() : status->second.waitingLines;
}

// Why this playlist can't be kept in step.
LinkEngine::WhyNot LinkEngine::whyNotUsable(size_t playlist) {
    if (services_.playlists->name(playlist).starts_with(std::string("TIDAL").append(kPathSeparator))) {
        return "Playlists in the TIDAL folder can't be linked yet.";
    }
    if (services_.hub->locked(playlist)) return "The playlist is locked.";
    return std::nullopt;
}

LinkEngine::WhyNot LinkEngine::whyOff() const {
    if (active_) return std::nullopt;
    return problem_.value_or("Linking with Traktor is off in the preferences.");
}

// Why tracks can't be matched now.
LinkEngine::WhyNot LinkEngine::whyNotReady() {
    if (const WhyNot why = whyOff()) return why;
    if (!services_.hub->libraryReady()) return kLibraryLoading;
    return std::nullopt;
}

LinkEngine::WhyNot LinkEngine::whyNotLinkable(const std::string &playlistName) {
    if (const WhyNot why = whyOff()) return why;
    const std::optional<size_t> playlist = services_.playlists->find(playlistName);
    if (!playlist) return "The playlist is not in foobar2000.";
    if (const WhyNot why = whyNotUsable(*playlist)) return why;
    const std::string id = services_.ids->at(*playlist).value_or(Uuid{}).text(true);
    for (const LinkRecord &link : store_.links) {
        if (link.hubGuid == id && link.kind == remote_->kind()) return "The playlist is linked already.";
    }
    return std::nullopt;
}

LinkEngine::WhyNot LinkEngine::whyNotLinkable(const RemoteNode &playlist) {
    if (playlist.isFolder || playlist.remoteId.empty()) return "Pick a playlist.";
    if (playlist.problem) return "This Traktor playlist can't be linked: " + *playlist.problem + ".";
    for (const LinkRecord &link : store_.links) {
        if (link.remoteId == playlist.remoteId && link.kind == remote_->kind()) return "This Traktor playlist is linked already.";
    }
    return std::nullopt;
}

void LinkEngine::loadRemote(std::function<void(std::shared_ptr<const RemoteNode>, const std::optional<std::string> &)> done) {
    if (const WhyNot why = whyOff()) return done(nullptr, why);
    enqueue([this, done = std::move(done)] {
        remote_->loadTree(activation_.guard([this, done](const std::shared_ptr<const RemoteNode> &root, const WhyNot &problem) {
            done(root, problem);
            jobDone();
        }));
    });
}

void LinkEngine::setPlaylist(LinkRecord &link, size_t playlist) {
    link.hubGuid = services_.ids->at(playlist).value_or(Uuid{}).text(true);
    link.hubName = services_.playlists->name(playlist);
}

LinkRecord LinkEngine::newLink() {
    LinkRecord link;
    link.linkId = Uuid::random().text(true);
    link.kind = remote_->kind();
    link.state = kStateOk;
    return link;
}

void LinkEngine::addLink(LinkRecord link) {
    store_.links.push_back(std::move(link));
    save();
    linksChanged();
}

LinkEngine::WhyNot LinkEngine::link(const std::string &playlistName, const RemoteNode &playlist, LinkStart start) {
    if (const WhyNot why = whyNotLinkable(playlistName)) return why;
    if (const WhyNot why = whyNotLinkable(playlist)) return why;
    LinkRecord link = newLink();
    setPlaylist(link, *services_.playlists->find(playlistName));
    setRemote(link, playlist);
    link.firstSync = firstSyncFor(start);
    addLink(std::move(link));
    requestRun(false, Suggest::Yes);
    return std::nullopt;
}

LinkEngine::WhyNot LinkEngine::linkToNew(const std::string &playlistName, const std::string &name, const std::vector<std::string> &folder) {
    if (const WhyNot why = whyNotLinkable(playlistName)) return why;
    for (const std::string &part : folder) {
        if (const WhyNot why = remote_->whyNotName(part)) return why;
    }
    if (const WhyNot why = remote_->whyNotName(name)) return why;
    LinkRecord link = newLink();
    setPlaylist(link, *services_.playlists->find(playlistName));
    link.state = kStateCreate;
    link.remoteId = remote_->newRemoteId();
    setRemote(link, name, folder);
    link.firstSync = firstSyncFor(LinkStart::Both);
    addLink(std::move(link));
    requestRun(false, Suggest::Yes);
    return std::nullopt;
}

void LinkEngine::unlink(const std::string &linkId) {
    const std::string gone = linkId;  // it may be the ID in the link
    std::erase_if(store_.links, [&](const LinkRecord &link) { return link.linkId == gone; });
    status_.erase(gone);
    untrusted_.erase(gone);
    inFlight_.erase(gone);
    reviews_.erase(gone);
    if (!active_) return;
    save();
    linksChanged();
}

LinkEngine::WhyNot LinkEngine::relink(const std::string &linkId, const RemoteNode &playlist, LinkStart start) {
    if (const WhyNot why = whyOff()) return why;
    const LinkRecord *link = record(linkId);
    if (!link) return kLinkGone;
    if (const WhyNot why = whyNotLinkable(playlist)) return why;
    // Nothing of the old playlists must be left in it. A run under way forgets
    // about it too, as its ID changes.
    LinkRecord fresh = newLink();
    fresh.hubGuid = link->hubGuid;
    fresh.hubName = link->hubName;
    setRemote(fresh, playlist);
    fresh.firstSync = firstSyncFor(start);
    unlink(linkId);
    addLink(std::move(fresh));
    requestRun(false, Suggest::Yes);
    return std::nullopt;
}

// --- For the dialogs: import -------------------------------------------------------------------------

void LinkEngine::import(const RemoteNode &playlist, const std::vector<std::string> &folder, bool linked,
                        std::function<void(const std::optional<std::string> &, const std::string &)> done) {
    WhyNot why = whyNotReady();
    if (!why && linked) why = whyNotLinkable(playlist);
    if (why) return done(std::nullopt, *why);
    enqueue([this, playlist, folder, linked, done = std::move(done)] {
        LinkRecord link = newLink();
        setRemote(link, playlist);
        const LinkReadJobPtr job = newReadJob();
        job->force = true;
        job->requests.emplace_back().link = link;
        remote_->read(job, activation_.guard([this, link, name = playlist.name, folder, linked, done](const LinkReadResultPtr &read) {
            read->session.reset();
            std::optional<std::string> newName;
            const std::string message = importRead(link, read->links[link.linkId], name, folder, linked, newName);
            done(newName, message);
            jobDone();
        }));
    });
}

std::string LinkEngine::importRead(LinkRecord link, const LinkRead &read, const std::string &leafName, const std::vector<std::string> &folder,
                                   bool linked, std::optional<std::string> &newName) {
    if (read.state == LinkRead::State::Failed) return read.problem;
    if (read.state != LinkRead::State::Read) return "The Traktor playlist is gone.";
    LinkPlanInput input = inputFor(link, read);
    input.firstSync = true;
    input.mode = LinkMode::TakeRemote;
    const LinkPlan plan = planLink(input);

    std::vector<TrackPlace> places;
    for (const std::string &id : plan.newHub) {
        const auto location = read.hubLocations.find(id);
        if (location == read.hubLocations.end()) return kTrackNotFound;
        places.push_back({location->second, 0});
    }
    const std::optional<HubTracksPtr> tracks = services_.hub->tracksAt(places);
    if (!tracks) return kTrackNotFound;
    const size_t total = read.remoteIds.size(), missing = total - places.size();
    if (places.empty() && total > 0) return "None of its tracks can be found here.";

    const std::optional<std::string> name = newPlaylist(leafName, folder);
    const std::optional<size_t> playlist = name ? services_.playlists->find(*name) : std::nullopt;
    if (!playlist) return "The playlist can't be made in foobar2000.";
    newName = name;
    (void)services_.hub->insert(*playlist, 0, **tracks);
    std::vector<size_t> untagged;
    for (size_t i = 0; i < places.size(); i++) if (!(*tracks)->hasInfo(i)) untagged.push_back(i);
    if (!untagged.empty()) services_.hub->loadTags(**tracks, untagged);
    const StringList natives = nativesOf(*playlist);
    if (natives != nativesOfTracks(**tracks)) return "The new playlist did not take all tracks.";

    std::string message;
    if (missing > 0) message = std::to_string(missing) + " of " + std::to_string(total) + " tracks can't be found here.";
    if (!linked) return message;
    if (const WhyNot why = whyNotLinkable(*name)) return *why;
    setPlaylist(link, *playlist);
    setRemote(link, read.name, read.folderPath);
    LinkBases bases = basesAfter(plan, linkItems(plan.newHub, natives), linkItems(read.remoteIds, read.remoteNatives), {});
    link.baseHub = std::move(bases.hub);
    link.baseRemote = std::move(bases.remote);
    link.remoteStamp = read.stamp;
    link.lastSync = secondsNow(*services_.clock);
    LinkReview review;
    review.labels = read.labels;
    review.notInHub = read.notInHub;
    markInSync(link, waitingOf(review, plan));
    addLink(std::move(link));
    return message;
}

// A new, empty playlist in a folder of the tree; its foobar2000 name, or nothing.
std::optional<std::string> LinkEngine::newPlaylist(const std::string &leafName, const std::vector<std::string> &path) {
    PlaylistTree &tree = services_.tree;
    NodePtr folder;
    if (!path.empty()) {
        folder = tree.findFolder(path);
        if (!folder) return std::nullopt;
    }
    // First the node, so that it is found when foobar2000 reports the playlist.
    const NodePtr node = services_.make(PlaylistNode::Kind::Playlist, leafName);
    if (folder) folder->add(node);
    else tree.addRoot(node);
    std::string name = tree.foobarName(*node).value_or("");
    for (int n = 2; services_.playlists->find(name); n++) {
        node->name = leafName + ' ' + std::to_string(n);
        name = tree.foobarName(*node).value_or("");
    }
    const bool made = services_.playlists->create(name).has_value();
    if (!made) {
        if (folder) folder->remove(node);
        else tree.removeRoot(node);
    }
    tree.save();
    tree.changed.notify({.kind = TreeChange::Kind::Reload});
    return made ? std::optional(name) : std::nullopt;
}

// --- For the dialogs: review ---------------------------------------------------------------------------

std::vector<LinkReviewPtr> LinkEngine::reviews() {
    std::vector<LinkReviewPtr> out;
    for (const LinkRecord &link : store_.links) {
        const auto review = reviews_.find(link.linkId);
        if (review != reviews_.end()) out.push_back(review->second);
    }
    return out;
}

void LinkEngine::apply(std::vector<LinkChoice> choices, std::function<void(const std::vector<LinkResult> &)> done) {
    if (const WhyNot why = whyOff()) {
        Results results;
        for (const LinkChoice &choice : choices) results.push_back({choice.review->linkId, LinkOutcome::Failed, *why});
        return done(results);
    }
    enqueue([this, choices = std::move(choices), done = std::move(done)] { run(choices, true, Suggest::No, done); });
}

void LinkEngine::skip(const std::string &linkId) {
    const auto review = reviews_.find(linkId);
    LinkRecord *link = record(linkId);
    if (review != reviews_.end() && link) {
        link->skipped = review->second->fingerprint;
        setState(*link, LinkState::Waiting, kSkipped);
    }
    if (!active_) return;
    save();
    changed.notify();
}

// --- For the preferences ----------------------------------------------------------------------------------

std::string LinkEngine::statusText() {
    if (problem_) return *problem_;
    return active_ ? remote_->statusText() : "";
}

void LinkEngine::refreshStatus() {
    if (!active_) return;
    enqueue([this] { remote_->refreshStatus(activation_.guard([this] { jobDone(); })); });
}

std::optional<std::vector<FolderRule>> LinkEngine::savedRules() {
    std::vector<FolderRule> rules;
    return rulesFromJSON(textSetting(*services_.settings, settings::kTraktorRules), rules) ? std::optional(std::move(rules)) : std::nullopt;
}

void LinkEngine::saveRules(const std::vector<FolderRule> &rules) {
    services_.settings->setString(settings::kTraktorRules, rulesToJSON(rules));
    settingsChanged();
}

void LinkEngine::suggestRules(std::function<void(const std::vector<FolderRule> &, const std::optional<std::string> &)> done) {
    if (const WhyNot why = whyNotReady()) return done({}, why);
    enqueue([this, done = std::move(done)] {
        remote_->suggestRules(newReadJob(), activation_.guard([this, done](const std::vector<FolderRule> &rules, const WhyNot &problem) {
            done(rules, problem);
            jobDone();
        }));
    });
}

JL_COMPONENT_END
