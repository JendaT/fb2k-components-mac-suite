//
//  ArtRequestQueue.h
//  foo_simplaylist_mac
//
//  Which covers to load next, for every panel at once. The art cache is one for the process, so one
//  plan would let a panel cancel what another has on screen. So each panel has its own wanted keys,
//  and the queue schedules their union: everything in view before anything that's only near the
//  view, and each panel's keys in that panel's order, panels taking turns.
//
//  A key goes to the local store first, and to a load only if the store has nothing. Reads have a
//  queue position of their own, so a load that's stuck holds no read up: a load can wait for the
//  network, and a read can't.
//
//  The queue also says how many loads go out (ArtLoadSlots): no more than a total, and of those no more
//  than so many for keys no panel has in view, so overscan, or a load whose key has left the view, can't
//  take every slot from a new view.
//
//  A key that hasn't started and that nobody wants any more is just gone. One that has started runs to
//  its end, as what it finds is kept for next time, and an abort can't cut a kernel wait anyway. A key
//  that got an answer leaves every list, whatever the answer was.
//
//  A load is by the cover and not by the size, as the store holds one copy of it. So one cover has one
//  load out, whatever sizes are wanted. Another size that finds nothing in the store waits for that load,
//  and is read again once it's back.
//
//  It holds no images, and doesn't know what's in memory: a caller passes only what it wants loaded.
//  Payload is what a load needs, which it gets back on starting. A want holds its copy until the key
//  leaves the lists.
//
//  No locking: the caller has one thread. No I/O and no SDK.
//

#pragma once

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include "ArtSize.h"
#include "common/Base.h"

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

enum class ArtTier {
    Visible,   // In view
    Overscan,  // Within a screen of the view
};

// How many loads go out at once, and how many loads for keys no panel has in view (started near the view, or whose
// key has left it while they run: background) hold further overscan back. A key in view takes any free slot. Not a
// cap on background: a load whose key leaves the view keeps its slot to its end (D64).
struct ArtLoadSlots {
    size_t total;
    size_t background;  // overscan starts only while fewer loads than this are background
};

// Eight at once. Overscan starts only once everything in view has, and only while fewer than four loads are
// background, so overscan alone never holds more than four and a new view has four free whenever only overscan runs.
// A load for a view that's been left runs to its end and counts as background, so all eight can be background: after
// a far flick they can hold every slot for up to one fetch. A cover's fetch is round trips more than bandwidth: up to
// five at once measured no slower each than one, and eight halves the waves of a cold Grid view
// (code-reviews/2026-11-05-v2/grid-art-design.md, D242). AlbumArtCache's pumpLoads and its load queue's width go by
// this; ArtRequestQueueTests reads it.
inline constexpr ArtLoadSlots kArtLoadSlots{8, 4};
static_assert(kArtLoadSlots.background < kArtLoadSlots.total, "overscan alone must leave a new view's keys a free slot");

template <typename Payload>
class ArtRequestQueue {
public:
    using PanelId = uint64_t;

    struct Want {
        std::string key;
        Payload payload;
    };

    struct Start {
        std::string key;
        Payload payload;
        ArtTier tier;
    };

    // Replaces what this panel wants, in the order it wants it. A panel that's new goes after the
    // others.
    void setWanted(PanelId panel, std::vector<Want> visible, std::vector<Want> overscan) {
        Panel &entry = panelFor(panel);
        entry.visible = std::move(visible);
        entry.overscan = std::move(overscan);
        forgetUnwantedMisses();
    }

    // A panel is closing. Other panels' keys are as they were.
    void removePanel(PanelId panel) {
        m_panels.erase(std::remove_if(m_panels.begin(), m_panels.end(), [&](const Panel &p) { return p.id == panel; }),
                       m_panels.end());
        forgetUnwantedMisses();
    }

