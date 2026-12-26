//
//  PanelCovers.cpp
//  foo_simplaylist_mac
//

#include "PanelCovers.h"

#include "ArtStore.h"
#include "OpenPathMarks.h"
#include "common/Text.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

namespace {

constexpr Millis kRedrawBatch{16};

std::string coverOf(const CoverTrack &track) { return artStoreKey(track.path.c_str(), track.subsong); }

}  // namespace

bool isRemotePath(std::string_view path) {
    for (const std::string_view scheme : {"http://", "https://", "ftp://", "cdda://", "mms://", "rtsp://"}) {
        if (path.starts_with(scheme)) return true;
    }
    return false;
}

// What needs loading was asked for in prepare, which comes first in the same draw. A key that isn't wanted here anyway is
// one that has lapsed since, such as a retry that's due or an image that's been evicted, or a track swapped under the same
// number. It gets a new plan after this draw, with nothing for that to draw, so this can't loop.
//
// The cover at another size stands in for one at the right size, so a change of size doesn't blink. One from before its
// track changed stands in for its own new image in the same way.
PanelCovers::Shown PanelCovers::shown(int64_t index) {
    if (index < 0) return {};
    const std::optional<size_t> playlist = m_host.view.playlist();
    if (!playlist) return {};
    const std::optional<CoverTrack> track = m_host.view.track(*playlist, static_cast<size_t>(index));
    if (!track || isRemotePath(track->path)) return {};
    // No plan asks for a path that isn't UTF-8, as an answer couldn't be announced.
    if (!text::decodeLikeNSString(track->path)) return {};

    CoverSource &source = m_host.source;
    const int pixels = m_host.view.pixels();
    const std::string cover = coverOf(*track);
    const std::string key = artSizeKey(cover, pixels);
    ArtPicturePtr cached = source.cached(key);
    if (cached && !source.isOutOfDate(key)) return {std::move(cached)};

    // Ahead of the walk over every size, as this is per draw. For one known to have none, there's nothing to find at
    // another size. One only waiting for its next try still shows what it has at another size.
    if (source.hasNoImage(cover)) {
        if (cached || source.hasConfirmedNoArt(cover)) return {std::move(cached)};
        return {source.standIn(cover, pixels)};
    }

    // A size that's still changing isn't owed anything yet.
    if (!m_stale && !m_closed && !m_sizeHold.holding() && !m_host.gate.isShuttingDown() && !source.isWanted(m_panel, key)) {
        m_stale = true;
        // A restore pending asks when it ends.
        if (!m_host.view.restorePending()) m_host.executor.postMain(m_life.guard([this] { m_host.view.prepare(); }));
    }

    if (!cached) cached = source.standIn(cover, pixels);
    const bool placeholder = !cached;
    return {std::move(cached), placeholder};
}

void PanelCovers::prepare(IndexRange groups, IndexRange visible, const SharedList<int64_t> &starts, uint64_t layoutGeneration) {
    if (m_closed || m_host.gate.isShuttingDown()) return;

    const int pixels = m_host.view.pixels();
    if (sizeIsHolding(pixels)) return;

    // Until a restore has run, this is the wrong place in the list, and its art isn't what's wanted.
    if (m_host.view.restorePending()) return;

    CoverSource &source = m_host.source;
    Inputs inputs{m_host.view.onScreen(), layoutGeneration, source.generation(), pixels, groups, visible};
    if (!m_stale && m_plan == inputs) return;

    // Nothing to work from until the rebuild that's on its way.
    std::optional<size_t> playlist;
    if (groups.end > groups.begin && !(playlist = m_host.view.playlist())) return;

    SPL_BEGIN(art_plan);
    std::vector<CoverSource::Want> inView, nearby;
    std::unordered_set<std::string> names;
    const auto ask = [&](size_t group, std::vector<CoverSource::Want> &list, bool isInView) {
        if (!playlist || group >= starts.size()) return;
        const std::optional<CoverTrack> track = m_host.view.track(*playlist, static_cast<size_t>(starts[group]));
        if (!track || isRemotePath(track->path)) return;
        const std::string cover = coverOf(*track);
        std::optional<std::string> name = text::decodeLikeNSString(cover);
        if (!name) return;
        if (isInView) names.insert(std::move(*name));
        std::string key = artSizeKey(cover, pixels);
        const bool held = source.cached(key) && !source.isOutOfDate(key);
        if (held || source.hasNoImage(cover)) return;
        list.push_back({std::move(key), track->job()});
    };

    for (size_t g = visible.begin; g < visible.end; g++) ask(g, inView, true);
    // Below first, as that's the way a list is read. Then above, nearest first.
    for (size_t g = visible.end; g < groups.end; g++) ask(g, nearby, false);
    for (size_t g = visible.begin; g > groups.begin; g--) ask(g - 1, nearby, false);

    [[maybe_unused]] const auto inViewCount = static_cast<int32_t>(inView.size());
    [[maybe_unused]] const auto nearCount = static_cast<int32_t>(nearby.size());
    if (m_panel == 0) m_panel = source.newPanel();
    source.setWanted(m_panel, std::move(inView), std::move(nearby));
    m_plan = std::move(inputs);
    m_visibleNames = std::move(names);
    m_stale = false;
    SPL_END(art_plan, inViewCount, nearCount);
}

