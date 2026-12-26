//
//  ArtCacheEngine.cpp
//  foo_simplaylist_mac
//
//  See ArtCacheEngine.h.
//

#include "ArtCacheEngine.h"

#include "ArtSize.h"
#include "ArtWash.h"

#include <optional>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

namespace {

// How many reads are out on the lane at once. A new plan's keys come after these, so it's also how
// far behind a scroll a read can be: each takes a few ms.
constexpr size_t kMaxLaneReads = 8;

// How many rechecks wait at once, the running one included: at the median host call, about 18 s of work.
constexpr int kMaxRechecksQueued = 64;

// A change of tags can go past that by as many again. It's what someone just did, and what's held in memory
// isn't read again, so with no room it would wait for the next launch, however short the backlog.
constexpr int kMaxRechecksQueuedForAChange = 2 * kMaxRechecksQueued;

constexpr char kLoadLane[] = "simplaylist.artloads";

}  // namespace

// A recheck's place in the count of those queued, and its cover's among those waiting. The task owns it, so
// one that's dropped gives them up too, and it never ran to count itself out. A cover stops waiting when its
// recheck starts, as that may read the old bytes, which goes for whatever asks after that.
struct ArtCacheEngine::RecheckPlace {
    RecheckPlace(ArtCacheEngine &owner, std::string name) : engine(owner), cover(std::move(name)) {
        engine.m_rechecksQueued.fetch_add(1, std::memory_order_relaxed);
    }
    ~RecheckPlace() {
        started();
        engine.m_rechecksQueued.fetch_sub(1, std::memory_order_relaxed);
    }
    RecheckPlace(const RecheckPlace &) = delete;
    RecheckPlace &operator=(const RecheckPlace &) = delete;

    // Through the lane, in order, so whatever it does next sees this after what came before the recheck started.
    void started() {
        if (std::exchange(m_started, true)) return;
        engine.m_lane->post([&engine = engine, cover = cover] { engine.m_rechecksWaiting.erase(cover); });
    }

    ArtCacheEngine &engine;
    const std::string cover;

private:
    bool m_started = false;
};

ArtCacheEngine::ArtCacheEngine(ArtPlatform platform, ArtStore &store, QuitGate &gate, ArtLoadSlots slots, Changed changed)
    : m_platform(std::move(platform)),
      m_store(store),
      m_gate(gate),
      m_changed(std::move(changed)),
      m_fetcher(m_platform, gate),
      m_slots(slots),
      m_lane(m_platform.executor->makeLane("simplaylist.artstore", Priority::UserInitiated)),
      m_loadLane(m_platform.executor->makeLane(kLoadLane, Priority::UserInitiated, static_cast<int>(slots.total))),
      m_recheckLane(m_platform.executor->makeLane("simplaylist.artrechecks", Priority::Utility)) {}

void ArtCacheEngine::setSlots(ArtLoadSlots slots) {
    m_slots = slots;
    m_loadLane = m_platform.executor->makeLane(kLoadLane, Priority::UserInitiated, static_cast<int>(slots.total));
}

// --- Stopping ---

void ArtCacheEngine::stopForShutdown() {
    dropQueued();
    sendAborts(takeRunning());
    m_queue.clear();
}

// An abort runs the notifications of whoever registered, synchronously and under the object's lock, and who that is can't
// be read from here. On main, one that blocked would hold the panel up, and at quit hang it ahead of the timed wait. Off
// main, the wait bounds it and covers it, through the places this task owns. The quit needs nothing from the call before
// the wait starts: its saves and callback removals don't use art, and a load that comes back early is exactly what the
// wait is there to see.
void ArtCacheEngine::sendAborts(std::vector<TicketPtr> tickets) {
    if (tickets.empty()) return;
    m_platform.executor->post(Priority::UserInitiated, [tickets = std::move(tickets)] {
        for (const TicketPtr &ticket : tickets) ticket->value()->abort();
    });
}

void ArtCacheEngine::takeRunningRecheck(std::vector<TicketPtr> &into) {
    std::lock_guard<std::mutex> lock(m_recheckMutex);
    if (TicketPtr ticket = m_recheckRunning.lock()) into.push_back(std::move(ticket));
    m_recheckRunning.reset();
}