    // The next key to look for in the store, or nothing if all that's wanted has been looked for or
    // is out loading. In the order popNext has.
    std::optional<Start> popNextRead() {
        const auto unread = [this](const std::string &key) { return m_reads.count(key) == 0 && m_started.count(key) == 0; };
        std::optional<Start> next = firstWanted(ArtTier::Visible, unread);
        if (!next) next = firstWanted(ArtTier::Overscan, unread);
        if (next) m_reads[next->key] = Read::Reading;
        return next;
    }

    // A read has come back. An entry found is an answer, and nobody's asking any more. Nothing found
    // makes the key one to load, if somebody still wants it. A read from before a clear finds nothing
    // to change here.
    void readFinished(const std::string &key, bool found) {
        const auto read = m_reads.find(key);
        if (read == m_reads.end()) return;
        if (found) {
            m_reads.erase(read);
            eraseEverywhere(key);
        } else if (wantedByAnyone(key)) {
            read->second = Read::Missed;
        } else {
            m_reads.erase(read);
        }
    }

    // What this read found no longer holds, so a key still wanted is read again.
    void readDropped(const std::string &key) { m_reads.erase(key); }

    // The next key to load, or nothing if all that's wanted has started, hasn't been looked for in the
    // store, or has its cover out loading at another size. It counts as started from here. Only rank
    // decides between panels, so one with a long list can't hold another's first key back, and a panel's
    // own order always holds. No slots: the caller counts them, with startedCount.
    std::optional<Start> popNext() {
        const auto loadable = [this](const std::string &key) { return isLoadable(key); };
        std::optional<Start> next = firstWanted(ArtTier::Visible, loadable);
        if (!next) next = firstWanted(ArtTier::Overscan, loadable);
        if (next) m_started.insert(next->key);
        return next;
    }

    // The same, within the slots: nothing once slots.total loads are out, a key in view in any slot that's
    // free, and a key near the view only while fewer than slots.background loads are background.
    std::optional<Start> popNext(const ArtLoadSlots &slots) {
        if (m_started.size() >= slots.total) return std::nullopt;
        const auto loadable = [this](const std::string &key) { return isLoadable(key); };
        std::optional<Start> next = firstWanted(ArtTier::Visible, loadable);
        if (!next && backgroundCount() < slots.background) next = firstWanted(ArtTier::Overscan, loadable);
        if (next) m_started.insert(next->key);
        return next;
    }

    // Loads out that no panel wants in view: started near the view, or their key has left it since. Asked
    // again at each pump, so one a scroll brings into view counts as in view from then on.
    size_t backgroundCount() const {
        return (size_t)std::count_if(m_started.begin(), m_started.end(),
                                     [this](const std::string &key) { return !isWantedVisible(key); });
    }

    // A started load has come back with an image, so nobody's asking any more. The store has it now, so
    // the same cover at another size goes back to be read. If the store refused it that read misses, and
    // a load is the only way left to the pixels.
    void finished(const std::string &key) {
        m_started.erase(key);
        m_reads.erase(key);
        eraseEverywhere(key);
        for (auto read = m_reads.begin(); read != m_reads.end();) {
            if (read->second == Read::Missed && artKeyCover(read->first) == artKeyCover(key)) {
                read = m_reads.erase(read);
            } else {
                ++read;
            }
        }
    }

    // A started load has come back with no image, which goes for every size. Nobody's asking about the
    // cover any more, and another fetch has nothing to add. A read of another size that's still out
    // comes back to nobody wanting it.
    void finishedWithNoImage(const std::string &key) {
        const std::string cover(artKeyCover(key));
        m_started.erase(key);
        m_reads.erase(key);
        for (Panel &panel : m_panels) {
            eraseCover(panel.visible, cover);
            eraseCover(panel.overscan, cover);
        }
        forgetUnwantedMisses();
    }

    // Everything goes, panels included.
    void clear() {
        m_panels.clear();
        m_started.clear();
        m_reads.clear();
    }

    bool isWanted(PanelId panel, const std::string &key) const {
        for (const Panel &entry : m_panels) {
            if (entry.id == panel) return contains(entry.visible, key) || contains(entry.overscan, key);
        }
        return false;
    }

