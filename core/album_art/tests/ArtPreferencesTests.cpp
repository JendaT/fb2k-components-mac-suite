#include "album_art/ArtPreferences.h"
#include "common/tests/Check.h"

#include <algorithm>
#include <set>

using namespace jl::album_art;
using jl::HostSlot;
using jl::SettingRow;

namespace {

using Kind = SettingRow::Kind;

struct Page {
    std::shared_ptr<jl::SettingsStore> store = jl::makeMemorySettings();
    TidalState tidal = TidalState::Ready;
    std::string selected;
    std::uint64_t shown = 0;
    std::vector<SettingRow> rows = artPage({.tidal = [this] { return tidal; }, .automatic = [] { return "Off"; }, .selected = [this] { return selected; }, .shown = [this] { return shown; }});

    const SettingRow& row(std::string_view id) const {
        const auto found = std::ranges::find(rows, id, &SettingRow::id);
        if (found == rows.end()) throw std::runtime_error("no row " + std::string(id));
        return *found;
    }
    double value(std::string_view name) { return jl::settingValue(row(full(name)), *store); }
    bool change(std::string_view name, double value) { return jl::changeSetting(row(full(name)), *store, value); }
    bool enabled(std::string_view name) { return !row(full(name)).enabled || row(full(name)).enabled(*store); }
    static std::string full(std::string_view name) { return "foo_jl_album_art." + std::string(name); }
};

// The names and numbers are in the users' stores.
TEST(defaults) {
    Page p;
    const std::pair<const char*, double> expected[] = {{"auto.mode", 0}, {"auto.min_pixels", 500}, {"source.caa", 1}, {"source.tidal", 1}, {"source.itunes", 1}, {"source.deezer", 1}, {"save.name", 0},
                                                       {"save.manual", 0}, {"view.layout", 0}, {"hero.slideshow", 1}, {"hero.slideshow_seconds", 10}};
    for (const auto& [name, value] : expected) CHECK_EQ(p.value(name), value);
    CHECK_EQ(std::ranges::count_if(p.rows, [](const SettingRow& r) { return !r.key.empty(); }), std::ssize(expected));
    CHECK(p.store->keys("foo_jl_album_art.").empty());             // looking writes nothing
}

TEST(theRows) {
    const Page p;
    std::set<std::string> ids, keys;
    std::string headings;
    for (const SettingRow& row : p.rows) {
        if (row.kind == Kind::Heading) {
            headings += row.label + ";";
            continue;
        }
        CHECK(!row.id.empty() && ids.insert(row.id).second);
        if (!row.key.empty()) CHECK(row.key == row.id && row.key.starts_with(kSettingsPrefix) && keys.insert(row.key).second);
    }
    CHECK_EQ(headings, "Automatic covers;Sources;Saving;View;Saved covers;");
    CHECK(ids.contains(std::string(kRowSkipFolders)) && ids.contains(std::string(kRowSavedCovers)));
}

TEST(automatic) {
    Page p;
    CHECK(p.enabled("auto.min_pixels"));                           // it holds for the selected albums too
    CHECK(p.change("auto.mode", 1) && storedAutoMode(*p.store) == AutoMode::Show);
    CHECK(!p.change("auto.mode", 3));
    CHECK(p.change("auto.mode", 2) && storedAutoMode(*p.store) == AutoMode::Save);
    for (const int pixels : {300, 500, 1000, 1400}) CHECK(p.change("auto.min_pixels", pixels) && storedSmallest(*p.store) == pixels);
    CHECK(!p.change("auto.min_pixels", 600));
    CHECK_EQ(jl::settingText(p.row(kRowAutoState), *p.store), "Off");
}

TEST(selectedAlbums) {
    Page p;
    const SettingRow &state = p.row(kRowSelected), &stop = p.row(kRowStopSelected);
    CHECK(stop.sameLine && stop.kind == Kind::Button && &stop == &state + 1);
    CHECK(jl::settingText(state, *p.store).find("\"Find Covers for Selected Albums\"") != std::string::npos);
    CHECK(!stop.visible(*p.store));
    p.selected = "12 of 34, 7 saved";
    CHECK_EQ(jl::settingText(state, *p.store), "Selected albums: 12 of 34, 7 saved");
    CHECK(stop.visible(*p.store));
}

TEST(shownWithoutSaving) {
    Page p;
    const SettingRow &size = p.row(kRowShown), &clear = p.row(kRowClearShown);
    CHECK(clear.sameLine && clear.kind == Kind::Button && &clear == &size + 1);
    CHECK_EQ(jl::settingText(size, *p.store), "Covers shown without saving: none");
    CHECK(!clear.visible(*p.store));
    for (const auto& [bytes, text] : {std::pair(1, "1 MB"), std::pair(38'000'000, "38 MB"), std::pair(38'000'001, "39 MB")}) {
        p.shown = static_cast<std::uint64_t>(bytes);
        CHECK_EQ(jl::settingText(size, *p.store), std::string("Covers shown without saving: ") + text);
        CHECK(clear.visible(*p.store));
    }
}

TEST(sources) {
    for (const char* id : {"caa", "tidal", "itunes", "deezer"}) {
        Page p;
        CHECK(storedSourceOn(*p.store, id));
        CHECK(p.change("source." + std::string(id), 0));
        CHECK_EQ(p.store->getInt("foo_jl_album_art.source." + std::string(id), -1), 0);
        for (const char* other : {"caa", "tidal", "itunes", "deezer"}) CHECK_EQ(storedSourceOn(*p.store, other), std::string_view(other) != id);
        CHECK(p.change("source." + std::string(id), 1) && storedSourceOn(*p.store, id));
    }
}

TEST(tidal) {
    Page p;
    const std::pair<TidalState, const char*> texts[] = {{TidalState::Ready, "Ready"}, {TidalState::SignedOut, "Sign in in the Tidal component"}, {TidalState::Offline, "Offline"},
                                                        {TidalState::NotInstalled, "Tidal component not installed"}, {TidalState::DeveloperAccount, "Using your developer account"}};
    const SettingRow& state = p.row(kRowTidalState);
    CHECK(state.sameLine && (&state)[-1].id == "foo_jl_album_art.source.tidal");
    for (const auto& [now, text] : texts) {
        p.tidal = now;
        CHECK_EQ(jl::settingText(state, *p.store), text);
        CHECK_EQ(p.enabled("source.tidal"), now != TidalState::NotInstalled);
        CHECK(p.enabled("source.itunes"));
    }
}

TEST(saving) {
    Page p;
    CHECK(p.change("save.name", 2) && storedCoverName(*p.store) == CoverName::Folder);
    CHECK(p.change("save.name", 1) && storedCoverName(*p.store) == CoverName::Front);
    CHECK(p.change("save.manual", 3) && storedSaveManual(*p.store) == SaveManual::Both);
    CHECK(!p.change("save.name", 3) && !p.change("save.manual", 4) && !p.change("save.manual", -1));
    CHECK(storedSaveManual(*p.store) == SaveManual::Both);

    // What versions up to 1.2 remembered.
    Page old;
    importSaveChoice(*old.store, [] { return OldSaveChoice{.asks = false, .options = 1}; });
    CHECK_EQ(old.value("save.manual"), 1.0);
    CHECK_EQ(old.row("foo_jl_album_art.save.manual").choices[1].second, "Album folder");
}

TEST(view) {
    Page p;
    CHECK(p.change("view.layout", 1));
    CHECK_EQ(p.store->getString("foo_jl_album_art.view.layout", ""), "classic");
    CHECK(!storedView(*p.store, HostSlot::Page));                  // the shell's places keep theirs
    CHECK(p.change("view.layout", 0));
    CHECK_EQ(p.store->getString("foo_jl_album_art.view.layout", ""), "hero");
    storeView(*p.store, HostSlot::Classic, ViewChoice::Classic);
    CHECK_EQ(p.value("view.layout"), 1.0);

    CHECK(p.enabled("hero.slideshow_seconds"));
    CHECK(p.change("hero.slideshow_seconds", 30) && !p.change("hero.slideshow_seconds", 15));
    CHECK(p.change("hero.slideshow", 0));
    CHECK((storedSlideshow(*p.store) == Slideshow{false, 30}));
    CHECK(!p.enabled("hero.slideshow_seconds"));
    CHECK_EQ(p.value("hero.slideshow_seconds"), 30.0);
    std::string all;
    for (const auto& [seconds, text] : p.row("foo_jl_album_art.hero.slideshow_seconds").choices) all += text + ";";
    CHECK_EQ(all, "5 seconds;10 seconds;20 seconds;30 seconds;");
}

// From a newer version, or by hand: the page shows what holds.
TEST(notOnOffer) {
    Page p;
    p.store->setInt("foo_jl_album_art.save.name", 7);
    p.store->setInt("foo_jl_album_art.save.manual", 7);
    p.store->setString("foo_jl_album_art.view.layout", "wide");
    p.store->setInt("foo_jl_album_art.hero.slideshow", 7);
    p.store->setInt("foo_jl_album_art.hero.slideshow_seconds", 7);
    CHECK_EQ(p.value("save.name"), 0.0);
    CHECK_EQ(p.value("save.manual"), 0.0);
    CHECK_EQ(p.value("view.layout"), 0.0);
    CHECK_EQ(p.value("hero.slideshow"), 1.0);
    CHECK_EQ(p.value("hero.slideshow_seconds"), 10.0);
}

}  // namespace