// Main forgets the loads that are out, and hands over what it takes to abort them.
std::vector<ArtCacheEngine::TicketPtr> ArtCacheEngine::takeRunning() {
    std::vector<TicketPtr> tickets;
    for (const auto &load : m_loads) {
        if (TicketPtr ticket = load.second.ticket.lock()) tickets.push_back(std::move(ticket));
    }
    m_loads.clear();
    takeRunningRecheck(tickets);
    return tickets;
}

// A dropped task lets go of its ticket at once, which the wait at quit counts on.
void ArtCacheEngine::dropQueued() {
    m_loadLane->dropPending();
    m_recheckLane->dropPending();
    m_recheckLane->resume();
}

int ArtCacheEngine::stopRechecks() {
    m_recheckLane->dropPending();
    m_recheckLane->resume();
    // One goes out for each recheck, and a recheck that was only just starting gets its own on the next call.
    std::vector<TicketPtr> running;
    takeRunningRecheck(running);
    sendAborts(std::move(running));
    return m_rechecksQueued.load(std::memory_order_relaxed);
}

// --- What's in memory ---

ArtPicturePtr ArtCacheEngine::cached(const std::string &key) {
    const auto found = m_images.find(key);
    if (found == m_images.end()) return nullptr;
    m_budget.touch(key);
    return found->second;
}

ArtPicturePtr ArtCacheEngine::standIn(const std::string &cover, int pixels) {
    for (const int other : artStandInSizes(m_sizes, pixels)) {
        if (ArtPicturePtr image = cached(artSizeKey(cover, other))) return image;
    }
    return nullptr;
}

// False when the image was rejected: the caller must then record the track as having none, or the next draw
// finds it neither cached nor known-bad and decodes it again.
bool ArtCacheEngine::hold(const std::string &key, const ArtPicturePtr &image) {
    std::vector<std::string> evicted;
    if (!m_budget.admit(key, image->bytes(), evicted)) return false;
    for (const std::string &gone : evicted) m_images.erase(gone);
    m_images[key] = image;
    artAddSize(m_sizes, artKeyPixels(key));
    return true;
}

// --- What's wanted ---

void ArtCacheEngine::setWanted(uint64_t panel, std::vector<Want> visible, std::vector<Want> overscan) {
    if (m_gate.isShuttingDown()) return;
    m_queue.setWanted(panel, std::move(visible), std::move(overscan));
    pump();
}

void ArtCacheEngine::removePanel(uint64_t panel) {
    if (m_gate.isShuttingDown()) return;
    m_queue.removePanel(panel);
    pump();
}

void ArtCacheEngine::pump() {
    while (m_readsOut < kMaxLaneReads) {
        const std::optional<Queue::Start> next = m_queue.popNextRead();
        if (!next) break;
        startRead(*next);
    }
    while (const std::optional<Queue::Start> next = m_queue.popNext(m_slots)) startLoad(*next);
}

// --- The store's read path ---

// Main marks it and hands over the ticket, which never comes back: the lane's task moves it to a
// recheck, or lets it go. A read holds a place in the gate only until the lane gets to it.
void ArtCacheEngine::startRead(const Queue::Start &start) {
    m_readsOut++;
    auto ticket = std::make_shared<Ticket>(m_gate, start.payload->track());
    m_lane->post([this, key = start.key, overscan = start.tier == ArtTier::Overscan, generation = generation(),
                  epoch = m_clearEpoch.load(std::memory_order_acquire), ticket = std::move(ticket)] {
        if (!m_gate.isShuttingDown()) laneRead(key, overscan, generation, epoch, ticket);
    });
}

