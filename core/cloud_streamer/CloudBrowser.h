//
//  CloudBrowser.h
//  cloud_streamer
//
//  The Cloud Browser panel without its controls: one search at a time, its
//  rows, and what the keys, the button and a drag do
//

#pragma once

#include "cloud_streamer/CloudStreamer.h"
#include "common/Input.h"

JL_COMPONENT_BEGIN(cloud_streamer)

// In points. From the top: the sites, the search field with its button, the
// rows, the status line.
struct BrowserMetrics {
    static constexpr double kPadding = 8;            // at the edges and between the controls
    static constexpr double kSitesHeight = 24;
    static constexpr double kFieldHeight = 24;
    static constexpr double kButtonWidth = 70;       // right of the field, as high as the system makes it
    static constexpr double kSpinner = 16;           // over the field's right end
    static constexpr double kSpinnerInset = 4;
    static constexpr double kListTop = 68;
    static constexpr double kListBottom = 24;        // from the panel's lower edge
    static constexpr double kStatusHeight = 16;
    static constexpr double kStatusBottom = 4;

    static constexpr double kRowHeight = 44;
    static constexpr double kPicture = 40;           // in the middle of its column
    static constexpr double kPictureRadius = 4;
    static constexpr double kPictureColumn = 48;
    static constexpr double kTitleColumn = 200;      // takes what is left
    static constexpr double kTitleColumnMin = 100;
    static constexpr double kDurationColumn = 60;
};

// What the panel does for CloudBrowser. Main thread.
struct BrowserHost {
    virtual ~BrowserHost() = default;

    virtual std::string searchText() = 0;                          // the field as it is now
    virtual void setSearchText(const std::string& text) = 0;       // doesn't count as typed
    virtual void rowsChanged() = 0;                                // all of them
    virtual void stateChanged() = 0;                               // the status line, the button and the spinner
    virtual void siteChanged() = 0;                                // the field's placeholder
    virtual void addToPlaylist(const std::string& location, bool play) = 0;

    // Kept from one panel to the next, under kBrowserSite and kBrowserLastSearch
    // where the system has no place of its own for them
    virtual std::int64_t savedSite() = 0;                          // 0 if there is none
    virtual void saveSite(std::int64_t site) = 0;
    virtual std::string savedSearch() = 0;
    virtual void saveSearch(const std::string& query) = 0;

    // Held from a keystroke until its search starts. A host that is closed
    // meanwhile and gives itself here still saves that search.
    virtual std::shared_ptr<void> untilTyped() { return nullptr; }
};

// Main thread
class CloudBrowser {
public:
    enum class State { Empty, Searching, Results, NoResults, Error };

    static constexpr Millis kTypingDelay{500};
    static constexpr int kMaxResults = 50;
    static constexpr int kTimeoutSeconds = 30;
    static constexpr std::array<const char*, 3> kSites = {"SoundCloud", "Mixcloud", "YouTube"};   // by SearchSite

    // host has to outlive this
    CloudBrowser(CloudStreamer& cloud, BrowserHost& host);
    ~CloudBrowser();                                               // cancels the search
    CloudBrowser(const CloudBrowser&) = delete;
    CloudBrowser& operator=(const CloudBrowser&) = delete;

    // The panel is there: runs the last search again
    void open();

    SearchSite site() const { return m_site; }
    void setSite(SearchSite site);

    void typed();                                                  // searches when typing pauses
    void submit();                                                 // Return in the field
    void buttonPressed();                                          // Search or Cancel
    void search(const std::string& query);                         // "" clears
    void cancel();
    // In the list: Return adds, with ModPrimary it plays too, Escape cancels
    // the search or else clears. False for any other key.
    bool keyPressed(const KeyInput& key, std::optional<std::size_t> selected);

    State state() const { return m_state; }
    bool searching() const { return m_state == State::Searching; }   // the spinner turns
    std::string statusText() const;
    std::string buttonTitle() const { return searching() ? "Cancel" : "Search"; }
    std::string placeholder() const;

    // Each shows its picture, displayTitle and formattedDuration
    const std::vector<CloudTrack>& rows() const { return m_rows; }

    void add(std::optional<std::size_t> row, bool play);           // nothing if there is no such row
    void doubleClicked(std::optional<std::size_t> selected);       // plays it too, unlike Return
    // What a drag of the row carries, "" if nothing. Its metadata and picture
    // are on their way then, before foobar2000 asks for them.
    std::string dragged(std::size_t row);

private:
    std::string query() const;
    void setState(State state);
    void clearRows();
    void drop();
    void ended(const SearchOutcome& outcome);

    CloudStreamer& m_cloud;
    BrowserHost& m_host;
    SearchSite m_site = SearchSite::SoundCloud;
    State m_state = State::Empty;
    std::string m_error;
    std::vector<CloudTrack> m_rows;
    std::shared_ptr<SearchJob> m_job;                              // each panel has its own, so panels never cancel each other
    TimerToken m_typing;
    LifeToken m_life;
};

JL_COMPONENT_END
