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
//  A key that hasn't started and that nobody wants any more is just gone. A key that has started and
//  that nobody wants any more comes back from setWanted or removePanel once, for the caller to abort.
//  If somebody wants it again before it comes back, the abort can't be recalled: an aborted load
//  stays in the lists of whoever wants it, and starts again. A key that got a real answer leaves
//  every list, whatever the answer was.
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

namespace simplaylist::art {

enum class ArtTier {
    Visible,   // In view
    Overscan,  // Within a screen of the view
};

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
    // others. Returns the started keys that nobody wants now, for the caller to abort.
    [[nodiscard]] std::vector<std::string> setWanted(PanelId panel, std::vector<Want> visible, std::vector<Want> overscan) {
        Panel &entry = panelFor(panel);
        entry.visible = std::move(visible);
        entry.overscan = std::move(overscan);
        return takeUnwantedStarted();
    }

    // A panel is closing. Other panels' keys are as they were, and those they share stay running.
    [[nodiscard]] std::vector<std::string> removePanel(PanelId panel) {
        m_panels.erase(std::remove_if(m_panels.begin(), m_panels.end(), [&](const Panel &p) { return p.id == panel; }),
                       m_panels.end());
        return takeUnwantedStarted();
    }

    // The next key to look for in the store, or nothing if all that's wanted has been looked for or
    // is out loading. In the order popNext has.
    std::optional<Start> popNextRead() {
        const std::optional<Start> next = firstWanted([this](const std::string &key) {
            return m_reads.count(key) == 0 && m_started.count(key) == 0;
        });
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

    // The next key to load, or nothing if all that's wanted has started or hasn't been looked for in
    // the store. It counts as started from here. Only rank decides between panels, so one with a long
    // list can't hold another's first key back, and a panel's own order always holds.
    std::optional<Start> popNext() {
        const std::optional<Start> next = firstWanted([this](const std::string &key) {
            const auto read = m_reads.find(key);
            return read != m_reads.end() && read->second == Read::Missed && m_started.count(key) == 0;
        });
        if (next) m_started[next->key] = false;
        return next;
    }

    // A started load has come back. With no answer, because it was aborted, whoever still wants the
    // key gets a new load. With one, even "none", nobody's asking any more.
    void finished(const std::string &key, bool answered) {
        m_started.erase(key);
        if (answered) {
            m_reads.erase(key);
            eraseEverywhere(key);
        } else if (!wantedByAnyone(key)) {
            m_reads.erase(key);
        }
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

    // Loads out, those aborted and not back yet included.
    size_t startedCount() const { return m_started.size(); }

    // Keys in view with no answer yet, whichever panel's and whether started or not. A load aborted
    // and not back isn't one, unless somebody wants it again.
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

    template <typename Eligible>
    std::optional<Start> firstWanted(Eligible eligible) const {
        for (const ArtTier tier : {ArtTier::Visible, ArtTier::Overscan}) {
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
        }
        return std::nullopt;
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

    bool wantedByAnyone(const std::string &key) const {
        for (const Panel &panel : m_panels) {
            if (contains(panel.visible, key) || contains(panel.overscan, key)) return true;
        }
        return false;
    }

    std::vector<std::string> takeUnwantedStarted() {
        // A read's answer about a key nobody wants would only go stale. One still out comes back.
        for (auto read = m_reads.begin(); read != m_reads.end();) {
            if (read->second == Read::Missed && m_started.count(read->first) == 0 && !wantedByAnyone(read->first)) {
                read = m_reads.erase(read);
            } else {
                ++read;
            }
        }
        std::vector<std::string> unwanted;
        for (auto &[key, abortSent] : m_started) {
            if (abortSent || wantedByAnyone(key)) continue;
            abortSent = true;
            unwanted.push_back(key);
        }
        return unwanted;
    }

    std::vector<Panel> m_panels;  // In the order they first asked
    std::unordered_map<std::string, bool> m_started;  // True once its abort has gone out
    std::unordered_map<std::string, Read> m_reads;    // Keys read, or being read, while they're wanted
};

}  // namespace simplaylist::art