void ArtCacheEngine::laneRead(const std::string &key, bool overscan, uint64_t generation, uint64_t epoch, const TicketPtr &ticket) {
    const auto comeBack = [&](ArtPicturePtr image, bool found) {
        m_platform.executor->postMain([this, key, image = std::move(image), found, generation] {
            if (!m_gate.isShuttingDown()) readCameBack(key, image, found, generation);
        });
    };
    // Queued ahead of the clear's own task, so it would find what that's about to delete, and queue a recheck
    // that the clear's drop has already gone past. Main still has to hear of it.
    if (isFromBeforeAClear(epoch)) {
        comeBack(nullptr, false);
        return;
    }

    const std::string cover(artKeyCover(key));
    m_coversRead.insert(cover);

    m_platform.mark(ArtMark::ReadBegin);
    bool corrupt = false;
    std::optional<ArtEntry> entry = m_store.read(cover, &corrupt);
    ArtPicturePtr image;
    if (entry && entry->kind != ArtKind::NoArt) {
        image = m_platform.pictures->decode(entry->payload, artKeyPixels(key));
        if (!image) {
            // It hashed right and doesn't decode, so what wrote it was wrong. A fetch writes a new one.
            m_store.remove(cover);
            entry.reset();
            corrupt = true;
        }
    }
    m_platform.mark(ArtMark::ReadEnd, image ? 1 : (entry ? 2 : (corrupt ? 3 : 0)), overscan ? 1 : 0);

    comeBack(std::move(image), entry.has_value());

    // The fetch that follows a miss is its check.
    if (!entry) {
        m_checked.insert(cover);
        return;
    }
    if (m_checked.contains(cover)) return;
    const ArtStored stored{true, entry->kind, entry->noArtSeen, entry->sourceHash};
    // With the queue full it's left unchecked, for a later read or the next launch.
    if (laneQueueRecheck({cover, ticket, stored, epoch}, kMaxRechecksQueued)) m_checked.insert(cover);
}

// Back on main. Found with no image is a row that says there's no art. Through a stale generation, what
// it found isn't for keeping: a key still wanted is read again.
void ArtCacheEngine::readCameBack(const std::string &key, const ArtPicturePtr &image, bool found, uint64_t readGeneration) {
    m_readsOut--;
    if (readGeneration != generation()) {
        m_queue.readDropped(key);
        pump();
        return;
    }
    m_queue.readFinished(key, found);
    const std::string cover(artKeyCover(key));
    if (found && (!image || !hold(key, image))) m_negatives.record(cover, ArtAnswer::NotFound, true, now());
    pump();
    if (found) m_changed(&cover);
}

// --- The fetch ---

void ArtCacheEngine::startLoad(const Queue::Start &start) {
    const bool overscan = start.tier == ArtTier::Overscan;
    m_platform.mark(overscan ? ArtMark::RequestOver : ArtMark::Request);
    const uint64_t id = ++m_nextLoadId;
    // Holds the track and the abort for the task, and the load's place in the shutdown gate
    auto ticket = std::make_shared<Ticket>(m_gate, start.payload->track());
    m_loads[start.key] = Running{id, ticket};
    m_recheckLane->suspend();
    m_loadLane->post([this, key = start.key, id, overscan, generation = generation(), ticket = std::move(ticket)] {
        m_platform.mark(ArtMark::LoadStart);
        if (!m_gate.isShuttingDown()) runLoad(key, id, overscan, generation, *ticket);
    });
}

void ArtCacheEngine::runLoad(const std::string &key, uint64_t id, bool overscan, uint64_t generation, Ticket &ticket) {
    m_platform.mark(overscan ? ArtMark::LoadOverBegin : ArtMark::LoadBegin);
    ArtAsked asked = m_fetcher.ask(*ticket.value(), std::nullopt);
    // What's shown is the decode of what's stored, so a miss and a hit come out the same.
    const ArtPicturePtr image = asked.payload ? m_platform.pictures->decode(asked.payload, artKeyPixels(key)) : nullptr;
    if (asked.answer == ArtAnswer::Image && !image) {
        asked.answer = ArtAnswer::Failed;
        asked.payload = nullptr;
    }
    m_platform.mark(overscan ? ArtMark::LoadOverEnd : ArtMark::LoadEnd, artAnswerCode(asked.answer));

    if (m_gate.isShuttingDown()) return;

    // No ticket in this. Through the lane, so a read that comes later sees the write. A write that fails still delivers.
    m_lane->post([this, key, id, generation, asked = std::move(asked), image] {
        if (m_gate.isShuttingDown()) return;
        const ArtDecision decision = laneApply(asked, std::string(artKeyCover(key)), generation);
        m_platform.executor->postMain([this, key, id, image, decision, generation] {
            // A hop queued before the quit runs after it. The panels are on their way out, and nothing is announced to
            // them.
            if (!m_gate.isShuttingDown()) loadCameBack(key, id, image, decision, generation);
        });
    });
}

// On the lane: what the file has for a decision.
ArtStored ArtCacheEngine::laneStored(const std::string &cover) {
    const std::optional<ArtStore::Header> header = m_store.header(cover);
    return header ? ArtStored{true, header->kind, header->noArtSeen, header->sourceHash} : ArtStored{};
}

