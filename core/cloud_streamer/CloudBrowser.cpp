//
//  CloudBrowser.cpp
//  cloud_streamer
//

#include "cloud_streamer/CloudBrowser.h"
#include "cloud_streamer/CloudTrackSeeder.h"
#include "common/Text.h"

JL_COMPONENT_BEGIN(cloud_streamer)

CloudBrowser::CloudBrowser(CloudStreamer& cloud, BrowserHost& host) : m_cloud(cloud), m_host(host) {
    const std::int64_t saved = host.savedSite();
    if (saved >= 0 && saved < std::ssize(kSites)) m_site = static_cast<SearchSite>(saved);
}

CloudBrowser::~CloudBrowser() { drop(); }

void CloudBrowser::drop() {
    if (m_job) m_job->cancel();
    m_job = nullptr;
}

void CloudBrowser::open() {
    m_host.siteChanged();
    m_host.stateChanged();
    const std::string last = m_host.savedSearch();
    if (last.empty()) return;
    m_host.setSearchText(last);
    search(last);
}

std::string CloudBrowser::query() const { return std::string(text::trim(m_host.searchText())); }

void CloudBrowser::setState(State state) {
    m_state = state;
    m_host.stateChanged();
}

void CloudBrowser::clearRows() {
    m_rows.clear();
    m_host.rowsChanged();
}

std::string CloudBrowser::statusText() const {
    switch (m_state) {
        case State::Empty: return "Enter a search term";
        case State::Searching: return "Searching...";
        case State::Results: return std::to_string(m_rows.size()) + (m_rows.size() == 1 ? " result" : " results");
        case State::NoResults: return "No results found";
        case State::Error: return m_error;
    }
    return "";
}

std::string CloudBrowser::placeholder() const {
    return std::string("Search ") + kSites[static_cast<std::size_t>(m_site)] + "...";
}

void CloudBrowser::setSite(SearchSite site) {
    m_site = site;
    m_host.saveSite(static_cast<std::int64_t>(site));
    m_host.siteChanged();
    clearRows();
    setState(State::Empty);
    const std::string now = query();
    if (!now.empty()) search(now);
}

// A search that runs isn't cancelled by an empty field: its rows still come.
void CloudBrowser::typed() {
    m_typing.reset();
    if (query().empty()) {
        setState(State::Empty);
        clearRows();
        return;
    }
    m_typing = m_cloud.executor->after(
        kTypingDelay, [this, held = m_host.untilTyped()] { search(query()); }, WhileTracking::Wait);
}

void CloudBrowser::submit() { search(query()); }

void CloudBrowser::buttonPressed() {
    if (searching()) {
        cancel();
    } else {
        submit();
    }
}

void CloudBrowser::search(const std::string& query) {
    m_typing.reset();
    if (query.empty()) {
        setState(State::Empty);
        clearRows();
        return;
    }
    m_host.saveSearch(query);
    drop();
    setState(State::Searching);                                    // the old rows stay until an answer comes
    m_job = m_cloud.searches.start(query, m_site, SearchClient::Browser, kMaxResults, kTimeoutSeconds,
                                   m_life.guard([this](const SearchOutcome& outcome) { ended(outcome); }));
}

void CloudBrowser::ended(const SearchOutcome& outcome) {
    if (outcome.cancelled()) return;
    // Only the panel's current job can finish uncancelled.
    m_job = nullptr;
    if (outcome.error != JLCloudError::None) {
        m_error = outcome.message;
        setState(State::Error);
    } else {
        m_rows = outcome.tracks;
        setState(m_rows.empty() ? State::NoResults : State::Results);
    }
    m_host.rowsChanged();
}

void CloudBrowser::cancel() {
    drop();
    if (searching()) setState(State::Empty);
}

bool CloudBrowser::keyPressed(const KeyInput& key, std::optional<std::size_t> selected) {
    if (key.key == Key::Return) {
        add(selected, (key.modifiers & ModPrimary) != 0);
        return true;
    }
    if (key.key != Key::Escape) return false;
    if (searching()) {
        cancel();
    } else {
        m_host.setSearchText("");
        clearRows();
        setState(State::Empty);
    }
    return true;
}

void CloudBrowser::add(std::optional<std::size_t> row, bool play) {
    if (!row) return;
    const std::string location = dragged(*row);
    if (!location.empty()) m_host.addToPlaylist(location, play);
}

void CloudBrowser::doubleClicked(std::optional<std::size_t> selected) { add(selected, true); }

std::string CloudBrowser::dragged(std::size_t row) {
    if (row >= m_rows.size()) return "";
    const CloudTrack& track = m_rows[row];
    seedMetadata(*m_cloud.metadata, *m_cloud.thumbnails, track, true);
    return playableLocation(track);
}

JL_COMPONENT_END
