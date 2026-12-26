//
//  ArtCacheEngine.h
//  foo_simplaylist_mac
//
//  Album art, from a local store where it can be, and held in memory for the whole process.
//
//  Panels say what they want: what's in view and what's near it, with setWanted. A draw only looks up. A serial lane
//  reads wanted keys from the store, and nothing on the way to the screen touches the network then. Only what the store
//  hasn't got goes to the workers, in view first, as many at once as ArtRequestQueue.h's ArtLoadSlots say, and what they
//  fetch goes into the store. A cover read from the store is fetched once a session too, in the background, in case it's
//  changed. When an answer comes, the listener hears of it, and each panel showing that cover redraws. The component's
//  docs/ART_LOADING.md and docs/ART_STORE.md have the whole of it.
//
//  A cover is what ArtStore.h's artStoreKey makes of a track. A key is a cover at a size, from ArtSize.h's artSizeKey.
//  What's known about missing art goes by the cover: a track with no art has none at any size.
//
//  A cover whose recheck finds other bytes goes out of date in memory: it's still drawn, and it's asked for again until
//  the row just written replaces it, or a fetch does if the disk refused the row.
//
//  Everything public is for the main thread, and only the lane and the workers run off it. Work that's under way uses
//  this object, so it's never destroyed while there is any.
//
//  Shutdown: once the gate has closed, nothing starts and nothing is announced. See stopForShutdown.
//

#pragma once

#include "ArtBudget.h"
#include "ArtFetch.h"
#include "ArtHost.h"
#include "ArtNegatives.h"
#include "ArtRequestQueue.h"
#include "ArtStore.h"
#include "PanelCovers.h"
#include "QuitGate.h"

#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

class ArtCacheEngine final : public CoverSource {
public:
    using Queue = ArtRequestQueue<std::shared_ptr<const ArtJob>>;
    // On main, for one cover, or null for all of them.
    using Changed = std::function<void(const std::string *cover)>;

    ArtCacheEngine(ArtPlatform platform, ArtStore &store, QuitGate &gate, ArtLoadSlots slots, Changed changed);
    ArtCacheEngine(const ArtCacheEngine &) = delete;
    ArtCacheEngine &operator=(const ArtCacheEngine &) = delete;

    // For the quit, after the gate has closed: drops queued loads and rechecks, forgets what's wanted, and sends the
    // abort for the host calls of those running, off main. It doesn't wait. The places in the gate of the loads, which
    // the abort's task shares, are what's waited for, and a task on the lane gives up its own at once on the flag.
    void stopForShutdown();

    // Files changed: a tag edit, or the host reading a track for the first time. A cover seen this session gets asked
    // about again in the background, and the same bytes change nothing. A change of over 2,000 tracks is left to the
    // next launch's recheck.
    static bool isWorthChecking(size_t changedTracks) { return changedTracks > 0 && changedTracks <= kMaxChangedTracksWalked; }
    void tracksChanged(std::unique_ptr<ArtChange> change);

    // A number for a panel to ask under. It keeps its place among the panels from its first ask.
    uint64_t newPanel() override { return ++m_nextPanel; }
    // Replaces what this panel wants, each list in the order it wants them. Nothing that's in memory and up to date, or
    // known to have no image, belongs here. A load that's running and that no panel wants now runs to its end, as what it
    // finds is kept, and holds its slot until then, counted as background.
    void setWanted(uint64_t panel, std::vector<Want> visible, std::vector<Want> overscan) override;
    // The panel is closing, so its keys go. Other panels' are as they were.
    void removePanel(uint64_t panel) override;
    // Whether it's on this panel's lists: waiting for its load, or in one.
    bool isWanted(uint64_t panel, const std::string &key) const override { return m_queue.isWanted(panel, key); }
    // Keys in view of any panel with no answer yet: reading, queued or running. Overscan isn't counted.
    size_t pendingInView() const { return m_queue.pendingVisible(); }

    // The cover at exactly this size, or null. Counts as a use, for which to evict first.
    ArtPicturePtr cached(const std::string &key) override;
    // Whether what's held at this key is from before a recheck found other bytes. It's still what to draw until the new
    // one lands, but it needs asking for like a key that isn't held.
    bool isOutOfDate(const std::string &key) const override { return m_budget.isOutOfDate(key); }
    // The cover at another size, for a panel to scale until its own comes, or null. Counts as a use.
    ArtPicturePtr standIn(const std::string &cover, int pixels) override;
    // There's no image to draw for this cover: a load found none and the track was there, or the load said nothing
    // either way and the next try isn't due yet.
    bool hasNoImage(const std::string &cover) const override { return m_negatives.hasNoImage(cover, now()); }
    // Of those, the ones a load found none for, with nothing to wait for.
    bool hasConfirmedNoArt(const std::string &cover) const override { return m_negatives.isConfirmed(cover); }
    // Moves on when what's known about missing art is forgotten or the cache is cleared. Any thread.
    uint64_t generation() const override { return m_generation.load(std::memory_order_acquire); }

    // All images in memory, and everything that's on its way.
    void clear();
    // That, and empties the local store. The completion is on main. Nothing's held up while a large store is deleted.
    void clearStore(std::function<void()> done);
    // Answered on main, once the lane gets to it.
    void storeBytes(std::function<void(uint64_t bytes)> done);
    // Once a session: what's over the store's budget goes, oldest first. On the lane.
    void sweepStore();
    // Forgets every key with no image, so that covers missed because the volume wasn't there are retried on the next
    // draw.
    void volumeMounted();
    // The stored option Album colors, at each change of the settings. The one that turns it on clears the memory, so
    // the covers come back from the store with their washes (ArtWash.h).
    void setAlbumColorsWanted(bool wanted);

