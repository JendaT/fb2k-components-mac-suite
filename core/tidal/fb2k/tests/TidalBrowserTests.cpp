//
//  TidalBrowserTests.cpp
//
//  The scenarios of BrowserScenarios.h on the browser's model, whose panel is
//  made of text here. Its list behaves as the Mac's does
//

#include "BrowserRig.h"
#include "WindowsImports.h"
#include "common/tests/Check.h"
#include "tidal/fb2k/TidalBrowser.h"

using namespace jl;
using namespace jl::tidal;
using namespace jl::tidal::browsing;

namespace {

/// The panel at 400 x 300.
struct TextRig final : Rig, BrowserView {
    static constexpr double kRow = browser::kRowHeight + browser::kCellGapY, kVisible = 134;

    std::shared_ptr<BrowserModel> model;
    SavedSearch stored;
    bool hasStoredType = false, hasStoredQuery = false;
    bool isOpen = false, isInField = false;
    std::string words;  // in the search field

    std::vector<BrowserColumn> columns;
    std::int64_t count = 0;  // as at the last reload
    IndexSet chosen;
    std::int64_t lastChosen = -1;
    double top = 0;

    // MARK: BrowserView
    void panelChanged() override {}
    void columnsChanged() override { columns.assign(model->columns().begin(), model->columns().end()); }
    void rowsChanged() override {
        count = model->rowCount();
        // NSTableView forgets it, and tells nobody.
        chosen.clear();
        lastChosen = -1;
        scroll(std::min(top, end()));
    }
    void scrollToTop() override { scroll(0); }
    Point scrollPosition() override { return {0, top}; }
    void scrollTo(Point position) override { scroll(position.y); }
    void reveal(std::int64_t row) override {
        const double from = static_cast<double>(row) * kRow;
        if (from < top) scroll(from);
        else if (from + kRow > top + kVisible) scroll(from + kRow - kVisible);
    }
    IndexSet selection() override { return chosen; }
    void select(const IndexSet &rows) override { choose(rows); }
    std::int64_t selectedRow() override { return lastChosen; }
    std::string searchWords() override { return words; }
    void leaveSearchField() override {
        if (isInField) endTyping(false);
    }

    void choose(const IndexSet &rows) {
        if (rows == chosen) return;
        chosen = rows;
        lastChosen = rows.last().value_or(-1);
        model->selectionChanged();
    }
    double end() const { return std::max(0.0, static_cast<double>(count) * kRow - kVisible); }
    void scroll(double to) {
        if (to == top) return;
        top = to;
        if (isOpen) model->scrolled(top, kVisible, static_cast<double>(count) * kRow);
    }

    // MARK: Rig
    void open() override {
        clear();
        model = makeBrowserModel({.load = [this] { return stored; },
                                  .save =
                                      [this](const SavedSearch &search) {
                                          stored = search;
                                          hasStoredType = hasStoredQuery = true;
                                      }});
        words = model->searchText();
        model->open(*this);
        isOpen = true;
    }
    void close() override {
        clear();
        run();
    }
    void clear() {
        if (model) model->close();
        model = nullptr;
        isOpen = isInField = false;
        columns.clear();
        count = 0;
        chosen.clear();
        lastChosen = -1;
        top = 0;
    }
    void choosePanel(PanelMode mode) override { model->choosePanel(mode); }
    void chooseType(SearchType type) override { model->chooseSearchType(type); }
    void chooseSection(LibrarySection section) override { model->chooseSection(section); }
    void type(const std::string &typed) override {
        isInField = true;
        words = typed;
        model->type(words);
    }
    void clearField() override { words.clear(); }
    void endTyping(bool isEnter) override {
        isInField = isInField && isEnter;
        model->endTyping(isEnter);
    }
    bool isTyping() override { return isInField; }
    void select(const std::vector<int> &rows) override {
        IndexSet all;
        for (const int row : rows) all.add({row, row + 1});
        choose(all);
    }
    void doubleClick(int row) override { model->doubleClick(row); }
    void back() override { model->back(); }
    void parent() override { model->goToParent(); }
    void sync(bool isPull) override {
        if (model->panel().canSync) model->sync(isPull ? SyncDirection::Pull : SyncDirection::Push);
    }
    void scrollTo(int row) override { scroll(row < 0 ? end() : row * kRow); }