// On the lane: what the table says an answer does to the store. From before a clear or a mount, what it
// knows isn't for keeping. From before a mount it can still be shown. From before a clear a load gets no further,
// as the clear took it away, and a recheck doesn't get here. Asks the file, not the worker's copy, since another
// answer may have got here first.
ArtDecision ArtCacheEngine::laneApply(const ArtAsked &asked, const std::string &cover, uint64_t askedGeneration) {
    const ArtDecision decision = decideArtAction(asked.answer, asked.reachable, laneStored(cover), asked.hash,
                                                 m_seenThisSession.contains(cover));
    // A worker that was told its hash was the stored one has no image to write. Whoever changed the file
    // since is as new as this.
    if (decision.write == ArtDecision::WriteImage && !asked.payload) return ArtDecision{ArtDecision::None, ArtDecision::Keep};
    if (askedGeneration != generation()) return decision;
    switch (decision.write) {
        case ArtDecision::None:
            break;
        case ArtDecision::WriteImage:
            m_store.replace(cover, ArtEntry{asked.kind, false, asked.hash, asked.payload});
            m_seenThisSession.erase(cover);
            break;
        case ArtDecision::WriteNoArt:
            m_store.replace(cover, ArtEntry{});
            m_seenThisSession.erase(cover);
            break;
        case ArtDecision::SetSeen:
            m_store.setNoArtSeen(cover, true);
            m_seenThisSession.insert(cover);
            break;
        case ArtDecision::ClearSeen:
            m_store.setNoArtSeen(cover, false);
            m_seenThisSession.erase(cover);
            break;
    }
    return decision;
}

// Back on main. An image is what this key was waiting for, whatever the table said about the store.
// Otherwise what's held stays: only a recheck takes an image away.
void ArtCacheEngine::loadCameBack(const std::string &key, uint64_t id, const ArtPicturePtr &image, ArtDecision decision,
                                  uint64_t loadGeneration) {
    const auto load = m_loads.find(key);
    // Started before a clear, and nobody's waiting for it.
    if (load == m_loads.end() || load->second.id != id) return;
    m_loads.erase(load);
    if (m_loads.empty()) {
        m_recheckLane->resume();
    } else {
        m_recheckLane->suspend();
    }

    m_platform.mark(m_queue.isWantedVisible(key) ? ArtMark::Done : ArtMark::DoneOver, image ? 1 : 0);

    const double doneAt = now();
    const bool held = image && hold(key, image);
    const std::string cover(artKeyCover(key));
    if (loadGeneration == generation()) {
        if (image && !held) {
            m_negatives.record(cover, ArtAnswer::NotFound, true, doneAt);
        } else if (image) {
            m_negatives.forget(cover);
        } else if (decision.show == ArtDecision::Negative) {
            m_negatives.record(cover, ArtAnswer::NotFound, true, doneAt);
        } else if (decision.show == ArtDecision::RetryLater) {
            m_negatives.record(cover, ArtAnswer::Failed, false, doneAt);
        }
    }

    // A size of this cover that was waiting goes back to the store, or with no image it has its answer too.
    if (image) {
        m_queue.finished(key);
    } else {
        m_queue.finishedWithNoImage(key);
    }
    pump();
    m_changed(&cover);
}

// --- The recheck ---

// On the lane. False with this many queued, unless this cover is one of them, as a cover waits once. Stored is
// what the worker compares with, and the lane asks the file again for what it decides. With a clear since its epoch
// there's nothing to queue. One that gets past that goes in behind the clear's drop, and stops at its own start.
bool ArtCacheEngine::laneQueueRecheck(Recheck recheck, int limit) {
    if (m_platform.mayRecheck && !m_platform.mayRecheck()) return true;
    if (isFromBeforeAClear(recheck.epoch)) return true;
    if (m_rechecksWaiting.contains(recheck.cover)) return true;
    if (m_rechecksQueued.load(std::memory_order_relaxed) >= limit) return false;
    m_rechecksWaiting.insert(recheck.cover);
    auto place = std::make_shared<RecheckPlace>(*this, recheck.cover);
    m_recheckLane->post([this, place = std::move(place), recheck = std::move(recheck)] {
        place->started();
        if (!m_gate.isShuttingDown()) runRecheck(recheck);
    });
    return true;
}

