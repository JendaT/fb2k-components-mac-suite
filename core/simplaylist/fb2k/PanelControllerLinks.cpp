//
//  PanelControllerLinks.cpp
//
//  Links on artists, albums, years, genres and BPM: whether there are any, and where one leads.
//

#include "PanelControllerSides.h"

#include "SDKGuard.h"
#include "TagRead.h"
#include "TrackLinks.h"

JL_COMPONENT_BEGIN(simplaylist)

void PanelController::offerLinks() {
    const std::optional<PlaylistRef> &ref = m_session->current();
    const bool offered = ref && m_parts->browsing && m_parts->browsing->browsingOn();
    const bool browser = offered && m_host->roleOf(*ref) == PlaylistRole::Browser;
    if (offered == m_linksOffered && browser == m_showsBrowser) return;
    m_linksOffered = offered;
    m_showsBrowser = browser;
    m_links.offeredChanged(*m_list, m_edit);
}

void PanelController::endLinks() {
    m_links.cancel(*m_list, m_edit);
    if (m_tagRequest) answerTag(nullptr);
}

bool PanelController::browserVisible() {
    return showsBrowser() || showsBrowserOnScreen() || (m_parts->panels && m_parts->panels->browserOnScreen());
}

bool PanelController::linksLive() {
    bool live = false;
    runGuarded("Links", [&] {
        live = m_linksOffered && m_parts->browsing->browsingOn() && m_view->searchReachable(browserVisible());
    });
    return live;
}

metadb_handle_ptr PanelController::linkTrack(int64_t index) const {
    metadb_handle_ptr track;
    const std::optional<PlaylistRef> &current = m_session->current();
    const size_t playlist = current ? m_host->indexOf(*current) : SIZE_MAX;
    if (playlist != SIZE_MAX && index >= 0) playlist_manager::get()->playlist_get_item_handle(track, playlist, (t_size)index);
    return track;
}

std::string PanelController::ListSide::linkKey(BrowserLinks::LinkKind kind, int64_t index) {
    std::string key;
    runGuarded("Link key", [&] { key = linkTargetOf(kind, {}, c.linkTrack(index)).key; });
    return key;
}

std::vector<std::string> PanelController::ListSide::linkValues(BrowserLinks::LinkKind kind, int64_t index) {
    std::vector<std::string> values;
    if (kind == BrowserLinks::LinkKind::Genre) {
        runGuarded("Link values", [&] { values = tagTextsOf(c.linkTrack(index)).genres; });
    }
    return values;
}

void PanelController::ListSide::startTimer(double seconds) {
    c.m_linkTimer = c.executor().after(std::chrono::duration_cast<Millis>(std::chrono::duration<double>(std::max(seconds, 0.0))) + Millis(1),
                                       [panel = &c] { panel->m_links.timerFired(*panel->m_list, panel->m_edit, panel->now()); });
}

BrowserLinks::LinkKind PanelController::headingLink(IndexRange tracks) const {
    BrowserLinks::LinkKind kind = BrowserLinks::LinkKind::None;
    if (tracks.end - tracks.begin > BrowserLinks::kGroupLinkMaxTracks) return kind;
    runGuarded("Heading link", [&] {
        std::vector<LocalGroups::Fields> fields;
        fields.reserve(tracks.end - tracks.begin);
        for (size_t i = tracks.begin; i < tracks.end; i++) {
            const metadb_handle_ptr track = linkTrack((int64_t)i);
            if (track.is_empty()) return;   // the list has changed since: its reload asks again
            fields.push_back(linkFieldsOf(track));
        }
        kind = BrowserLinks::groupLink(fields);
    });
    return kind;
}

std::optional<search::TrackSource> PanelController::sourceOf(const std::string &location, uint32_t subsong,
                                                             const std::vector<SourceRelations::Relation> &asked) {
    return m_parts->search ? m_parts->search->sourceOfTrack(location, subsong, asked) : std::nullopt;
}

// A streamed track's artist and album are its own source's; a file's, and what a source doesn't answer for, the library's.
void PanelController::goToLink(const BrowserLinks::Link &link) {
    runGuarded("Link", [&] {
        const uint64_t list = m_listSerial;
        flush();
        if (!open() || m_listSerial != list) return;   // the click was on a track that isn't there now
        const metadb_handle_ptr track = linkTrack(link.index);
        const std::optional<SourceRelations::Relation> relation = BrowserLinks::linkRelation(link.kind);
        if (relation && track.is_valid()) {
            const std::optional<search::TrackSource> source = sourceOf(track->get_path(), track->get_subsong_index(), {*relation});
            if (source && source->ready()) {
                navigate(wayToSource(source->provider, *relation, track, true));
                return;
            }
        }
        navigate(wayTo(link.kind, link.value, track));
    });
}

void PanelController::navigate(BrowserLinks::Navigation go) {
    go.fromBrowserPanel = showsBrowser();
    if (go.location.empty() || (go.provider.empty() && go.target.key.empty()) || !m_view->navigate(go, browserVisible())) m_view->beep();
}

JL_COMPONENT_END