    static void write(const std::vector<MenuItem> &items, const std::string &indent, std::vector<std::string> &out) {
        for (const MenuItem &item : items) {
            out.push_back(indent + (item.kind == MenuItem::Kind::Separator ? "-" : item.title + (item.enabled ? "" : " (off)")));
            write(item.children, indent + "  ", out);
        }
    }
    std::vector<std::string> menu(int row) override {
        std::vector<std::string> out;
        write(model->menu(row), "", out);
        return out;
    }
    static const MenuItem *find(const std::vector<MenuItem> &items, const std::string &title) {
        for (const MenuItem &item : items) {
            if (item.title == title) return &item;
            if (const MenuItem *const below = find(item.children, title)) return below;
        }
        return nullptr;
    }
    void choose(int row, const std::string &title) override {
        const std::vector<MenuItem> items = model->menu(row);
        const MenuItem *const item = find(items, title);
        if (!item || !item->enabled) line("!! can't be chosen");
        else model->run(static_cast<BrowserCommand>(item->id), row);
    }
    DragRead drag(const std::vector<int> &rows) override {
        static constexpr const char *kRows = "com.foobar2000.tidal.browser.rows = tidal: ", *kUrl = "; public.url = ", *kText = "; public.utf8-plain-text = ";
        IndexSet all;
        std::vector<std::optional<BrowserModel::TrackDrag>> tracks;
        std::vector<std::string> albumIds;
        for (const int row : rows) {
            all.add({row, row + 1});
            tracks.push_back(model->dragTrack(row));
            if (tracks.back()) BrowserModel::logTrackDrag(row, *tracks.back(), true);
            if (model->dragsAlbums()) albumIds.push_back(model->dragAlbum(row).value());
        }
        model->beginDrag(all);
        DragRead out;
        for (const std::string &id : albumIds) {
            out.items.push_back("com.foobar2000.tidal.browser.album-id = " + id + "; " + kRows + text::join(model->draggedUrls(), " ") + kUrl + BrowserModel::albumLink(id) + kText +
                                text::replaceAll(model->draggedAlbumLinks(), "\n", " "));
        }
        if (!albumIds.empty()) return out;
        for (const auto &track : tracks) {
            out.items.push_back(track ? kRows + text::join(track->urls, " ") + kUrl + track->url + kText + text::join(track->urls, " ") : "nothing");
        }
        return out;
    }

    void signInChanged() override { model->signInChanged(); }
    void pass(Millis time) override {
        executor()->advance(time);
        run();
    }
    void run() override { executor()->runAll(); }