// On the lane: a cover is to be asked about again, whatever the file has now. What doesn't fit waits for the next
// launch, or a later read.
bool ArtCacheEngine::laneRecheckAgain(const std::string &cover, const TicketPtr &ticket, uint64_t epoch) {
    if (laneQueueRecheck({cover, ticket, laneStored(cover), epoch}, kMaxRechecksQueuedForAChange)) {
        m_checked.insert(cover);
        return true;
    }
    m_checked.erase(cover);
    return false;
}

// On the recheck lane: the same fetch as a load, off the visible path. Nothing waits for it, and what's
// on screen stays until the store's lane says otherwise. A mount counts from here, not from when it was queued, as what
// it asks comes after one that it only waited through.
void ArtCacheEngine::runRecheck(const Recheck &recheck) {
    {
        std::lock_guard<std::mutex> lock(m_recheckMutex);
        m_recheckRunning = recheck.ticket;
    }
    // In this order. A clear moves the epoch and then looks for what to abort, so it finds this, or this finds that.
    if (isFromBeforeAClear(recheck.epoch)) return;
    const uint64_t startedAt = generation();
    const ArtStored &stored = recheck.stored;
    const bool holdsImage = stored.present && stored.kind != ArtKind::NoArt;

    m_platform.mark(ArtMark::RecheckBegin);
    ArtAsked asked = m_fetcher.ask(*recheck.ticket->value(), holdsImage ? std::optional<uint64_t>(stored.sourceHash) : std::nullopt);
    m_platform.mark(ArtMark::RecheckEnd, artAnswerCode(asked.answer),
                    asked.answer == ArtAnswer::Image && holdsImage && asked.hash == stored.sourceHash ? 1 : 0);

    if (m_gate.isShuttingDown()) return;

    // The lane's task gives the ticket up at once on the flag. Its hop to main has none.
    m_lane->post([this, cover = recheck.cover, ticket = recheck.ticket, epoch = recheck.epoch, startedAt, asked = std::move(asked)] {
        if (m_gate.isShuttingDown()) return;
        // Everything that was on its way at a clear stays gone, and whether its abort got here says nothing:
        // one that had finished and was waiting on this lane wasn't the running one any more.
        if (isFromBeforeAClear(epoch)) return;
        // A mount while it was out, so what it found is from before that. A cover held isn't read again, so
        // nothing else would ask, and a change of tags would never reach it.
        if (startedAt != generation()) {
            laneRecheckAgain(cover, ticket, epoch);
            return;
        }
        const ArtDecision decision = laneApply(asked, cover, startedAt);
        if (decision.show != ArtDecision::Image && decision.show != ArtDecision::Negative) return;
        m_platform.executor->postMain([this, cover, decision, startedAt, epoch] {
            if (!m_gate.isShuttingDown() && !isFromBeforeAClear(epoch)) recheckDecided(cover, decision, startedAt);
        });
    });
}

// Back on main, with what's in the file already changed. An image that's gone goes, after a not-found in
// two launches. Otherwise what's held at every size goes out of date and stays on screen. Each panel's next
// draw finds its key out of date and not wanted, and makes a plan, as for an image that has been evicted, and
// the read that follows gets the row just written. A refused write left no row, so that read misses, and the
// fetch delivers. So only what's in view is decoded at once, and with no panel nothing is.
//
// A mount on the way here: the row is written whatever it was, so what's held still has to go out of date. What's
// known about missing art is for after that, so a not-found waits. A clear on the way doesn't get here: nothing from
// before it is held, and what's held since isn't what this is about.
void ArtCacheEngine::recheckDecided(const std::string &cover, ArtDecision decision, uint64_t recheckGeneration) {
    if (decision.show == ArtDecision::Negative) {
        if (recheckGeneration != generation()) return;
        for (const int pixels : m_sizes) {
            const std::string key = artSizeKey(cover, pixels);
            m_budget.remove(key);
            m_images.erase(key);
        }
        m_negatives.record(cover, ArtAnswer::NotFound, true, now());
    } else {
        m_negatives.forget(cover);
        for (const int pixels : m_sizes) m_budget.markOutOfDate(artSizeKey(cover, pixels));
    }
    m_changed(&cover);
}

