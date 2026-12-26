//
//  ProfileLayouts.h
//  foo_simplaylist_mac
//
//  The process's layout cache on <profile>/simplaylist_layout/ (CachedLayouts.h), what the host's callbacks say of the
//  lists it holds, and the once-a-session sweep of what deleted playlists left behind.
//

#pragma once

#include "simplaylist/CachedLayouts.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "simplaylist/QuitGate.h"
#include "simplaylist/ShowHold.h"

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>

JL_COMPONENT_BEGIN(simplaylist)

// Main thread. Make it once and never delete it: a write can outlast on_quit's wait.
class ProfileLayouts {
public:
    struct Host {
        QuitGate &gate;
        std::shared_ptr<Files> files;
        std::shared_ptr<Executor> executor;
        std::shared_ptr<Clock> clock;
        std::function<void(const PlaylistRef &ref)> edited;   // an item event on a playlist, once there's a store
        std::function<void()> sweepArt;                       // with the sweep
    };
    explicit ProfileLayouts(Host host) : m_host(std::move(host)) {}
    ProfileLayouts(const ProfileLayouts &) = delete;
    ProfileLayouts &operator=(const ProfileLayouts &) = delete;

    // Made at first use.
    CachedLayouts &store();
    static std::string directory();
    static std::string artDirectory();

    // The process's metadb epoch (speed design 8.5, S21). It moves on every on_changed_sorted, whatever tracks
    // it names, from a display hook too, and whether or not a panel exists. An entry put at the epoch that's
    // current, with no mark newer than the read its put went by, is clean: every change the host has reported
    // since that read is an item event, which marks it with a later sequence (CachedLayouts::markSequence),
    // or a metadb change, which moved this. What the host doesn't report is the gap: docs/DEVLOG.md, S21.
    // Starts at 1, so kNoMetadbEpoch is never current.
    uint64_t metadbEpoch() const { return m_metadbEpoch; }
    void advanceMetadbEpoch() { m_metadbEpoch++; }

    // An item event on the playlist with this number, from inside the host's callback, where the number is
    // good: marks it in the store, by GUID at once, held or not. Every playlist, the active one too. Nothing
    // with no store yet: a panel makes it before it first takes a list, so no put can have read before a mark
    // that's lost, and an entry read from a file later is never clean. A background build of it stops (N1).
    void markDirty(size_t playlist);
    // An added, removed or replaced event, from inside the host's callback: markDirty's mark, and the playlist's set mark
    // (ShowHold.h's SetMarks, S43), which a reorder or a modified event leaves as it is. The set mark is kept with or
    // without a store, and in mode 0 too, so one check after Browsing was off sees what changed then.
    void markItems(size_t playlist);
    // The playlist's set mark now; 0 with no such event this session.
    uint64_t setMark(const PlaylistRef &ref) const { return m_setMarks.of(ref); }

    // W18b, for the role band's memo (RoleListMemo.h), neither of which makes the store: the store's mark sequence now,
    // none while there's no store; and whether ref has been marked after sequence, true ("can't tell") with no store. With no
    // store no mark is made (markDirty), so an entry is only made once marks are kept.
    std::optional<uint64_t> markSequenceIfStore() const;
    bool markedSince(const PlaylistRef &ref, uint64_t sequence) const;

    // For on_quit, after the gate has closed and the panels have saved. Does nothing if no panel ever used the store.
    void flushForQuit();

    // Once a session: 30 s from the first call, on main, deletes the anchor rows and layout files of
    // playlists that no longer exist. Not sooner, and not at all if the host lists no playlists, so a
    // playlist manager still loading can't cost everyone's positions. v1 anchor rows aren't touched.
    // Then every group cache row 1.6.x left (SchemaRunner.h, sweepV1GroupCaches), in one
    // transaction, whatever playlists the host lists. The art store's own sweep goes along.
    void scheduleSweep();

private:
    void sweep();
    void sweepV1Rows();
    void markRef(const PlaylistRef &ref);

    const Host m_host;
    std::unique_ptr<CachedLayouts> m_store;
    uint64_t m_metadbEpoch = 1;
    SetMarks m_setMarks;
    TimerToken m_sweep;
    bool m_sweepScheduled = false;
};

// The store and the epoch above, as a panel's PlaylistViewportSession asks for them. Each call goes to store(), which makes
// it at first use. Main thread.
class ProfileLayoutStore : public LayoutStore {
public:
    explicit ProfileLayoutStore(ProfileLayouts &layouts) : m_layouts(layouts) {}

    std::optional<LayoutHit> lookup(const PlaylistRef &ref, const std::string &specKey, size_t itemCount, uint64_t epoch) override {
        return m_layouts.store().lookup(ref, specKey, itemCount, epoch);
    }
    std::optional<double> staleAverageGroupSize(const PlaylistRef &ref) override {
        return m_layouts.store().staleAverageGroupSize(ref);
    }
    void put(const PlaylistRef &ref, GroupLayoutPtr full, uint64_t validatedEpoch, uint64_t readMarks) override {
        m_layouts.store().put(ref, std::move(full), validatedEpoch, readMarks);
    }
    void saveIfNeeded(const PlaylistRef &ref) override { m_layouts.store().saveIfNeeded(ref); }
    uint64_t markSequence() override { return m_layouts.store().markSequence(); }
    bool markedSince(const PlaylistRef &ref, uint64_t sequence) override { return m_layouts.store().markedSince(ref, sequence); }
    uint64_t metadbEpoch() override { return m_layouts.metadbEpoch(); }

private:
    ProfileLayouts &m_layouts;
};

JL_COMPONENT_END
