//
//  PanelSelectionTests.cpp
//  foo_simplaylist_mac
//
//  The panels' selection holders on foobar2000's SDK: which of them tracks the active playlist, what a bound panel sets, and
//  that the host never sees a moment without a holder. tests/SelectionHolderPolicyTests.cpp has every moment.
//

#include "FakePlaylists.h"
#include "common/tests/Check.h"
#include "simplaylist/fb2k/PanelSelection.h"

#include <memory>

using namespace jl;
using namespace jl::simplaylist;

namespace {

using Lines = std::vector<std::string>;
Lines g_log;
Lines said() { return std::exchange(g_log, {}); }

struct Holder : ui_selection_holder {
    inline static int made = 0;
    const int number = ++made;
    void say(const std::string &what) const { g_log.push_back(std::to_string(number) + " " + what); }

    ~Holder() { say("goes, " + std::to_string(made) + " made"); }   // so that one made to take its place shows
    void set_selection(metadb_handle_list_cref tracks) override {
        std::string line = "sets";
        for (size_t i = 0; i < tracks.get_count(); i++) line += std::string(" ") + pfc::string_filename(tracks[i]->get_path()).get_ptr();
        say(line);
    }
    void set_playlist_selection_tracking() override { say("tracks"); }
    void set_playlist_tracking() override { unasked(); }
    void set_selection_ex(metadb_handle_list_cref, const GUID &) override { unasked(); }
};

struct Manager : ui_selection_manager {
    inline static bool answers = true;
    ui_selection_holder::ptr acquire() override {
        if (!answers) return ui_selection_holder::ptr();
        return new service_impl_t<Holder>();
    }
    void get_selection(metadb_handle_list_ref) override { unasked(); }
    void register_callback(ui_selection_callback *) override { unasked(); }
    void unregister_callback(ui_selection_callback *) override { unasked(); }
    GUID get_selection_type() override { unasked(); }
};

void begin() {
    hostWithPlaylist(4);
    static const bool added = [] {
        host().services.emplace_back(ui_selection_manager::class_guid, new service_impl_t<Manager>());
        return true;
    }();
    (void)added;
    FakePlaylists::lists.push_back(FakePlaylists::lists[0]);
    Holder::made = 0;
    Manager::answers = true;
    g_log.clear();
}

struct Panel {
    bool focused = false;
    std::optional<size_t> playlist;
    std::unique_ptr<PanelSelection> selection;

    explicit Panel(std::optional<size_t> bound = std::nullopt) : playlist(bound.value_or(0)) {
        selection = std::make_unique<PanelSelection>(
            PanelSelection::Host{bound.has_value(), [this] { return focused; }, [this] { return playlist; }});
    }
    void follow(SelectionMoment moment) { selection->follow(moment); }
};

}  // namespace

TEST(onTheActivePlaylist) {
    begin();
    Panel panel;
    CHECK(said().empty());                                         // acquired at its first use
    panel.follow(SelectionMoment::Loaded);
    panel.follow(SelectionMoment::NewTrack);
    CHECK((said() == Lines{"1 tracks", "1 tracks"}));
    panel.follow(SelectionMoment::BecameFirstResponder);
    panel.follow(SelectionMoment::SelectionChanged);
    CHECK(said().empty());
    panel.selection.reset();
    CHECK((said() == Lines{"1 goes, 1 made"}));
}

TEST(aBoundPanelTakesOver) {
    begin();
    Panel active, other, bound(1);
    active.follow(SelectionMoment::Loaded);
    bound.follow(SelectionMoment::Loaded);
    CHECK((said() == Lines{"1 tracks"}));                          // the other never tracked, so it has nothing to let go of
    FakePlaylists::lists[1].selected = {1, 3};
    bound.focused = true;
    bound.follow(SelectionMoment::BecameFirstResponder);
    CHECK((said() == Lines{"2 sets t1 t3", "1 goes, 3 made"}));    // the third took its place before it went
    active.follow(SelectionMoment::NewTrack);
    CHECK(said().empty());
    FakePlaylists::lists[1].selected.clear();
    bound.follow(SelectionMoment::SelectionChanged);
    CHECK((said() == Lines{"2 sets"}));                            // none is set too
    bound.playlist.reset();
    bound.follow(SelectionMoment::SelectionChanged);
    CHECK(said().empty());

    bound.focused = false;
    active.focused = true;
    active.follow(SelectionMoment::BecameFirstResponder);
    CHECK((said() == Lines{"4 tracks", "3 goes, 4 made"}));
}

TEST(theBoundPanelGoes) {
    begin();
    Panel active;
    auto bound = std::make_unique<Panel>(1);
    active.follow(SelectionMoment::Loaded);
    bound->focused = true;
    bound->follow(SelectionMoment::BecameFirstResponder);
    said();
    bound.reset();
    CHECK((said() == Lines{"2 goes, 3 made"}));
    active.follow(SelectionMoment::SelectionChanged);
    CHECK((said() == Lines{"4 tracks", "3 goes, 4 made"}));        // it takes back what it let go of
    active.follow(SelectionMoment::SelectionChanged);
    CHECK(said().empty());                                         // once
}

TEST(aPanelThatLeft) {
    begin();
    Panel active, bound(1);
    active.follow(SelectionMoment::Loaded);
    active.selection->leave();
    bound.follow(SelectionMoment::BecameFirstResponder);
    CHECK((said() == Lines{"1 tracks", "2 sets"}));                // it is told nothing more, and keeps its holder
}

TEST(noHolder) {
    begin();
    Manager::answers = false;
    Panel active, bound(1);
    active.follow(SelectionMoment::Loaded);
    bound.follow(SelectionMoment::BecameFirstResponder);
    active.follow(SelectionMoment::BecameFirstResponder);
    CHECK(said().empty());
    Manager::answers = true;
    active.follow(SelectionMoment::NewTrack);
    CHECK((said() == Lines{"1 tracks"}));
    Manager::answers = false;
    bound.follow(SelectionMoment::BecameFirstResponder);           // nothing to let go to, so it keeps tracking
    active.follow(SelectionMoment::BecameFirstResponder);
    CHECK(said().empty());
}
