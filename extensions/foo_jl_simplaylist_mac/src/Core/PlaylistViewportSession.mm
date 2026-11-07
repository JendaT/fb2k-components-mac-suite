//
//  PlaylistViewportSession.mm
//  foo_simplaylist_mac
//
//  See PlaylistViewportSession.h.
//

#include "PlaylistViewportSession.h"

#include <algorithm>
#include <cmath>

namespace simplaylist {

std::optional<RestoreIntent> restoreIntentFor(const PlaylistRef &ref, size_t count, std::optional<size_t> center,
                                              const std::optional<ScrollAnchor> &anchor, std::optional<size_t> focus) {
    if (count == 0) return std::nullopt;

    RestoreIntent intent;
    intent.ref = ref;
    if (center) {
        intent.kind = RestoreIntent::Center;
        intent.index = std::min(*center, count - 1);
        return intent;
    }
    if (anchor) {
        intent.kind = RestoreIntent::Anchor;
        // Tracks may have gone since it was saved. The offset belonged to a row that isn't there.
        if (anchor->index >= count) {
            intent.index = count - 1;
        } else {
            intent.index = anchor->index;
            intent.offset = anchor->offset;
        }
        return intent;
    }
    intent.kind = RestoreIntent::FocusFallback;
    intent.index = (focus && *focus < count) ? *focus : 0;
    return intent;
}

size_t windowTracksAfter(double viewportHeight, double screenHeight, double rowHeight) {
    if (!(rowHeight > 0)) rowHeight = 1;
    const double points = std::max({viewportHeight * 2, screenHeight, kWindowFloorPoints});
    return (size_t)std::ceil(points / rowHeight);
}

bool openNeedsSecondRun(bool switching, bool centered, bool frameIsReal) {
    return switching && !centered && !frameIsReal;
}

OpenTransition classifyOpen(const std::optional<PlaylistRef> &current, const std::optional<PlaylistRef> &active,
                            bool currentExists, bool dragSession) {
    OpenTransition transition;
    transition.firstLoad = !current.has_value();
    transition.switching = active.has_value() && active != current;
    const bool dragSwitch = transition.switching && dragSession;
    transition.keepOutgoing = !transition.firstLoad && currentExists && !dragSwitch;
    return transition;
}

OpenPlan PlaylistViewportSession::planOpen(bool dragSession) {
    const std::optional<PlaylistRef> active = m_host.activePlaylist();
    const bool currentExists = m_current && m_host.exists(*m_current);

    OpenPlan plan;
    plan.transition = classifyOpen(m_current, active, currentExists, dragSession);
    plan.outgoing = m_current;
    plan.incoming = active;
    plan.captureViewport = plan.transition.keepOutgoing && established();
    plan.persistOutgoing = plan.transition.keepOutgoing && plan.transition.switching;

    // Gone for good: a restored or duplicated playlist gets a new ref.
    if (m_current && !currentExists) m_held.erase(*m_current);

    m_detection++;
    m_current = active;
    if (plan.transition.switching) m_intent = makeIntent(*active);
    if (!active || m_host.itemCount(*active) == 0) m_intent.reset();
    return plan;
}

std::optional<RestoreIntent> PlaylistViewportSession::makeIntent(const PlaylistRef &ref) {
    const std::optional<PendingCenter> pending = m_pendingCenter;
    m_pendingCenter.reset();  // one aimed elsewhere dies with the switch

    return restoreIntentFor(ref, m_host.itemCount(ref), pending && pending->ref == ref ? std::optional<size_t>(pending->index) : std::nullopt,
                            anchorFor(ref), m_host.focusItem(ref));
}

void PlaylistViewportSession::requestCenter(const PlaylistRef &ref, size_t index) {
    if (m_current == ref) {
        RestoreIntent intent;
        intent.ref = ref;
        intent.kind = RestoreIntent::Center;
        intent.index = index;
        m_intent = intent;
        return;
    }
    m_pendingCenter = PendingCenter{ref, index};
}

std::optional<ScrollAnchor> PlaylistViewportSession::anchorFor(const PlaylistRef &ref) {
    const auto held = m_held.find(ref);
    if (held != m_held.end()) return held->second;
    const std::optional<ScrollAnchor> stored = m_anchors.load(ref);
    if (stored) m_held[ref] = *stored;
    return stored;
}

void PlaylistViewportSession::keepAnchor(const PlaylistRef &ref, const ScrollAnchor &anchor) {
    m_held[ref] = anchor;
}

void PlaylistViewportSession::persistAnchor(const PlaylistRef &ref) {
    const auto held = m_held.find(ref);
    if (held != m_held.end()) m_anchors.save(ref, held->second);
}

void PlaylistViewportSession::persistCurrent(const std::optional<ScrollAnchor> &viewport) {
    if (!m_current) return;
    if (established() && viewport) keepAnchor(*m_current, *viewport);
    persistAnchor(*m_current);
}

}  // namespace simplaylist
