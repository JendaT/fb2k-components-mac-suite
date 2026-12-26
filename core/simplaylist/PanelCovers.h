//
//  PanelCovers.h
//  foo_simplaylist_mac
//
//  What a panel asks the covers of the whole process for (ArtCacheEngine.h), what each group shows meanwhile, and when an
//  answer redraws the panel. A draw works the plan out first, with prepare: the groups in view, then those near it. It
//  then only looks up. The component's docs/ART_LOADING.md has the whole of it.
//
//  Main thread. No SDK. Tested by tests/PanelCoversTests.cpp.
//

#pragma once

#include "ArtHost.h"
#include "ArtRequestQueue.h"
#include "ArtSize.h"
#include "PlaylistHost.h"
#include "QuitGate.h"
#include "SharedList.h"
#include "common/Executor.h"

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_set>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

// The covers of the whole process, as a panel uses them. ArtCacheEngine has what each means.
class CoverSource {
public:
    using Want = ArtRequestQueue<std::shared_ptr<const ArtJob>>::Want;

    virtual ~CoverSource() = default;
    virtual uint64_t newPanel() = 0;
    virtual void setWanted(uint64_t panel, std::vector<Want> visible, std::vector<Want> overscan) = 0;
    virtual void removePanel(uint64_t panel) = 0;
    virtual bool isWanted(uint64_t panel, const std::string &key) const = 0;
    virtual ArtPicturePtr cached(const std::string &key) = 0;
    virtual bool isOutOfDate(const std::string &key) const = 0;
    virtual ArtPicturePtr standIn(const std::string &cover, int pixels) = 0;
    virtual bool hasNoImage(const std::string &cover) const = 0;
    virtual bool hasConfirmedNoArt(const std::string &cover) const = 0;
    virtual uint64_t generation() const = 0;
};

// No art is asked for on these: each group in view would go out to a server or spin up a disc.
bool isRemotePath(std::string_view path);

struct CoverTrack {
    std::string path;
    uint32_t subsong = 0;
    std::function<std::shared_ptr<const ArtJob>()> job;  // only for one that's asked for
};

// The panel, as its covers need it.
class CoverView {
public:
    virtual ~CoverView() = default;
    virtual std::optional<PlaylistRef> onScreen() const = 0;
    virtual bool restorePending() const = 0;  // the rows aren't at their place yet
    // The host's number for the playlist on screen, while that's the one the panel is to show.
    virtual std::optional<size_t> playlist() const = 0;
    virtual std::optional<CoverTrack> track(size_t playlist, size_t index) const = 0;
    virtual int pixels() const = 0;
    virtual void prepare() = 0;          // comes back with PanelCovers::prepare, for what's in view now
    virtual void redraw() = 0;           // all of it
    virtual bool redrawCovers() = 0;     // the covers in view. False: nothing is in view, as in a hidden panel
    virtual void markOutsideView() = 0;  // covers that may be painted past the view draw again when they come back
};

class PanelCovers {
public:
    // All of it outlives this, the source and the executor also a hop to main.
    struct Host {
        CoverView &view;
        CoverSource &source;
        Executor &executor;
        const Clock &clock;
        const QuitGate &gate;
    };
    explicit PanelCovers(Host host) : m_host(host) {}
    ~PanelCovers() { close(); }
    PanelCovers(const PanelCovers &) = delete;
    PanelCovers &operator=(const PanelCovers &) = delete;

    // A draw, before it looks anything up. starts: each group's first track. layoutGeneration: moves on with the rows.
    void prepare(IndexRange groups, IndexRange visible, const SharedList<int64_t> &starts, uint64_t layoutGeneration);

    struct Shown {
        ArtPicturePtr picture;
        bool placeholder = false;  // one is on its way, and there is none to show meanwhile
    };
    // Memory only, by the first track of its group.
    Shown shown(int64_t track);

    // An answer came for this cover, named as decodeLikeNSString has it; none: anything may be known anew.
    void answered(const std::optional<std::string> &name);
    // Asks for nothing until the next plan. What hadn't started for this panel is gone, and what has runs on.
    void withdraw();
    // The panel asks for nothing any more, and its place in the source is given up.
    void close();

    // The probe's.
    struct Known {
        bool held = false, none = false;  // neither: no answer yet
    };
    Known known(int64_t track) const;
    bool isPlanStale() const { return m_stale; }
    bool isSizeHolding() const { return m_sizeHold.holding(); }
    bool isRedrawScheduled() const { return static_cast<bool>(m_redraw); }

private:
    // What a plan was worked out from. It holds until one of these changes. Most draws change none.
    struct Inputs {
        std::optional<PlaylistRef> playlist;
        uint64_t layoutGeneration = 0;
        uint64_t sourceGeneration = 0;
        int pixels = 0;
        IndexRange groups, visible;

        bool operator==(const Inputs &) const = default;
    };

    bool sizeIsHolding(int pixels);
    void redrawNow();

    const Host m_host;
    uint64_t m_panel = 0;  // 0 until it first asks
    std::optional<Inputs> m_plan;
    std::unordered_set<std::string> m_visibleNames;  // in view at that plan, whether they needed a load or not
    bool m_stale = false;   // a draw found a key neither held nor wanted, so a new plan is on its way
    bool m_closed = false;
    ArtSizeHold m_sizeHold;
    TimerToken m_sizeHeld, m_redraw;
    LifeToken m_life;
};

}  // namespace art
JL_COMPONENT_END