    bool isWantedVisible(const std::string &key) const {
        for (const Panel &panel : m_panels) {
            if (contains(panel.visible, key)) return true;
        }
        return false;
    }

    // Loads out, those nobody wants any more included.
    size_t startedCount() const { return m_started.size(); }

    // Keys in view with no answer yet, whichever panel's and whether started or not.
    size_t pendingVisible() const {
        std::unordered_set<std::string> keys;
        for (const Panel &panel : m_panels) {
            for (const Want &want : panel.visible) keys.insert(want.key);
        }
        return keys.size();
    }

private:
    struct Panel {
        PanelId id;
        std::vector<Want> visible;
        std::vector<Want> overscan;

        const std::vector<Want> &list(ArtTier tier) const { return tier == ArtTier::Visible ? visible : overscan; }
    };

    enum class Read {
        Reading,  // Out on the store's lane
        Missed,   // The store had nothing, so it's one to load
    };

    // The first eligible key of this tier, panels taking turns by rank.
    template <typename Eligible>
    std::optional<Start> firstWanted(ArtTier tier, Eligible eligible) const {
        size_t longest = 0;
        for (const Panel &panel : m_panels) longest = std::max(longest, panel.list(tier).size());
        for (size_t rank = 0; rank < longest; rank++) {
            for (const Panel &panel : m_panels) {
                const std::vector<Want> &list = panel.list(tier);
                if (rank >= list.size()) continue;
                const Want &want = list[rank];
                if (eligible(want.key)) return Start{want.key, want.payload, tier};
            }
        }
        return std::nullopt;
    }

    // Found missing in the store, not started, and no other size of its cover out loading.
    bool isLoadable(const std::string &key) const {
        const auto read = m_reads.find(key);
        return read != m_reads.end() && read->second == Read::Missed && m_started.count(key) == 0 && !coverIsOut(key);
    }

    void eraseEverywhere(const std::string &key) {
        for (Panel &panel : m_panels) {
            eraseKey(panel.visible, key);
            eraseKey(panel.overscan, key);
        }
    }

    Panel &panelFor(PanelId id) {
        for (Panel &panel : m_panels) {
            if (panel.id == id) return panel;
        }
        m_panels.push_back(Panel{id, {}, {}});
        return m_panels.back();
    }

    static bool contains(const std::vector<Want> &list, const std::string &key) {
        return std::any_of(list.begin(), list.end(), [&](const Want &want) { return want.key == key; });
    }

    static void eraseKey(std::vector<Want> &list, const std::string &key) {
        list.erase(std::remove_if(list.begin(), list.end(), [&](const Want &want) { return want.key == key; }), list.end());
    }

    static void eraseCover(std::vector<Want> &list, std::string_view cover) {
        list.erase(std::remove_if(list.begin(), list.end(), [&](const Want &want) { return artKeyCover(want.key) == cover; }), list.end());
    }

    // There are only as many of these as there are slots.
    bool coverIsOut(const std::string &key) const {
        const std::string_view cover = artKeyCover(key);
        return std::any_of(m_started.begin(), m_started.end(), [&](const std::string &started) { return artKeyCover(started) == cover; });
    }

    bool wantedByAnyone(const std::string &key) const {
        for (const Panel &panel : m_panels) {
            if (contains(panel.visible, key) || contains(panel.overscan, key)) return true;
        }
        return false;
    }

    // A read's answer about a key nobody wants would only go stale. One still out comes back.
    void forgetUnwantedMisses() {
        for (auto read = m_reads.begin(); read != m_reads.end();) {
            if (read->second == Read::Missed && m_started.count(read->first) == 0 && !wantedByAnyone(read->first)) {
                read = m_reads.erase(read);
            } else {
                ++read;
            }
        }
    }

    std::vector<Panel> m_panels;  // In the order they first asked
    std::unordered_set<std::string> m_started;
    std::unordered_map<std::string, Read> m_reads;    // Keys read, or being read, while they're wanted
};

}  // namespace art
JL_COMPONENT_END