    std::string row(std::int64_t at, bool isStyled) {
        static constexpr const char *kFonts[] = {"row", "digits", "small"}, *kTones[] = {"text", "secondary", "orange", "green"}, *kKinds[] = {"album", "artist", "playlist"};
        std::string out;
        for (const BrowserColumn &column : columns) {
            if (!out.empty()) out += " | ";
            if (column.field == BrowserField::Picture) {
                const auto id = model->picture(at);
                const std::string asked =
                    id && !id->empty() ? std::to_string(browser::kPicturePixels) + " " + kKinds[static_cast<int>(model->pictureKind())] : "";
                out += id ? "[" + *id + "]" + (isStyled ? " {" + asked + "}" : "") : "(none)";
            } else {
                const auto cell = model->cell(column.id, at);
                out += cell ? cell->words + (isStyled ? std::string(" {") + kTones[static_cast<int>(cell->tone)] + " " + kFonts[static_cast<int>(cell->font)] + "}" : "") : "(none)";
            }
        }
        return out;
    }
    template <std::size_t N, class Chosen> static std::string segments(const std::array<const char *, N> &titles, Chosen chosen) {
        std::string out;
        for (std::size_t i = 0; i < N; ++i) out += (i ? " " : "") + (static_cast<int>(chosen) == static_cast<int>(i) ? "[" + std::string(titles[i]) + "]" : titles[i]);
        return out;
    }
    Look look() override {
        const BrowserPanel &panel = model->panel();
        Look out;
        for (const BrowserColumn &c : columns) {
            const auto whole = [](double v) { return std::to_string(static_cast<int>(v)); };
            out.columns += (out.columns.empty() ? "" : ", ") + std::string(c.id) + " \"" + c.title + "\" " + whole(c.width) + "/" + whole(c.minWidth) +
                           (c.maxWidth > 0 ? "/" + whole(c.maxWidth) : "");
        }
        for (std::int64_t i = 0; i < count; ++i) out.rows.push_back(row(i, false));
        out.controls = segments(browser::kPanelModes, panel.mode) + ", ";
        if (panel.mode == PanelMode::Search) {
            out.controls += "\"" + text::replaceAll(words, "\n", " ") + "\", " + segments(browser::kSearchTypes, panel.searchType);
        } else {
            out.controls += segments(browser::kSections, panel.section) + ", " + browser::kPull + ", " + browser::kPush;
        }
        if (panel.trail) {
            if (!panel.trail->parent.empty()) out.trail = "[" + panel.trail->parent + "] (" + panel.trail->parentTip + ") " + browser::kTrailSeparator + " ";
            out.trail += "\"" + panel.trail->current + "\", back (" + panel.trail->backTip + ")";
        }
        out.status = panel.status;
        out.isBusy = panel.isBusy;
        out.canSync = panel.canSync;
        std::vector<std::string> rows;
        for (const auto &range : chosen.ranges()) {
            for (std::int64_t i = range.begin; i < range.end; ++i) rows.push_back(std::to_string(i));
        }
        out.selection = rows.size() > 6 ? std::to_string(rows.size()) + " rows" : text::join(rows, ",");
        out.topRow = static_cast<int>(top / kRow);
        return out;
    }
    std::vector<std::string> styledRows() override {
        std::vector<std::string> out;
        for (std::int64_t i = 0; i < count; ++i) out.push_back(row(i, true));
        return out;
    }
    std::vector<std::string> texts() override {
        const auto button = [](const char *title, const char *tip) { return std::string(title) + " (" + tip + ")"; };
        return {std::string("\"") + browser::kSearchPlaceholder + "\"",
                segments(browser::kPanelModes, 0),
                segments(browser::kSearchTypes, 0),
                segments(browser::kSections, 0),
                button(browser::kPull, browser::kPullTip),
                button(browser::kPush, browser::kPushTip)};
    }

    void setSession(std::optional<Session> session) override { api().setSession(std::move(session)); }
    void setSaved(std::optional<int> type, std::optional<std::string> query) override {
        stored = {type.value_or(0), query.value_or("")};
        hasStoredType = type.has_value();
        hasStoredQuery = query.has_value();
    }
    std::string saved() override {
        return "saved:" + (hasStoredQuery ? " JLTidalLastSearch=" + stored.query : "") + (hasStoredType ? " JLTidalSearchType=" + std::to_string(stored.type) : "");
    }
    std::optional<std::string> takeClipboard() override { return std::exchange(clipboard(), std::nullopt); }
};

}

TEST(scenarios) {
    beginBrowsing(new service_impl_t<WindowsPlaylistImports>());
    foobar2000_get_interface(&player::program(), nullptr)->services_init(true);
    beginLog();
    // Never destroyed: what a scenario left running may point to it.
    TextRig &rig = *new TextRig;
    const auto recorded = player::readRecorded(JL_FIXTURES "/browser_scenarios.txt");
    const std::vector<Scenario> all = browsing::scenarios();
    for (const Scenario &scenario : all) CHECK_EQ(differenceFrom(recorded, rig, scenario), "");
    CHECK_EQ(recorded.size(), all.size());
    setLogBackend(nullptr);
}