    // The probe's. Slots only while no load is out or queued.
    void setSlots(ArtLoadSlots slots);
    size_t loadsOut() const { return m_queue.startedCount() + m_readsOut; }  // And reads.
    // Drops what's queued and aborts the one running. How many are still out.
    int stopRechecks();

private:
    static constexpr size_t kMaxChangedTracksWalked = 2000;

    // The track and its abort, in its place in the gate for the length of a load or a recheck. The worker's task owns
    // this, so a worker stuck in a host call still has the abort it's reading.
    using Ticket = GateHeld<std::unique_ptr<ArtTrack>, QuitGate>;
    using TicketPtr = std::shared_ptr<Ticket>;
    // A load that's out, as main knows it. Weak: only the task owns the ticket, and a hop back to main never holds one.
    struct Running {
        uint64_t id;
        std::weak_ptr<Ticket> ticket;
    };
    struct RecheckPlace;
    // What a recheck goes on. The epoch is that of what asked for it.
    struct Recheck {
        std::string cover;
        TicketPtr ticket;
        ArtStored stored;
        uint64_t epoch = 0;
    };

    double now() const { return std::chrono::duration<double>(m_platform.clock->awake()).count(); }
    bool isFromBeforeAClear(uint64_t epoch) const { return epoch != m_clearEpoch.load(std::memory_order_acquire); }
    void sendAborts(std::vector<TicketPtr> tickets);
    std::vector<TicketPtr> takeRunning();
    void takeRunningRecheck(std::vector<TicketPtr> &into);
    void dropQueued();

    void pump();
    void startRead(const Queue::Start &start);
    void laneRead(const std::string &key, bool overscan, uint64_t generation, uint64_t epoch, const TicketPtr &ticket);
    void readCameBack(const std::string &key, const ArtPicturePtr &image, bool found, uint64_t generation);
    void startLoad(const Queue::Start &start);
    void runLoad(const std::string &key, uint64_t id, bool overscan, uint64_t generation, Ticket &ticket);
    void loadCameBack(const std::string &key, uint64_t id, const ArtPicturePtr &image, ArtDecision decision, uint64_t generation);
    bool hold(const std::string &key, const ArtPicturePtr &image);

    ArtStored laneStored(const std::string &cover);
    ArtDecision laneApply(const ArtAsked &asked, const std::string &cover, uint64_t generation);
    bool laneQueueRecheck(Recheck recheck, int limit);
    bool laneRecheckAgain(const std::string &cover, const TicketPtr &ticket, uint64_t epoch);
    void laneTracksChanged(const ArtChange &change, uint64_t epoch);
    void runRecheck(const Recheck &recheck);
    void recheckDecided(const std::string &cover, ArtDecision decision, uint64_t generation);

    const ArtPlatform m_platform;
    ArtStore &m_store;
    QuitGate &m_gate;
    const Changed m_changed;
    ArtFetcher m_fetcher;
    ArtLoadSlots m_slots;

    // By the budget: no surprise evictions, which could blank art that's on screen. The two always hold the same keys.
    std::unordered_map<std::string, ArtPicturePtr> m_images;
    ArtBudget m_budget;
    // Every size in those, smallest first, and how to reach a cover at any size. See artAddSize.
    std::vector<int> m_sizes;

    Queue m_queue;
    std::unordered_map<std::string, Running> m_loads;
    uint64_t m_nextLoadId = 0;
    uint64_t m_nextPanel = 0;
    size_t m_readsOut = 0;

    // Tracks with no image to draw, and those waiting to try again. The generation moves on when they're cleared: a load
    // begun before that knows what it knows from before the mount, so it doesn't get to put its key straight back, or
    // write it. Written on main, and read on the lane and on workers too.
    ArtNegatives m_negatives;
    std::atomic<uint64_t> m_generation{0};
    // How many clears there have been. A read and a change of tags take it when they're asked for, and hand it to any
    // recheck they queue. From an earlier one they're dropped, whatever they were doing and whether or not an abort
    // reached them: a clear stays gone. A recheck can't go by the generation for this, as it takes that when it starts,
    // so that it lives through a mount. A load carries none: it goes by the generation for what it writes and by m_loads
    // for what it delivers, and a clear moves the one and empties the other.
    std::atomic<uint64_t> m_clearEpoch{0};

    // The next four are the lane's. Covers rechecked this session, or fetched as they weren't in the store.
    std::unordered_set<std::string> m_checked;
    // Every cover read this session, checked or not, whatever has happened since: a mount or a clear empties m_checked, a
    // read with the queue full never gets in it, and a cover that's held isn't read again to get there. So this, and not
    // that, is what a change of tags goes by.
    std::unordered_set<std::string> m_coversRead;
    // Covers whose noArtSeen was set in this launch: it takes a not-found in another launch to lose an image.
    std::unordered_set<std::string> m_seenThisSession;
    // Covers with a recheck that hasn't started. Whatever asks now gets its answer from that one.
    std::unordered_set<std::string> m_rechecksWaiting;

    std::atomic<int> m_rechecksQueued{0};
    // The running recheck's ticket, for an abort at quit. One runs at a time.
    std::mutex m_recheckMutex;
    std::weak_ptr<Ticket> m_recheckRunning;

    // The store's lane, serial. Every call to the store is on it, and it never asks the host for art, so no volume can
    // hold it up. Hops from it to main hold no ticket.
    const std::shared_ptr<Lane> m_lane;
    std::shared_ptr<Lane> m_loadLane;
    // One at a time, and only while no load runs: loads share a wait, and what's on screen goes first.
    const std::shared_ptr<Lane> m_recheckLane;
};

}  // namespace art
JL_COMPONENT_END