void ArtCacheEngine::tracksChanged(std::unique_ptr<ArtChange> change) {
    if (!isWorthChecking(change->count())) return;
    auto held = std::make_shared<GateHeld<std::unique_ptr<ArtChange>, QuitGate>>(m_gate, std::move(change));
    m_lane->post([this, held = std::move(held), epoch = m_clearEpoch.load(std::memory_order_acquire)] {
        if (!m_gate.isShuttingDown() && !isFromBeforeAClear(epoch)) laneTracksChanged(*held->value(), epoch);
    });
}

// On the lane. A cover read this session gets asked about again, and one that isn't will be at its first
// read, so this is only for what's been seen. The same bytes change nothing, which is what most of these
// are: the host reports a track's first read just like an edit. What doesn't fit waits for the next launch,
// as a longer change does.
void ArtCacheEngine::laneTracksChanged(const ArtChange &change, uint64_t epoch) {
    int32_t known = 0;
    int32_t queued = 0;
    for (size_t i = 0; i < change.count(); i++) {
        const std::optional<std::string> cover = change.cover(i);
        if (!cover || !m_coversRead.contains(*cover)) continue;
        known++;
        const auto ticket = std::make_shared<Ticket>(m_gate, change.track(i));
        if (!*ticket) return;
        if (laneRecheckAgain(*cover, ticket, epoch)) queued++;
    }
    if (known > 0) m_platform.mark(ArtMark::Stale, static_cast<int32_t>(change.count()), known, queued);
}

// --- Clearing ---

void ArtCacheEngine::clear() {
    // First, so what the drop is too late for, or the aborts miss, finds it moved.
    m_clearEpoch.fetch_add(1, std::memory_order_acq_rel);
    m_images.clear();
    m_budget.clear();
    m_sizes.clear();

    dropQueued();
    // A cover is in m_checked from when its recheck is queued, and those were just dropped: without this they wouldn't be
    // queued again. After the epoch moved, so behind any lane task that still ran with the old one.
    m_lane->post([this] { m_checked.clear(); });
    sendAborts(takeRunning());
    m_queue.clear();
    m_negatives.clear();
    m_generation.fetch_add(1, std::memory_order_acq_rel);
    m_changed(nullptr);
}

// Every read and recheck from before this has its epoch out of date by the time this gets to the lane. A load has no
// epoch, but its generation is as old, so a fetch still out doesn't write, and clear took its load away, so it
// doesn't deliver either. A read or a recheck ahead of this on the lane drops itself, and what was past that check gets
// deleted here. The redraw clear asks for comes later on main, so a read it causes is behind this.
void ArtCacheEngine::clearStore(std::function<void()> done) {
    clear();
    m_lane->post([this, done = std::move(done)] {
        if (m_gate.isShuttingDown()) return;
        m_checked.clear();
        m_coversRead.clear();
        m_seenThisSession.clear();
        m_store.clear();
        if (done) m_platform.executor->postMain(done);
    });
}

void ArtCacheEngine::storeBytes(std::function<void(uint64_t)> done) {
    m_lane->post([this, done = std::move(done)] {
        m_platform.executor->postMain([done, bytes = m_store.bytesOnDisk()] { done(bytes); });
    });
}

void ArtCacheEngine::sweepStore() {
    m_lane->post([this] {
        if (m_gate.isShuttingDown()) return;
        m_platform.mark(ArtMark::SweepBegin);
        m_store.sweep();
        m_platform.mark(ArtMark::SweepEnd);
    });
}

// There's no telling which keys a mount concerns: foobar2000's mac-volume:// UUIDs match nothing macOS reports (see
// docs/VOLUME_UUID_ISSUE.md). Only what's drawn gets asked again, and what the store knows comes back with no network.
void ArtCacheEngine::volumeMounted() {
    const size_t cleared = m_negatives.clear();
    m_generation.fetch_add(1, std::memory_order_acq_rel);
    m_lane->post([this] { m_checked.clear(); });
    if (cleared > 0) {
        m_platform.log->line("A volume mounted: cleared " + std::to_string(cleared) + " missing art key(s); cover art will be retried.");
    }
    m_changed(nullptr);
}

// Off: what's decoded keeps its wash, and the view draws none. On again: nothing, so of the changes a turn on posts
// only the first clears. The turn on itself: memory and what's on its way go, the store stays, so covers come back
// from it decoded with their washes. A decode under way when this runs is from before the clear's epoch and
// generation, and is dropped.
void ArtCacheEngine::setAlbumColorsWanted(bool wanted) {
    if (followWashWanted(wanted)) clear();
}

}  // namespace art
JL_COMPONENT_END