// Every draw comes through here first, so this is where a change of size is seen. While it's holding the panel asks for
// nothing, and draws what any other size has. Once it has held, one redraw makes the plan: it's what brings a draw after
// the last step of a slider, as nothing else would.
bool PanelCovers::sizeIsHolding(int pixels) {
    const double left = m_sizeHold.draw(pixels, std::chrono::duration<double>(m_host.clock.awake()).count());
    if (left <= 0) return false;
    if (m_plan) withdraw();
    // Up, so that it has held by then.
    m_sizeHeld = m_host.executor.after(Millis(static_cast<int64_t>(std::ceil(left * 1000))), [this] {
        m_sizeHeld.reset();
        m_host.view.redraw();
    });
    return true;
}

void PanelCovers::withdraw() {
    m_plan.reset();
    m_visibleNames.clear();
    m_stale = false;
    if (m_panel != 0) m_host.source.setWanted(m_panel, {}, {});
}

void PanelCovers::close() {
    m_closed = true;
    const uint64_t panel = std::exchange(m_panel, 0);
    if (panel == 0) return;
    // A panel can be let go of on any thread.
    CoverSource &source = m_host.source;
    if (m_host.executor.onMain()) {
        source.removePanel(panel);
    } else {
        m_host.executor.postMain([&source, panel] { source.removePanel(panel); });
    }
}

// A cover not in view draws nothing now. It may be on rows that were painted past the view, which have used up their mark,
// so what's outside the view is marked again and it shows when they come back. One this panel is showing may stand in for
// another size. With no name, there's a new plan to work out, which takes a draw, and any draw of the column looks up all
// it has in view.
void PanelCovers::answered(const std::optional<std::string> &name) {
    m_host.view.markOutsideView();
    if (name && !m_visibleNames.contains(*name)) return;
    if (m_redraw) return;
    // Batches what lands together.
    m_redraw = m_host.executor.after(kRedrawBatch, [this] { redrawNow(); });
}

void PanelCovers::redrawNow() {
    m_redraw.reset();
    const bool any = m_host.view.redrawCovers();
    SPL_MARK(art_redraw, any ? 1 : 0);
    // A hidden view has nothing in view, so that marked nothing, and coming back brings no draw of its own. All of its
    // column is outside the view, so answered has it marked, and it draws once when the panel's back. Not for a panel
    // hidden since that answer, whose part in view wasn't outside it then, so that's marked here.
    if (!any) m_host.view.markOutsideView();
}

// By what a draw does: see shown.
PanelCovers::Known PanelCovers::known(int64_t index) const {
    const std::optional<size_t> playlist = m_host.view.playlist();
    if (index < 0 || !playlist) return {};
    const std::optional<CoverTrack> track = m_host.view.track(*playlist, static_cast<size_t>(index));
    if (!track) return {};
    // No plan asks for these, and a draw has nothing else for them.
    if (isRemotePath(track->path) || !text::decodeLikeNSString(track->path)) return {.none = true};
    CoverSource &source = m_host.source;
    const int pixels = m_host.view.pixels();
    const std::string cover = coverOf(*track);
    if (source.cached(artSizeKey(cover, pixels)) || (!source.hasConfirmedNoArt(cover) && source.standIn(cover, pixels))) {
        return {.held = true};
    }
    return {.none = source.hasNoImage(cover)};
}

}  // namespace art
JL_COMPONENT_END
