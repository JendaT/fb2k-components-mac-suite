//
//  PanelControllerCases.h
//  foo_simplaylist_mac
//
//  The panel controller in its window, as PanelView.h states the two of them: one case or more for each of its rules, and
//  what the controller does with a playlist through it. FakeWindow.h says what the window may not be asked. The same cases
//  run on foobar2000's SDK on Windows (PanelControllerTests.cpp) and on the Mac's fake of it (Tests/PanelControllerTests.mm).
//

#pragma once

#include "PanelRig.h"

#include "simplaylist/ColumnMenu.h"
#include "simplaylist/NoteMenu.h"
#include "simplaylist/StyleMenu.h"
#include "simplaylist/TrackMenu.h"
#include "simplaylist/fb2k/OwnDrag.h"
#include "simplaylist/fb2k/PanelAccess.h"

namespace world {
namespace {

constexpr int kTitle = 2, kArtist = 3;                        // the columns' places

const PaintRow *rowOf(const RowPaintPlan &plan, int64_t track) {
    for (const PaintRow &row : plan.rows) if (row.index == track) return &row;
    return nullptr;
}
// One whose row is in the middle of the list.
int64_t trackInView(FakeWindow &window) {
    const RowPaintPlan plan = window.paint();
    for (const PaintRow &row : plan.rows) if (row.index >= 0 && row.box.y > window.offset.y + window.listSize().h / 2) return row.index;
    return -1;
}
// In the middle of a text, as the pointer has it. A track that isn't in view gives a place far outside.
Point at(FakeWindow &window, int64_t track, int place = kTitle) {
    const RowPaintPlan plan = window.paint();
    if (const PaintRow *row = rowOf(plan, track)) {
        for (const PaintText &text : row->texts) {
            if (text.place == place) return {text.line.x + 3 - window.offset.x, text.line.y + text.line.h / 2 - window.offset.y};
        }
        return {row->box.x + row->box.w - 5 - window.offset.x, row->box.y + row->box.h / 2 - window.offset.y};
    }
    CHECK(!"the track is in view");
    return {-1000, -1000};
}
int choiceOf(DisplayStyle style) {
    for (size_t i = 0; i < kDisplayStyleChoiceCount; i++) if (kDisplayStyleChoices[i].style == style) return kStyleChoiceId + (int)i;
    return 0;
}
PanelPointer pointer(Point at, unsigned modifiers = 0, int clicks = 1, double time = 0) {
    PanelPointer p;
    p.at = at;
    p.modifiers = modifiers;
    p.clicks = clicks;
    p.time = time;
    return p;
}
// Each of these with what it leads to: a selection reaches foobar2000 a turn later, and comes back from there.
void click(Rig &rig, FakeWindow &window, Point where, unsigned modifiers = 0, int clicks = 1) {
    window.input->pressed(PanelPart::List, pointer(where, modifiers, clicks));
    window.input->released(PanelPart::List, pointer(where, modifiers, clicks));
    rig.tell();
}
bool type(Rig &rig, FakeWindow &window, const KeyInput &key) {
    const bool taken = window.input->key(key);
    rig.tell();
    return taken;
}
void run(Rig &rig, FakeWindow &window, PanelCommand command) {
    window.input->run(command);
    rig.tell();
}
void menuAt(Rig &rig, FakeWindow &window, PanelPart part, std::optional<Point> where) {
    window.input->menuWanted(part, where);
    rig.tell();
}
KeyInput pressed(Key key, unsigned modifiers = 0) { return {.key = key, .text = "", .modifiers = modifiers}; }
KeyInput letter(const char *text, unsigned modifiers = 0) { return {.key = Key::Character, .text = text, .modifiers = modifiers}; }
const MenuItem *itemOf(const std::vector<MenuItem> &items, int id) {
    for (const MenuItem &item : items) {
        if (item.id == id && item.kind != MenuItem::Kind::Separator) return &item;
        if (const MenuItem *inside = itemOf(item.children, id)) return inside;
    }
    return nullptr;
}
std::string titleOf(FakeWindow &window, int64_t track) {
    window.paint();
    return std::string(window.input->rowText(track, kTitle));
}
status::Line lineOf(const char *text) {
    status::Line line;
    line.text = text;
    return line;
}
status::Item operation(uint64_t id, const char *title) {
    status::Item item;
    item.id = id;
    item.title = title;
    return item;
}

struct FakeDrop : PanelDrop {
    bool own = false, entitiesIn = false, tracksIn = false, filesIn = false;
    std::optional<drag::OrderedDrop> carried;
    metadb_handle_list hosts;
    bool resolves = false;
    std::function<void(metadb_handle_list)> later;
    int read = 0;
    bool ours() const override { return own; }
    bool hasEntities() const override { return entitiesIn; }
    bool hasTracks() const override { return tracksIn; }
    bool hasFiles() const override { return filesIn; }
    std::optional<drag::OrderedDrop> entities() override { return read++, carried; }
    metadb_handle_list tracks() override { return hosts; }
    bool resolveFiles(std::function<void(metadb_handle_list)> onMain) override { return later = std::move(onMain), resolves; }
};

}  // namespace

// MARK: - Life

TEST(configured_before_the_window_exists_it_only_keeps_the_words) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.make();
    window.input->configure({{"jl_style", "rows"}});
    CHECK_EQ(window.asked, 0);
    CHECK_EQ(window.input->configuration().at("jl_style"), std::string("rows"));
    window.begin();
    rig.settle();
    CHECK(window.count("place") >= 1);
    CHECK(window.paint().style == kDisplayStyleRows);
}

TEST(nothing_is_asked_once_the_window_has_gone) {
    reset();
    addAlbums("A", 60);
    Rig rig;
    FakeWindow &window = rig.open();
    run(rig, window, PanelCommand::Find);
    window.input->findEdited("7");
    window.input->pressed(PanelPart::List, pointer(at(window, 0)));
    window.end();
    const int asked = window.asked;
    window.input->configure({{"jl_style", "grid"}});
    CHECK_EQ(window.input->configuration().at("jl_style"), std::string("grid"));
    window.input->released(PanelPart::List, pointer({100, 100}));
    window.input->sceneChanged();
    window.input->resized();
    menuAt(rig, window, PanelPart::List, Point{100, 100});
    type(rig, window, pressed(Key::Down));
    run(rig, window, PanelCommand::Remove);
    window.input->focusChanged(true);
    window.input->themeChanged();
    window.input->look();
    CHECK(window.input->listPlan({0, 0, 100, 100}, {0, 0, 100, 100}).rows.empty());
    CHECK(!window.input->playlist().has_value());
    CHECK_EQ(window.input->selectedTracks().get_count(), size_t(0));
    active() = 0;
    playlists()[0].items.pop_back();
    playlists()[0].selected.pop_back();
    rig.tell();
    rig.settingsWritten();
    rig.wait(5000);
    CHECK_EQ(window.asked, asked);
    CHECK(!rig.panels.any());
}

TEST(a_panel_let_go_of_while_work_is_out_is_not_called_back) {
    reset();
    addAlbums("A", 3000);
    Rig rig;
    FakeWindow &window = rig.make();
    window.begin();
    run(rig, window, PanelCommand::Find);
    window.end();
    window.input.reset();
    rig.wait(10000);
    CHECK(rig.panels.all().empty());
}

TEST(quitting_saves_and_stops_once_and_the_words_can_still_be_asked) {
    reset();
    addAlbums("A", 300);
    Rig rig;
    FakeWindow &window = rig.open({{"jl_style", "list"}});
    window.scroll(2000);
    window.input->quitting();
    rig.settle();
    const double saved = window.offset.y;
    CHECK_NEAR(saved, 2000, 0.01);
    window.input->quitting();
    rig.panels.all().at(0)->saveForQuit();
    rig.panels.all().at(0)->stopForQuit();
    CHECK_EQ(window.input->configuration().at("jl_style"), std::string("list"));
    window.end();

    FakeWindow &again = rig.open({{"jl_style", "list"}});
    CHECK_NEAR(again.offset.y, 2000, 0.01);                   // the position came back, so it was saved
}

TEST(quitting_stops_also_where_saving_throws) {
    reset();
    addAlbums("A", 30);
    Rig rig;
    FakeWindow &window = rig.open();
    const double group = window.paint().columnFills.empty() ? 80 : window.paint().columnFills[0].w;
    window.input->pressed(PanelPart::Header, pointer({group, 5}));
    window.input->dragged(PanelPart::Header, pointer({group + 30, 5}));   // its width is stored at the end of the drag, or at the quit
    rig.settings->broken = true;
    bool threw = false;
    try {
        window.input->quitting();
    } catch (const std::exception &) {
        threw = true;
    }
    rig.settings->broken = false;
    CHECK(threw);
    window.did.clear();
    window.input->configure({{"jl_style", "rows"}});          // stopped, it only keeps the words
    CHECK_EQ(window.count("configuration"), 0);
    window.input->quitting();                                 // and doesn't save again
}

TEST(configured_anew_the_panel_is_made_anew_in_its_window) {
    reset();
    addAlbums("A", 300);
    Rig rig;
    FakeWindow &window = rig.open();
    window.input->firstDrawn();
    window.scroll(1500);
    const int64_t track = trackInView(window);
    window.did.clear();
    window.input->configure({{"jl_style", "rows"}, {"jl_chrome", "none"}});
    rig.settle();
    CHECK(rowOf(window.paint(), track) != nullptr);           // its place is kept
    CHECK(window.paint().style == kDisplayStyleRows);
    CHECK(!window.frames.headerShown);
    CHECK_EQ(window.count("configuration"), 1);
    CHECK(window.count("look") >= 1);
    CHECK_EQ(rig.panels.all().size(), size_t(1));
    window.input->configure({{"jl_style", "rows"}, {"jl_chrome", "none"}});
    CHECK_EQ(window.count("configuration"), 1);               // the same words
}

TEST(configured_anew_it_keeps_what_is_typed_in_find) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    window.input->run(PanelCommand::Find);
    window.input->findEdited("7");
    rig.settle();
    window.did.clear();
    window.input->configure({{"jl_style", "rows"}});
    rig.settle();
    CHECK(window.frames.findBarShown);
    CHECK_EQ(window.input->findBar().text, std::string("7"));
    CHECK_EQ(window.input->findBar().status, std::string("1 of 1"));
    CHECK(window.input->can(PanelCommand::FindNext));
    CHECK_EQ(window.count("focus 0") + window.count("focus 3"), 0);   // it stays where it is
    window.input->findClosed(false);
    window.input->configure({});
    rig.settle();
    CHECK(!window.frames.findBarShown);
    CHECK_EQ(window.input->findBar().text, std::string("7"));   // for the next time
}

TEST(configured_anew_it_stores_a_width_that_is_being_dragged) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    const auto cell = [&](size_t i) { return window.input->headerPlan({600, 24}, {0, 0, 2000, 100}).cells.at(i).box; };
    const double group = window.paint().columnFills.at(0).w;
    window.input->pressed(PanelPart::Header, pointer({group, 5}));
    window.input->dragged(PanelPart::Header, pointer({group + 30, 5}));
    window.input->configure({{"jl_slot", "2"}});
    rig.settle();
    CHECK_NEAR(window.paint().columnFills.at(0).w, group + 30, 0.01);
    const Rect was = cell(3);
    window.input->pressed(PanelPart::Header, pointer({was.right(), 8}));
    window.input->dragged(PanelPart::Header, pointer({was.right() + 33, 8}));
    window.input->configure({});
    rig.settle();
    CHECK_NEAR(cell(3).w, was.w + 33, 0.01);
    window.input->wheel({.dy = -1, .modifiers = ModMacControl}, WheelPhase::None);   // its end is still waited for
    window.input->configure({{"jl_slot", "2"}});
    rig.settle();
    CHECK_NEAR(window.paint().columnFills.at(0).w, group + 40, 0.01);
    rig.wait(2000);
    CHECK_NEAR(rig.open().paint().columnFills.at(0).w, group + 40, 0.01);
}

TEST(configured_anew_it_goes_on_where_nothing_can_be_stored) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    const double group = window.paint().columnFills.at(0).w;
    window.input->pressed(PanelPart::Header, pointer({group, 5}));
    window.input->dragged(PanelPart::Header, pointer({group + 30, 5}));
    rig.settings->broken = true;
    window.input->configure({{"jl_style", "rows"}});
    rig.settings->broken = false;
    rig.settle();
    CHECK(window.paint().style == kDisplayStyleRows);
}

// MARK: - Frames and sizes

TEST(sizes_settle_and_the_pill_keeps_clear_of_an_overlay_bar) {
    reset();
    addAlbums("A", 300);
    Rig rig;
    FakeWindow &window = rig.open();
    CHECK(window.document.h > window.frames.list.h);
    rig.panels.all();
    static_cast<PanelController &>(*window.input).showLine(lineOf("Scanning 3 of 12"), false);
    CHECK(window.pill.has_value());
    const int before = window.resizes;
    window.resize({500, 350});
    CHECK(window.deepest <= 3);
    CHECK(window.resizes - before <= 3);
    CHECK_NEAR(window.frames.list.w, 500, 0.01);
    const Rect was = *window.pill;
    CHECK(was.x + was.w <= 500 - FakeWindow::kScrollBar);
    CHECK(was.y + was.h <= 350);
    window.overlay = 16;
    window.tellSizes();
    CHECK(window.pill->x < was.x);
}

TEST(no_call_of_the_window_where_nothing_changed) {
    reset();
    addAlbums("A", 300);
    Rig rig;
    FakeWindow &window = rig.open();
    static_cast<PanelController &>(*window.input).showLine(lineOf("Scanning"), false);
    window.did.clear();
    window.input->resized();
    window.input->sceneChanged();
    CHECK_EQ(window.count("place"), 0);
    CHECK_EQ(window.count("pill"), 0);
    CHECK_EQ(window.count("document"), 0);
    window.input->scrolled(window.offset);
    rig.settingsWritten();                                    // as another component's page does without a change
    std::swap(playlists()[0].items[0], playlists()[0].items[1]);   // new rows, as high as before
    rig.tell();
    CHECK_EQ(titleOf(window, 0), std::string("A track 1"));
    CHECK_EQ(window.count("document"), 0);
}

TEST(a_panel_too_low_for_its_parts_has_a_list_below_nothing) {
    reset();
    addAlbums("A", 30);
    Rig rig;
    FakeWindow &window = rig.open();
    window.resize({600, 10});
    CHECK(window.frames.list.h < 0);
    window.paint();
    window.resize({600, 400});
    CHECK(window.frames.list.h > 300);
    CHECK(rowOf(window.paint(), 0) != nullptr);
}

TEST(a_key_scrolls_no_further_than_its_row) {
    reset();
    addAlbums("A", 300);
    Rig rig;
    FakeWindow &window = rig.open();
    click(rig, window, at(window, 0));
    const auto row = [&](int64_t index) {
        const RowPaintPlan plan = window.paint();
        const PaintRow *found = rowOf(plan, index);
        return found ? found->box : Rect{};
    };
    double top = window.offset.y;
    for (int64_t index = 1; index < 60; index++) {
        type(rig, window, pressed(Key::Down));
        CHECK_NEAR(window.offset.y, std::max(top, row(index).bottom() - window.listSize().h), 0.01);
        top = window.offset.y;
    }
    CHECK(top > 0);
    type(rig, window, pressed(Key::Up));
    CHECK_NEAR(window.offset.y, top, 0.01);   // still in view
    type(rig, window, pressed(Key::Home));
    CHECK_NEAR(window.offset.y, row(0).y, 0.01);
}

TEST(the_offset_stays_within_the_document_as_it_shrinks) {
    reset();
    addAlbums("A", 300);
    Rig rig;
    FakeWindow &window = rig.open();
    window.scroll(window.document.h - window.listSize().h);
    playlists()[0].items.resize(5);
    playlists()[0].selected.resize(5);
    rig.tell();
    CHECK_NEAR(window.offset.y, 0, 0.01);
    CHECK_NEAR(window.document.h, window.listSize().h, 0.01);   // an empty place below takes a drop too
}

TEST(the_first_paint_gives_the_panel_its_place_among_the_others) {
    reset();
    addAlbums("A", 3);
    Rig rig;
    FakeWindow &window = rig.open();
    CHECK(!rig.flow.counts().looked);
    window.paint();
    CHECK(!rig.flow.counts().looked);
    window.input->firstDrawn();
    rig.settle();
    CHECK(rig.flow.counts().looked);
}

TEST(what_is_selected_is_drawn_anew_as_the_window_becomes_active_or_not) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    const auto drawn = [&](bool active) {
        window.areas.clear();
        window.seen.windowActive = active;
        window.input->sceneChanged();
        return window.areas.size();
    };
    CHECK_EQ(drawn(false), size_t(0));                        // nothing is selected
    CHECK_EQ(drawn(true), size_t(0));
    click(rig, window, at(window, 2));
    CHECK_EQ(drawn(true), size_t(0));
    CHECK_EQ(drawn(false), size_t(1));
    if (!window.areas.empty()) CHECK(window.areas[0].w == 0 && window.areas[0].h == 0);   // all of it
    CHECK_EQ(drawn(false), size_t(0));
    CHECK_EQ(drawn(true), size_t(1));
}

TEST(a_theme_measures_everything_anew) {
    reset();
    addAlbums("A", 30);
    Rig rig;
    FakeWindow &window = rig.open();
    static_cast<PanelController &>(*window.input).showLine(lineOf("Scanning"), false);
    const double before = window.pill->w;
    window.fonts = FixedTextMeasurer(9);
    window.input->themeChanged();
    CHECK(window.pill->w > before);
    CHECK(window.count("look") >= 1);
}

TEST(reduced_transparency_is_asked_for_the_look) {
    reset();
    addAlbums("A", 3);
    Rig rig;
    rig.set(simplaylist_config::kGlassBackground, 1);
    FakeWindow &window = rig.open();
    CHECK(!window.input->look().background.fill);
    window.solid = true;
    window.input->themeChanged();
    CHECK(window.input->look().background.fill);
    CHECK(window.count("look") >= 1);
}

// MARK: - What it shows

TEST(it_shows_the_active_playlist_and_follows_the_switch) {
    reset();
    addAlbums("A", 9);
    addAlbums("B", 6);
    Rig rig;
    FakeWindow &window = rig.open();
    CHECK(window.input->playlist() == size_t(0));
    CHECK_EQ(titleOf(window, 1), std::string("A track 1"));
    active() = 1;
    rig.tell();
    CHECK(window.count("commands") >= 1);
    CHECK(window.count("landed") >= 1);
    CHECK(window.input->playlist() == size_t(1));
    CHECK_EQ(titleOf(window, 1), std::string("B track 1"));
    CHECK(rowOf(window.paint(), 6) == nullptr);
}

TEST(headings_covers_and_texts_are_what_the_plan_names) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    const RowPaintPlan plan = window.paint();
    CHECK_EQ(plan.covers.size(), size_t(3));
    std::string said;
    for (const PaintRow &row : plan.rows) {
        if (!row.heading) continue;
        for (const HeadingRun &run : window.input->heading(row.heading->group, row.heading->subgroup, false)) said += run.text + "|";
    }
    CHECK_EQ(said, std::string("A 0|A 1|A 2|"));
    CHECK(window.input->cover(0) == nullptr && window.input->coverComes(0));
    CHECK_EQ(rig.covers.wanted.size(), size_t(3));
    rig.covers.in[rig.covers.wanted[0]] = std::make_shared<Covers::Picture>();
    window.areas.clear();
    const std::string cover = rig.covers.wanted[0].substr(0, rig.covers.wanted[0].rfind('@'));
    rig.notices.post({.kind = Notice::Kind::Art, .cover = cover});
    rig.settle();
    rig.wait(500);
    CHECK(!window.areas.empty());                             // one that arrives redraws the list
    window.paint();
    CHECK(window.input->cover(0) != nullptr && !window.input->coverComes(0));
    CHECK(window.input->cover(3) == nullptr);
}

TEST(an_empty_panel_shows_no_tracks_and_takes_a_drop_anywhere) {
    reset();
    addAlbums("A", 0);
    addAlbums("B", 2);
    Rig rig;
    FakeWindow &window = rig.open();
    CHECK(window.paint().noTracks);
    CHECK_NEAR(window.document.h, window.listSize().h, 0.01);
    CHECK_NEAR(window.document.w, window.listSize().w, 0.01);
    CHECK(!window.input->can(PanelCommand::SelectAll));
    CHECK(window.input->can(PanelCommand::Paste));
    FakeDrop drop;
    CHECK(window.input->dragOver(drop, {300, 300}, false) == DropEffect::Copy);
    drop.tracksIn = true;
    for (const metadb_handle_ptr &track : playlists()[1].items) drop.hosts.add_item(track);
    CHECK(window.input->dropped(drop, {300, 300}, false));
    CHECK_EQ(playlists()[0].items.size(), size_t(2));
    rig.tell();
    CHECK(!window.paint().noTracks);
}

TEST(with_no_playlist_at_all_it_shows_nothing) {
    reset();
    Rig rig;
    FakeWindow &window = rig.open();
    CHECK(window.paint().noTracks);
    CHECK(!window.input->playlist().has_value());
    for (const PanelCommand command : {PanelCommand::SelectAll, PanelCommand::Remove, PanelCommand::Undo, PanelCommand::Redo, PanelCommand::Cut,
                                       PanelCommand::Copy, PanelCommand::Paste, PanelCommand::Find, PanelCommand::FindNext}) {
        CHECK(!window.input->can(command));
        run(rig, window, command);
    }
    menuAt(rig, window, PanelPart::List, Point{100, 100});
    type(rig, window, pressed(Key::Return));
    CHECK(said().empty());
}

TEST(a_new_track_takes_the_highlight) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    CHECK(!rowOf(window.paint(), 4)->playing);
    world::setPlaying(0, 4);
    rig.callbacks->events().newTrack();
    rig.settle();
    CHECK(rowOf(window.paint(), 4)->playing.has_value());
    world::setPlaying(SIZE_MAX, SIZE_MAX);
    rig.callbacks->events().playbackStopped();
    rig.settle();
    CHECK(!rowOf(window.paint(), 4)->playing);
}

TEST(changed_tags_show_in_the_rows) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    CHECK_EQ(titleOf(window, 2), std::string("A track 2"));
    setTitle(playlists()[0].items[2], "%title%", "Another name");
    rig.tellTags(0, 2);
    CHECK_EQ(titleOf(window, 2), std::string("Another name"));
}

TEST(edits_keep_the_selection_and_the_place) {
    reset();
    addAlbums("A", 300);
    Rig rig;
    FakeWindow &window = rig.open();
    window.scroll(3000);
    const int64_t track = trackInView(window);
    click(rig, window, at(window, track));
    const Point before = at(window, track);
    auto &list = playlists()[0];
    for (int i = 0; i < 3; i++) {                             // the first album goes
        list.items.erase(list.items.begin());
        list.selected.erase(list.selected.begin());
    }
    list.focus = (size_t)track - 3;
    rig.tell();
    const RowPaintPlan plan = window.paint();
    CHECK(rowOf(plan, track - 3) && rowOf(plan, track - 3)->selection.has_value());
    CHECK_EQ(titleOf(window, track - 3), "A track " + std::to_string(track));
    CHECK_NEAR(at(window, track - 3).y, before.y, 1);
}

// MARK: - The mouse and the keys

TEST(a_press_selects_and_a_double_click_plays) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    click(rig, window, at(window, 4));
    CHECK_EQ(selected(0), std::string("000010000"));
    CHECK_EQ(playlists()[0].focus, size_t(4));
    click(rig, window, at(window, 6), ModShift);
    CHECK_EQ(selected(0), std::string("000011100"));
    click(rig, window, at(window, 1), ModPrimary);
    CHECK_EQ(selected(0), std::string("010011100"));
    said();
    click(rig, window, at(window, 2));
    click(rig, window, at(window, 2), 0, 2);
    const Lines all = said();
    CHECK_EQ(std::count(all.begin(), all.end(), std::string("play 0:2")), 1);
}

TEST(presses_are_from_the_corner_of_what_is_seen) {
    reset();
    addAlbums("A", 300);
    Rig rig;
    FakeWindow &window = rig.open();
    window.scroll(2500);
    const RowPaintPlan plan = window.paint();
    const PaintRow *row = nullptr;
    for (const PaintRow &each : plan.rows) if (each.index >= 0 && each.box.y > 2600) { row = &each; break; }
    CHECK(row != nullptr);
    if (!row) return;
    click(rig, window, {300, row->box.y + 5 - 2500});
    CHECK_EQ(playlists()[0].focus, size_t(row->index));
}

TEST(a_secondary_press_selects_nothing_and_brings_one_menu) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    run(rig, window, PanelCommand::SelectAll);
    CHECK_EQ(selected(0), std::string("111111111"));
    PanelPointer secondary = pointer(at(window, 2));
    secondary.secondary = true;
    window.input->pressed(PanelPart::List, secondary);
    window.input->released(PanelPart::List, secondary);
    menuAt(rig, window, PanelPart::List, secondary.at);
    CHECK_EQ(selected(0), std::string("111111111"));
    CHECK_EQ(window.count("menu 0"), 1);
    CHECK(window.chosen == std::vector<int>{0});
    CHECK(window.menu.host.has_value());
    if (window.menu.host) CHECK_EQ(window.menu.host->tracks.get_count(), size_t(9));

    run(rig, window, PanelCommand::SelectAll);
    click(rig, window, at(window, 0));
    menuAt(rig, window, PanelPart::List, at(window, 5));   // not among the selected ones: it becomes the selection
    CHECK_EQ(selected(0), std::string("000001000"));
}

TEST(a_press_taken_back_plays_and_drags_nothing) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    const Point where = at(window, 2);
    window.input->pressed(PanelPart::List, pointer(where, 0, 2));
    window.input->pressCancelled(PanelPart::List);
    said();
    window.input->dragged(PanelPart::List, pointer({where.x + 50, where.y + 50}));
    window.input->released(PanelPart::List, pointer(where, 0, 2));
    CHECK(said().empty());
    CHECK_EQ(window.count("drag"), 0);
}

TEST(keys_move_play_and_queue) {
    reset();
    addAlbums("A", 60);
    Rig rig;
    FakeWindow &window = rig.open();
    click(rig, window, at(window, 0));
    said();
    CHECK(window.input->wantsKey(pressed(Key::Down)));
    CHECK(!window.input->wantsKey(pressed(Key::Tab)));
    CHECK(type(rig, window, pressed(Key::Down)));
    CHECK_EQ(playlists()[0].focus, size_t(1));
    said();
    CHECK(type(rig, window, pressed(Key::Return)));
    CHECK((said() == Lines{"play 0:1"}));
    CHECK(type(rig, window, letter("q")));
    CHECK((said() == Lines{"queue 0:1"}));
    CHECK(type(rig, window, pressed(Key::Space)));
    const Lines played = said();
    CHECK(!played.empty());
    CHECK(type(rig, window, pressed(Key::End)));
    CHECK_EQ(playlists()[0].focus, size_t(59));
    CHECK(rowOf(window.paint(), 59) != nullptr);              // and it is in view
    CHECK(!type(rig, window, letter("x")));
}

TEST(shortcuts_come_before_the_menu_bar) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    CHECK(window.input->shortcut(letter("z", ModPrimary)));
    CHECK(window.input->shortcut(letter("z", ModPrimary | ModShift)));
    CHECK((said() == Lines{"undo", "redo"}));
    CHECK(!window.input->shortcut(letter("g", ModPrimary)));  // Find is closed
    CHECK(window.input->shortcut(letter("f", ModPrimary)));
    CHECK(window.frames.findBarShown);
    CHECK(!window.input->shortcut(letter("a")));
    CHECK(!window.input->shortcut(pressed(Key::Down)));
}

TEST(delete_removes_what_is_selected_and_its_undo_is_the_hosts) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    click(rig, window, at(window, 1));
    click(rig, window, at(window, 3), ModPrimary);
    said();
    CHECK(window.input->can(PanelCommand::Remove));
    CHECK(type(rig, window, pressed(Key::Delete)));
    CHECK_EQ(order(0), std::string("0 2 4 5 6 7 8"));
    const Lines did = said();
    CHECK(std::count(did.begin(), did.end(), std::string("undo point")) == 1);
}

TEST(a_removal_is_shown_at_once) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    window.atOnce = 0;
    Playlist &list = playlists()[0];
    list.items.push_back(list.items[0]);
    list.selected.push_back(false);
    rig.tell();
    CHECK_EQ(window.atOnce, 0);                               // an add waits for the next frame
    click(rig, window, at(window, 1));
    CHECK(type(rig, window, pressed(Key::Delete)));
    rig.tell();
    CHECK_EQ(window.atOnce, 1);
}

TEST(delete_takes_an_edit_that_still_waits_first) {
    for (const PanelCommand how : {PanelCommand::Remove, PanelCommand::Cut}) {
        reset();
        addAlbums("A", 9);
        Rig rig;
        FakeWindow &window = rig.open();
        click(rig, window, at(window, 5));
        Playlist &list = playlists()[0];
        const metadb_handle_ptr cut = list.items[5];
        list.items.erase(list.items.begin(), list.items.begin() + 2);
        list.selected.erase(list.selected.begin(), list.selected.begin() + 2);
        list.focus = 3;
        rig.announce();                                       // told, and the panel's rows are from before
        window.input->run(how);
        rig.tell();
        CHECK_EQ(order(0), std::string("2 3 4 6 7 8"));
        if (how != PanelCommand::Cut) continue;
        CHECK(window.clip.has_value());
        if (window.clip) CHECK(window.clip->tracks.get_count() == 1 && window.clip->tracks[0] == cut);
    }
}

TEST(a_shift_click_after_an_edit_starts_at_the_focused_track) {
    for (const bool moved : {false, true}) {
        reset();
        addAlbums("A", 9);
        Rig rig;
        FakeWindow &window = rig.open();
        click(rig, window, at(window, 6));
        Playlist &list = playlists()[0];
        if (moved) {                                          // the two tracks at the top go
            list.items.erase(list.items.begin(), list.items.begin() + 2);
            list.selected.erase(list.selected.begin(), list.selected.begin() + 2);
        } else {
            list.items.pop_back();
            list.selected.pop_back();
        }
        list.focus = 3;
        rig.tell();
        click(rig, window, at(window, 5), ModShift);
        const Playlist &now = playlists()[0];
        std::string selected;
        for (size_t i = 0; i < now.selected.size(); i++) selected += now.selected[i] ? '1' : '0';
        CHECK_EQ(selected, std::string(moved ? "0001110" : "00000110"));
    }
}

TEST(a_locked_playlist_gives_up_no_track) {
    reset();
    addAlbums("A", 9);
    playlists()[0].lock = playlist_lock::filter_remove;
    Rig rig;
    FakeWindow &window = rig.open();
    click(rig, window, at(window, 1));
    type(rig, window, pressed(Key::Delete));
    CHECK_EQ(playlists()[0].items.size(), size_t(9));
}

TEST(the_wheel_away_from_the_end_makes_the_covers_column_wider) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    rig.parts->keys.resizeColumn = ModPrimary;
    FakeWindow &window = rig.open();
    const auto width = [&] { return rowOf(window.paint(), 1)->texts.at(1).line.x; };   // the tracks begin beside the cover's column
    const double before = width();
    CHECK(window.input->wheel({.dy = -3, .modifiers = ModPrimary}, WheelPhase::None));
    CHECK(width() > before);
    CHECK(window.input->wheel({.dy = 6, .modifiers = ModPrimary}, WheelPhase::None));
    CHECK(width() < before);
    CHECK(!window.input->wheel({.dy = 3}, WheelPhase::None)); // the platform scrolls
}

TEST(a_scroll_hold_that_ends_unseen_is_found_by_looking) {
    reset();
    addAlbums("A", 300);
    addAlbums("B", 300);
    Rig rig;
    FakeWindow &window = rig.open();
    window.held = true;
    window.input->scrollHeldChanged(true);
    active() = 1;
    rig.tell();
    rig.wait(300);
    CHECK_EQ(window.count("hold ends"), 0);
    window.held = false;                                      // and nobody says so
    rig.wait(300);
    CHECK_EQ(window.count("hold ends"), 1);
}

// MARK: - Menus

TEST(no_menu_of_the_hosts_shows_none_and_still_ends) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    window.hostHasMenu = false;
    menuAt(rig, window, PanelPart::List, at(window, 1));
    CHECK(window.menuItems.empty());
    CHECK(window.chosen == std::vector<int>{0});
}

TEST(the_track_menu_has_the_hosts_commands_and_does_what_is_chosen) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    window.hostItems = {{.id = 0x7100, .title = "Properties"}};
    window.pick = (int)TrackCommand::Remove;
    menuAt(rig, window, PanelPart::List, at(window, 1));
    CHECK(itemOf(window.menuItems, 0x7100) != nullptr);
    CHECK(itemOf(window.menuItems, kStyleChoiceId) != nullptr);
    CHECK_EQ(window.menu.keys.size(), size_t(1));
    CHECK_EQ(window.menu.keys[0].id, (int)TrackCommand::ShowInBrowser);
    CHECK(window.menu.keys[0].key.key == Key::Return && window.menu.keys[0].key.modifiers == ModAlt);
    rig.settle();
    CHECK_EQ(order(0), std::string("0 2 3 4 5 6 7 8"));
}

TEST(the_choice_of_a_menu_may_come_when_the_panel_is_gone) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    window.menuLater = true;
    window.pick = (int)TrackCommand::Remove;
    menuAt(rig, window, PanelPart::List, at(window, 1));
    window.end();
    window.input.reset();
    window.chooseLater();
    rig.settle();
    CHECK_EQ(playlists()[0].items.size(), size_t(9));
}

TEST(the_keyboards_menu_is_at_the_focused_row) {
    reset();
    addAlbums("A", 300);
    playlists()[0].focus = 200;
    Rig rig;
    FakeWindow &window = rig.open();
    window.scroll(0);
    menuAt(rig, window, PanelPart::List, std::nullopt);
    CHECK_EQ(window.count("menu 0"), 1);
    CHECK(playlists()[0].selected[200]);             // nothing was selected
    CHECK(rowOf(window.paint(), 200) != nullptr);
    CHECK_EQ(window.menu.host->tracks.get_count(), size_t(1));
}

TEST(the_menu_has_the_lists_keys_beside_its_items_and_the_pill_has_no_menu) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    menuAt(rig, window, PanelPart::Header, Point{200, 5});
    CHECK_EQ(window.count("menu 1"), 1);
    CHECK_EQ(window.menu.keys.size(), size_t(1));
    if (!window.menu.keys.empty()) CHECK(window.menu.keys[0].id == kUndoSortId && window.menu.keys[0].key.text == "z");
    CHECK(!window.menu.host.has_value());
    menuAt(rig, window, PanelPart::StatusPill, Point{5, 5});
    menuAt(rig, window, PanelPart::FindBar, Point{5, 5});
    CHECK_EQ(window.chosen.size(), size_t(1));
}

// MARK: - The header

int columnX(FakeWindow &window, int column) {
    const HeaderPlan plan = window.input->headerPlan({window.frames.header.w, window.frames.header.h}, {0, 0, 2000, 100});
    for (const HeaderCell &cell : plan.cells) if (cell.column == column) return (int)(cell.box.x + cell.box.w / 2);
    CHECK(!"such a column");
    return 0;
}
bool marked(FakeWindow &window, int column, bool down) {
    const HeaderPlan plan = window.input->headerPlan({window.frames.header.w, window.frames.header.h}, {0, 0, 2000, 100});
    for (const HeaderCell &cell : plan.cells) if (cell.column == column) return cell.chevron.has_value() && cell.chevronDown == down;
    return false;
}

TEST(a_click_on_the_header_sorts_and_the_undo_takes_it_back) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    for (int i = 0; i < 9; i++) setTitle(playlists()[0].items[(size_t)i], "%title%", std::string(1, (char)('i' - i)));
    FakeWindow &window = rig.open();
    const PanelPointer p = pointer({(double)columnX(window, kTitle), 8});
    window.input->pressed(PanelPart::Header, p);
    window.input->released(PanelPart::Header, p);
    rig.settle();
    rig.tell();
    CHECK_EQ(order(0), std::string("8 7 6 5 4 3 2 1 0"));
    CHECK(marked(window, kTitle, false));
    window.input->pressed(PanelPart::Header, p);
    window.input->released(PanelPart::Header, p);
    rig.settle();
    rig.tell();
    CHECK_EQ(order(0), std::string("0 1 2 3 4 5 6 7 8"));
    CHECK(marked(window, kTitle, true));
    said();
    window.input->shortcut(letter("z", ModPrimary));
    CHECK((said() == Lines{"undo"}));
}

TEST(the_undo_of_its_sort_shows_the_new_albums_at_once) {
    reset();
    addAlbums("A", 10);                                       // of 3, 3, 3 and 1
    Rig rig;
    for (int i = 0; i < 10; i++) setTitle(playlists()[0].items[(size_t)i], "%title%", std::string(1, (char)('j' - i)));
    FakeWindow &window = rig.open();
    const PanelPointer p = pointer({(double)columnX(window, kTitle), 8});
    window.input->pressed(PanelPart::Header, p);
    window.input->released(PanelPart::Header, p);
    rig.settle();
    CHECK_EQ(order(0), std::string("9 8 7 6 5 4 3 2 1 0"));
    const auto between = [&](int64_t a, int64_t b) {
        const RowPaintPlan plan = window.paint();
        const PaintRow *first = rowOf(plan, a), *second = rowOf(plan, b);
        return first && second ? second->box.y - first->box.bottom() : -1;
    };
    CHECK(between(0, 1) > 1);                                 // the album of one is first
    const auto announce = changed();
    changed() = [&] {
        if (log().back() == "undo") std::reverse(playlists()[0].items.begin(), playlists()[0].items.end());
        announce();
    };
    window.input->shortcut(letter("z", ModPrimary));
    CHECK_EQ(order(0), std::string("0 1 2 3 4 5 6 7 8 9"));
    CHECK_NEAR(between(0, 1), 0, 0.01);
    CHECK(between(2, 3) > 1);
    changed() = announce;
    rig.settle();
}

TEST(a_column_can_be_moved_and_hidden_and_other_panels_hear_of_it) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open(), &other = rig.open();
    const double from = columnX(window, kTitle), to = columnX(window, kArtist + 1);
    window.input->pressed(PanelPart::Header, pointer({from, 8}));
    window.input->dragged(PanelPart::Header, pointer({from + 20, 8}));
    window.input->dragged(PanelPart::Header, pointer({to, 8}));
    window.input->released(PanelPart::Header, pointer({to, 8}));
    rig.settle();
    window.paint();
    other.paint();
    CHECK_EQ(std::string(window.input->rowText(1, kArtist)), std::string("A track 1"));
    CHECK_EQ(std::string(other.input->rowText(1, kArtist)), std::string("A track 1"));
    CHECK(rig.settings->getString(simplaylist_config::getFullKey(simplaylist_config::kColumns), "").find("builtin.title") != std::string::npos);
}

TEST(the_cursor_over_the_header_is_asked_anew) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    const HeaderPlan plan = window.input->headerPlan({600, window.frames.header.h}, {0, 0, 600, 100});
    CHECK(plan.dividers.size() > 1);
    const double edge = plan.cells.at(1).box.right();
    CHECK(window.input->cursorWanted(PanelPart::Header, {edge, 8}));
    CHECK(window.cursor == Cursor::ResizeColumn);
    CHECK(window.input->cursorWanted(PanelPart::Header, {edge, 8}));   // also where it is the same
    CHECK_EQ(window.count("cursor"), 2);
    CHECK(!window.input->cursorWanted(PanelPart::List, {100, 100}));
}

// MARK: - Drags and the clipboard

TEST(a_drag_within_the_panel_moves_the_tracks) {
    for (const bool inside : {false, true}) {                 // the drag ends inside startDrag on Windows, later on the Mac
        reset();
        addAlbums("A", 9);
        Rig rig;
        FakeWindow &window = rig.open();
        const Point from = at(window, 1), to = at(window, 7);
        window.dragEndsInside = inside;
        FakeDrop drop;
        drop.own = drop.entitiesIn = true;
        window.whileDrag = [&] {
            CHECK(window.input->dragOver(drop, to, true) == DropEffect::Copy);
            CHECK(window.input->dragOver(drop, to, false) == DropEffect::Move);
            CHECK(window.paint().dropMark.has_value());
            CHECK(window.input->dropped(drop, to, false));
        };
        window.input->pressed(PanelPart::List, pointer(from));
        window.input->dragged(PanelPart::List, pointer({from.x + 1, from.y + 1}));
        CHECK_EQ(window.count("drag"), 0);
        window.input->dragged(PanelPart::List, pointer({from.x + 9, from.y + 9}));
        window.input->dragged(PanelPart::List, pointer({from.x + 19, from.y + 9}));
        CHECK_EQ(window.count("drag"), 1);
        CHECK_EQ(window.dragged->tracks.get_count(), size_t(1));
        CHECK(window.dragged->positions == std::vector<size_t>{1});
        CHECK_EQ(window.dragged->playlistIndex, std::int64_t(0));
        CHECK(window.dragged->positionsOfActive);
        CHECK(!window.dragged->entities.empty());
        CHECK_EQ(drop.read, 0);                               // its own is not read back
        if (!inside) window.input->dragEnded(DropEffect::Move);
        rig.tell();
        CHECK_EQ(playlists()[0].items.size(), size_t(9));
        CHECK(order(0) == "0 2 3 4 5 6 1 7 8" || order(0) == "0 2 3 4 5 6 7 1 8");
        CHECK(!window.paint().dropMark.has_value());
    }
}

// A corrected layout or the wheel moves the rows under a mouse that hasn't moved.
TEST(a_scroll_under_a_held_button_is_no_drag) {
    reset();
    addAlbums("A", 90);
    Rig rig;
    FakeWindow &window = rig.open();
    const Point from = at(window, 1);
    window.input->pressed(PanelPart::List, pointer(from));
    window.scroll(30);
    window.input->dragged(PanelPart::List, pointer({from.x + 1, from.y}));
    CHECK_EQ(window.count("drag"), 0);
    window.input->dragged(PanelPart::List, pointer({from.x + 9, from.y + 9}));
    CHECK_EQ(window.count("drag"), 1);
    window.input->dragEnded(DropEffect::None);
}

TEST(a_drag_that_cannot_start_leaves_the_mouse_free) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    window.canDrag = false;
    const Point from = at(window, 1);
    window.input->pressed(PanelPart::List, pointer(from));
    window.input->dragged(PanelPart::List, pointer({from.x + 20, from.y + 20}));
    window.input->released(PanelPart::List, pointer({from.x + 20, from.y + 20}));
    CHECK_EQ(window.count("drag"), 1);
    window.input->pressed(PanelPart::List, pointer(from));
    window.input->dragged(PanelPart::List, pointer({from.x + 20, from.y + 20}));
    CHECK_EQ(window.count("drag"), 2);
    window.canDrag = true;
    window.input->dragged(PanelPart::List, pointer({from.x + 21, from.y + 20}));   // the same press still can
    CHECK_EQ(window.count("drag"), 3);
    window.input->dragEnded(DropEffect::None);
}

TEST(a_drag_over_it_is_judged_by_its_types_alone) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    FakeDrop drop;
    CHECK(window.input->dragOver(drop, {300, 100}, false) == DropEffect::None);
    drop.filesIn = true;
    CHECK(window.input->dragOver(drop, {300, 100}, false) == DropEffect::Copy);
    drop.filesIn = false;
    drop.entitiesIn = true;
    CHECK(window.input->dragOver(drop, {300, 100}, false) == DropEffect::Copy);
    CHECK_EQ(drop.read, 0);
    CHECK(window.paint().dropMark.has_value());
    window.input->dragLeft();
    CHECK(!window.paint().dropMark.has_value());
}

TEST(what_only_the_host_can_read_is_asked_of_it) {
    reset();
    addAlbums("A", 9);
    addAlbums("B", 2);
    Rig rig;
    FakeWindow &window = rig.open();
    const metadb_handle_ptr track = playlists()[1].items[0];
    FakeDrop drop;
    CHECK(!window.input->dropped(drop, {300, 390}, false));   // nothing will come
    drop.tracksIn = true;
    drop.hosts.add_item(track);
    CHECK(window.input->dropped(drop, {300, 390}, false));
    CHECK_EQ(playlists()[0].items.size(), size_t(10));
    rig.tell();
    FakeDrop files;
    files.filesIn = files.resolves = true;
    CHECK(window.input->dropped(files, {300, 390}, false));   // returns before the files are read
    CHECK_EQ(playlists()[0].items.size(), size_t(10));
    metadb_handle_list found;
    found.add_item(track);
    files.later(found);
    CHECK_EQ(playlists()[0].items.size(), size_t(11));
    rig.tell();

    FakeDrop late;
    late.filesIn = late.resolves = true;
    CHECK(window.input->dropped(late, {300, 390}, false));
    window.end();
    window.input.reset();
    late.later(found);
    CHECK_EQ(playlists()[0].items.size(), size_t(12));        // without the panel too
}

TEST(files_read_later_go_where_they_were_dropped) {
    for (const bool told : {true, false}) {
        reset();
        addAlbums("A", 9);
        addAlbums("B", 5);
        addAlbums("C", 1);
        Rig rig;
        FakeWindow &window = rig.open();
        metadb_handle_list found;
        found.add_item(playlists()[2].items[0]);
        FakeDrop files;
        files.filesIn = files.resolves = true;
        const Point on = at(window, 3);
        CHECK(window.input->dropped(files, {on.x, on.y - 6}, false));
        active() = 1;
        if (told) rig.tell();                                 // or the panel hasn't heard of the switch yet
        files.later(found);
        CHECK_EQ(order(0), std::string("0 1 2 0 3 4 5 6 7 8"));
        CHECK_EQ(playlists()[1].items.size(), size_t(5));
        CHECK_EQ(playlists()[0].focus, size_t(3));
        rig.tell();
    }
}

TEST(files_for_a_playlist_that_takes_none_are_not_read) {
    reset();
    addAlbums("A", 9);
    playlists()[0].lock = playlist_lock::filter_add;
    Rig rig;
    FakeWindow &window = rig.open();
    FakeDrop files;
    files.filesIn = files.resolves = true;
    CHECK(!window.input->dropped(files, {300, 390}, false));
    CHECK(!files.later);
    playlists()[0].lock = 0;
    CHECK(window.input->dropped(files, {300, 390}, false));
    playlists()[0].lock = playlist_lock::filter_add;          // meanwhile
    metadb_handle_list found;
    found.add_item(playlists()[0].items[0]);
    files.later(found);
    CHECK_EQ(playlists()[0].items.size(), size_t(9));
}

TEST(copy_cut_and_paste) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    CHECK(!window.input->can(PanelCommand::Copy));
    click(rig, window, at(window, 1));
    click(rig, window, at(window, 2), ModPrimary);
    run(rig, window, PanelCommand::Copy);
    CHECK(window.clip.has_value());
    CHECK_EQ(window.clip->tracks.get_count(), size_t(2));
    CHECK_EQ(playlists()[0].items.size(), size_t(9));
    run(rig, window, PanelCommand::Cut);
    CHECK_EQ(order(0), std::string("0 3 4 5 6 7 8"));
    playlists()[0].focus = 1;
    rig.tell();
    auto drop = std::make_unique<FakeDrop>();
    drop->tracksIn = true;
    drop->hosts = window.clip->tracks;
    window.onClipboard = std::move(drop);
    run(rig, window, PanelCommand::Paste);
    CHECK_EQ(order(0), std::string("0 3 1 2 4 5 6 7 8"));
    run(rig, window, PanelCommand::Paste);                   // nothing usable there
    CHECK_EQ(playlists()[0].items.size(), size_t(9));
}

TEST(the_hosts_shortcuts_get_the_selected_tracks) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    run(rig, window, PanelCommand::SelectAll);
    CHECK_EQ(window.input->selectedTracks().get_count(), size_t(9));
    CHECK(window.input->selectionType() == GUID(contextmenu_item::caller_active_playlist_selection));
}

// MARK: - Find

TEST(find_marks_steps_and_leaves_its_match_selected) {
    reset();
    addAlbums("A", 200);
    Rig rig;
    FakeWindow &window = rig.open();
    const double top = window.frames.list.y;
    CHECK(!window.input->can(PanelCommand::FindNext));
    run(rig, window, PanelCommand::Find);
    CHECK_NEAR(window.frames.list.y, top + 32, 0.01);
    CHECK(window.focused == PanelPart::FindBar);
    rig.settle();
    window.input->findEdited("15");                           // 15, 115, 150 to 159
    CHECK_EQ(window.input->findBar().text, std::string("15"));
    CHECK_EQ(window.input->findBar().status, std::string("1 of 12"));
    CHECK(window.input->findBar().canStep && window.input->can(PanelCommand::FindNext));
    const RowPaintPlan plan = window.paint();
    CHECK(rowOf(plan, 15) && rowOf(plan, 15)->current.has_value());
    window.input->findStepped(false);
    CHECK_EQ(window.input->findBar().status, std::string("2 of 12"));
    CHECK(rowOf(window.paint(), 115) != nullptr);
    window.input->findStepped(true);
    CHECK(window.input->shortcut(letter("g", ModPrimary)));
    window.did.clear();
    window.input->findClosed(true);
    rig.settle();
    CHECK_EQ(playlists()[0].focus, size_t(115));
    CHECK(window.focused == PanelPart::List);
    CHECK_NEAR(window.frames.list.y, top, 0.01);
    CHECK(!window.input->can(PanelCommand::FindNext));

    run(rig, window, PanelCommand::Find);
    CHECK_EQ(window.input->findBar().text, std::string("15"));   // it starts with the last search
    rig.settle();
    said();
    window.input->findClosed(false);                          // by its button: selects nothing
    rig.settle();
    CHECK(said().empty());
}

TEST(find_with_no_match_beeps_at_a_step) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    run(rig, window, PanelCommand::Find);
    rig.settle();
    window.input->findEdited("nothing");
    CHECK(!window.input->findBar().canStep);
    window.input->findStepped(false);
    CHECK_EQ(window.count("beep"), 1);
    window.input->findClosed(true);
    CHECK_EQ(selected(0), std::string("000000000"));
}

TEST(find_follows_the_playlist_and_its_edits) {
    reset();
    addAlbums("A", 200);
    addAlbums("B", 20);
    Rig rig;
    FakeWindow &window = rig.open();
    run(rig, window, PanelCommand::Find);
    rig.settle();
    window.input->findEdited("15");
    playlists()[0].items.resize(100);
    playlists()[0].selected.resize(100);
    rig.tell();
    rig.wait(300);
    CHECK_EQ(window.input->findBar().status, std::string("1 of 1"));
    active() = 1;
    rig.tell();
    CHECK_EQ(window.input->findBar().text, std::string("15"));
    CHECK_EQ(window.input->findBar().status, std::string("1 of 1"));
    CHECK(rowOf(window.paint(), 15)->current.has_value());
}

// MARK: - Styles

TEST(the_style_menu_previews_and_takes_it_back) {
    reset();
    addAlbums("A", 60);
    Rig rig;
    FakeWindow &window = rig.open(), &other = rig.open();
    window.whileMenu = [&] {
        window.menu.highlighted(choiceOf(kDisplayStyleRows));
        rig.wait(200);
        CHECK(window.paint().style == kDisplayStyleList);     // the submenu isn't open yet
        window.menu.submenu(kStyleSubmenuId, true);
        window.menu.highlighted(choiceOf(kDisplayStyleRows));
        rig.wait(200);
        CHECK(window.paint().style == kDisplayStyleRows);
        CHECK(window.count("draw now") >= 1);
        CHECK(other.paint().style == kDisplayStyleList);
        CHECK_EQ(rig.get(simplaylist_config::kDisplayStyle), int64_t(-1));
        window.menu.highlighted(0);
        rig.wait(200);
        CHECK(window.paint().style == kDisplayStyleList);     // a title under the pointer
        window.menu.highlighted(choiceOf(kDisplayStyleRows));
        rig.wait(200);
        CHECK(window.paint().style == kDisplayStyleRows);
        window.menu.submenu(kStyleSubmenuId, false);
    };
    menuAt(rig, window, PanelPart::Header, Point{200, 5});
    CHECK(itemOf(window.menuItems, kStyleSubmenuId) != nullptr);
    rig.wait(500);
    CHECK(window.paint().style == kDisplayStyleList);         // nothing was chosen
    CHECK_EQ(rig.get(simplaylist_config::kDisplayStyle), int64_t(-1));
}

TEST(a_chosen_style_is_stored_and_every_panel_has_it) {
    reset();
    addAlbums("A", 60);
    Rig rig;
    FakeWindow &window = rig.open(), &other = rig.open(), &fixed = rig.open({{"jl_style", "list"}});
    window.pick = choiceOf(kDisplayStyleGrid);
    menuAt(rig, window, PanelPart::Header, Point{200, 5});
    rig.settle();
    CHECK_EQ(rig.get(simplaylist_config::kDisplayStyle), int64_t(kDisplayStyleGrid));
    CHECK(window.paint().style == kDisplayStyleGrid);
    CHECK(other.paint().style == kDisplayStyleGrid);
    CHECK(fixed.paint().style == kDisplayStyleList);
    CHECK(!window.frames.headerShown && fixed.frames.headerShown);
}

TEST(the_welcome_sheets_look_shows_and_goes_again) {
    for (const bool keep : {false, true}) {
        reset();
        addAlbums("A", 300);
        Rig rig;
        FakeWindow &window = rig.open(), &fixed = rig.open({{"jl_style", "list"}}), &hidden = rig.open();
        hidden.seen.hidden = true;
        window.scroll(3000);
        const auto first = [&]() -> int64_t {
            for (const PaintRow &row : window.paint().rows) if (row.index >= 0) return row.index;
            return -1;
        };
        const int64_t before = first();
        const auto show = [&](const PreviewLook &look) { for (const auto &panel : rig.panels.alive()) panel->previewLook(look); };
        window.said();
        show({});
        CHECK(window.said().empty());              // nothing to show, so nothing begins
        const PreviewLook rows{.displayStyle = kDisplayStyleRows};
        show(rows);
        CHECK(window.paint().style == kDisplayStyleRows);
        CHECK(fixed.paint().style == kDisplayStyleList && hidden.paint().style == kDisplayStyleList);
        CHECK_EQ(rig.get(simplaylist_config::kDisplayStyle), int64_t(-1));
        window.scroll(500);                                       // the panel stays in use
        const int64_t top = first();
        if (keep) {
            rig.set(simplaylist_config::kDisplayStyle, kDisplayStyleRows);
            rig.settingsWritten();
        }
        for (const auto &panel : rig.panels.alive()) panel->endLook(keep);
        CHECK(window.paint().style == (keep ? kDisplayStyleRows : kDisplayStyleList));
        CHECK(hidden.paint().style == (keep ? kDisplayStyleRows : kDisplayStyleList));
        CHECK(std::abs(first() - top) <= 4);   // it isn't sent back to where the sheet came up
        CHECK(before > top + 20);
        show(rows);
        for (const auto &panel : rig.panels.alive()) panel->endLook(false);
        CHECK(window.paint().style == (keep ? kDisplayStyleRows : kDisplayStyleList));
    }
}

TEST(a_changed_setting_keeps_the_place) {
    reset();
    addAlbums("A", 300);
    Rig rig;
    FakeWindow &window = rig.open();
    window.scroll(3000);
    const RowPaintPlan before = window.paint();
    int64_t top = -1;
    for (const PaintRow &row : before.rows) if (row.index >= 0 && row.box.y >= 3000 && top < 0) top = row.index;
    rig.set(simplaylist_config::kDisplaySize, 2);
    rig.settingsWritten();
    CHECK(rowOf(window.paint(), top) != nullptr);
    CHECK(window.input->lineHeight() > 22);
    rig.set(simplaylist_config::kDisplayStyle, kDisplayStyleRows);
    rig.settingsWritten();
    CHECK(rowOf(window.paint(), top) != nullptr);
}

// MARK: - Links and the Browser

// Browsing on, with a Browser at playlist 1.
void withBrowser(Rig &rig) {
    rig.router.browser = 1;
    rig.router.nowPlaying = 2;
    rig.browsing.applied(true);
}
void browserLists(size_t tracks = 9) {
    addAlbums("A", 9);
    addAlbums("Browser", tracks);
    addAlbums("NowPlaying", 6);
}

TEST(a_link_leads_to_the_search) {
    reset();
    browserLists();
    Rig rig;
    withBrowser(rig);
    FakeWindow &window = rig.open();
    window.reachable = window.searchTakes = true;
    const Point where = at(window, 2, kArtist);
    window.pointer = where;
    window.input->hovered(PanelPart::List, where);
    CHECK(window.cursor == Cursor::Hand);
    CHECK(!window.watching);
    CHECK(window.browserSeen == false);                       // no Browser panel is open
    window.input->pressed(PanelPart::List, pointer(where));
    window.input->released(PanelPart::List, pointer(where));
    CHECK(window.watching && window.ways.empty());            // the click waits: a second one may come
    rig.wait(1000);
    CHECK(!window.watching);
    CHECK_EQ(window.ways.size(), size_t(1));
    if (window.ways.empty()) return;
    CHECK(window.ways[0].kind == BrowserLinks::LinkKind::Artist);
    CHECK_EQ(window.ways[0].location, std::string("file:///m/A/2.flac"));
    window.input->hovered(PanelPart::List, std::nullopt);
    CHECK(window.cursor == Cursor::Arrow);
}

TEST(a_link_on_a_track_that_has_just_gone_leads_nowhere) {
    reset();
    browserLists();
    Rig rig;
    withBrowser(rig);
    FakeWindow &window = rig.open();
    window.reachable = window.searchTakes = true;
    const Point where = at(window, 2, kArtist);
    window.pointer = where;
    window.input->hovered(PanelPart::List, where);
    click(rig, window, where);
    CHECK(window.watching);
    window.asButtonsAsked = [&] {                             // the last look before the link is followed
        window.asButtonsAsked = nullptr;
        playlists()[0].items.erase(playlists()[0].items.begin());
        playlists()[0].selected.erase(playlists()[0].selected.begin());
        rig.announce();                                       // which reaches the panel a turn later
    };
    rig.wait(1000);
    CHECK_EQ(playlists()[0].items.size(), size_t(8));
    CHECK(window.ways.empty());
}

TEST(with_no_search_in_reach_there_is_no_link) {
    reset();
    browserLists();
    Rig rig;
    withBrowser(rig);
    FakeWindow &window = rig.open();
    const Point where = at(window, 2, kArtist);
    window.pointer = where;
    window.input->hovered(PanelPart::List, where);
    CHECK(window.cursor == Cursor::Arrow);
    click(rig, window, where);
    rig.wait(1000);
    CHECK(window.ways.empty());
}

TEST(a_double_click_or_a_menu_takes_the_click_that_waits) {
    for (const bool menu : {false, true}) {
        reset();
        browserLists();
        Rig rig;
        withBrowser(rig);
        FakeWindow &window = rig.open();
        window.reachable = window.searchTakes = true;
        const Point where = at(window, 2, kArtist);
        window.pointer = where;
        window.input->hovered(PanelPart::List, where);
        click(rig, window, where);
        if (menu) {
            menuAt(rig, window, PanelPart::List, where);
        } else {
            click(rig, window, where, 0, 2);
        }
        rig.wait(2000);
        CHECK(window.ways.empty());
    }
}

TEST(a_browser_panel_shows_the_browsers_list) {
    reset();
    browserLists();
    Rig rig;
    withBrowser(rig);
    FakeWindow &window = rig.open({{"jl_bind", "role:browser"}});
    CHECK(window.input->playlist() == size_t(1));
    CHECK(window.frames.bandShown);
    const RoleBandPlan band = window.input->bandPlan({600, window.frames.band.h}, std::nullopt);
    CHECK_EQ(band.text, std::string("Browser"));
    CHECK(rig.panels.browserOnScreen());
    window.seen.hasArea = false;
    CHECK(!rig.panels.browserOnScreen());
    window.seen.hasArea = true;

    click(rig, window, at(window, 3));
    rig.router.asked.clear();
    type(rig, window, pressed(Key::Return));
    CHECK((rig.router.asked == Lines{"fork 9 at 3"}));
    CHECK(!window.input->can(PanelCommand::Remove));
    CHECK(type(rig, window, pressed(Key::Backspace)));        // leads back to the search
    CHECK(window.moves == std::vector<SearchMove>{SearchMove::Back});
    CHECK_EQ(playlists()[1].items.size(), size_t(9));
}

TEST(only_a_fresh_backspace_leads_back_from_the_browser) {
    for (const bool removes : {true, false}) {                // the Mac's keys, and Windows'
        reset();
        browserLists();
        Rig rig;
        rig.parts->keys.backspaceRemoves = removes;
        withBrowser(rig);
        FakeWindow &window = rig.open({{"jl_bind", "role:browser"}});
        click(rig, window, at(window, 3));
        KeyInput held = pressed(Key::Backspace);
        held.repeat = true;
        CHECK(type(rig, window, pressed(Key::Delete)));       // taken, and that is all
        CHECK(type(rig, window, held));
        CHECK(window.input->shortcut(pressed(Key::Delete, ModPrimary)));
        CHECK(window.moves.empty());
        CHECK(type(rig, window, pressed(Key::Backspace)));
        CHECK_EQ(window.moves.size(), size_t(1));
        CHECK(window.input->shortcut(pressed(Key::Backspace, ModPrimary)));
        CHECK(window.input->shortcut(pressed(Key::Backspace, ModPrimary | ModAlt)));
        CHECK_EQ(window.moves.size(), size_t(3));
        CHECK(!window.input->shortcut(pressed(Key::Backspace, ModShift)));
        CHECK_EQ(playlists()[1].items.size(), size_t(9));

        FakeWindow &plain = rig.open();
        click(rig, plain, at(plain, 3));
        CHECK(!plain.input->shortcut(pressed(Key::Backspace, ModPrimary)));
        CHECK_EQ(type(rig, plain, pressed(Key::Backspace)), removes);
        CHECK_EQ(playlists()[0].items.size(), size_t(removes ? 8 : 9));
        CHECK(plain.moves.empty());
    }
}

TEST(the_band_offers_what_is_missing) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open({{"jl_bind", "role:browser"}});
    CHECK(window.paint().noTracks);
    rig.browse(true);
    rig.settle();
    CHECK((rig.router.asked == Lines{"ensure browser"}));     // made as the panel opened
    CHECK(window.input->playlist() == size_t(1));
}

// Back in the Browser (S52).
TEST(the_bands_back_brings_the_screen_before) {
    reset();
    browserLists();
    Rig rig;
    rig.router.writes = true;
    withBrowser(rig);
    FakeWindow &window = rig.open({{"jl_bind", "role:browser"}});
    FakeWindow &plain = rig.open();
    const auto back = [&] { return window.input->bandBack(); };
    const auto box = [&] { return window.input->bandPlan({600, window.frames.band.h}, std::nullopt).textBox; };
    CHECK(back().shown && !back().enabled);
    CHECK(!plain.input->bandBack().shown);
    CHECK_EQ(box().x, 30.0);
    CHECK_EQ(window.input->bandPlan({30, 28}, std::nullopt).textBox.x, 8.0);   // no room for Back, so none for its place
    window.input->bandBackPressed();
    CHECK_EQ(window.count("beep"), 1);

    playlists()[1].focus = 4;
    CHECK(rig.browsing.showTracks(0, {1, 2}));
    rig.settle();
    CHECK(back().enabled);
    CHECK_EQ(titleOf(window, 1), std::string("A track 2"));
    window.input->bandPressed();                                               // [Save], and its note
    CHECK(back().shown && back().enabled);
    window.did.clear();
    rig.router.asked.clear();
    window.input->bandBackPressed();
    rig.settle();
    CHECK((rig.router.asked == Lines{"restore 9"}));
    CHECK_EQ(playlists()[1].items.size(), size_t(9));
    CHECK_EQ(playlists()[1].focus, size_t(4));
    CHECK_EQ(selected(1), std::string("000010000"));
    CHECK_EQ(titleOf(window, 4), std::string("Browser track 4"));
    CHECK(back().shown && !back().enabled);
    CHECK_EQ(window.count("beep"), 0);

    CHECK(rig.browsing.showTracks(0, {3}));
    rig.settle();
    rig.router.locked = true;
    window.input->bandBackPressed();
    CHECK_EQ(window.count("beep"), 1);
    CHECK(back().enabled);
    CHECK_EQ(playlists()[1].items.size(), size_t(1));
    rig.browse(false);
    rig.settle();
    CHECK(!back().shown && !back().enabled);
}

TEST(the_back_key_works_in_any_panel_that_shows_the_browser) {
    reset();
    browserLists();
    Rig rig;
    rig.router.writes = true;
    withBrowser(rig);
    FakeWindow &window = rig.open({{"jl_bind", "role:browser"}});
    KeyInput back;
    back.key = Key::Character;
    back.text = "[";
    back.modifiers = ModPrimary;
    KeyInput held = back;
    held.repeat = true;
    CHECK(!window.input->shortcut(back));                     // nothing to go back to: the menu bar's
    CHECK(window.input->shortcut(held));
    CHECK(rig.browsing.showTracks(0, {1}));
    CHECK(rig.browsing.showTracks(0, {2, 3}));
    rig.settle();
    FakeWindow &plain = rig.open();                           // on A
    rig.router.asked.clear();
    CHECK(!plain.input->shortcut(back));
    CHECK(plain.input->shortcut(held));
    CHECK(window.input->shortcut(held));
    CHECK(rig.router.asked.empty());
    CHECK(window.input->shortcut(back));
    CHECK((rig.router.asked == Lines{"restore 1"}));
    active() = 1;
    rig.tell();
    CHECK(plain.input->shortcut(back));                       // which shows the Browser now, with no band
    CHECK((rig.router.asked == Lines{"restore 1", "restore 9"}));
    CHECK(!plain.input->shortcut(back));
    CHECK_EQ(window.count("beep") + plain.count("beep"), 0);

    CHECK(rig.browsing.showTracks(0, {1}));
    rig.settle();
    rig.router.locked = true;
    CHECK(window.input->shortcut(back));                      // taken, and refused aloud
    CHECK_EQ(window.count("beep"), 1);
}

// The history has the tracks' handles, which must be gone before foobar2000 is.
TEST(the_browsers_history_goes_at_quit) {
    reset();
    browserLists();
    Rig rig;
    rig.router.writes = true;
    withBrowser(rig);
    const metadb_handle_ptr track = playlists()[0].items[1];
    const auto holders = [](const auto &of) -> int64_t {          // the Mac's stand-in counts otherwise
        if constexpr (requires { of.use_count(); }) {
            return of.use_count();
        } else {
            return of->service_add_ref(), of->service_release();
        }
    };
    const auto held = [&] { return holders(track); };
    const int64_t before = held();
    CHECK(rig.browsing.showTracks(0, {1}));
    CHECK(rig.browsing.showTracks(0, {2}));
    rig.settle();
    CHECK_EQ(held(), before + 1);
    CHECK(rig.browsing.canGoBack() && rig.browsing.browserHold());
    rig.browsing.stop();
    CHECK_EQ(held(), before);
    CHECK(!rig.browsing.canGoBack() && !rig.browsing.goBack() && !rig.browsing.browserHold());
}

TEST(the_band_saves_and_says_so_for_a_while) {
    reset();
    browserLists();
    Rig rig;
    withBrowser(rig);
    FakeWindow &window = rig.open({{"jl_bind", "role:browser"}});
    const auto text = [&] { return window.input->bandPlan({600, window.frames.band.h}, std::nullopt).text; };
    CHECK_EQ(window.input->bandButton().title, std::string(kBandSaveTitle));
    CHECK_EQ(window.input->bandButton().toolTip, std::string(kBandSaveToolTip));
    rig.router.asked.clear();
    window.input->bandPressed();
    CHECK((rig.router.asked == Lines{"save 1 as Browser copy"}));
    CHECK_EQ(text(), std::string("Saved as Browser copy"));
    CHECK(window.input->bandButton().title.empty());
    rig.wait(3100);
    CHECK_EQ(text(), std::string("Browser"));
    CHECK(window.count("redraw 2") >= 2);
}

TEST(a_bound_panel_names_its_playlist) {
    reset();
    addAlbums("A", 9);
    addAlbums("B", 6);
    Rig rig;
    const std::string guid = playlistRefAt(1)->toString();
    FakeWindow &window = rig.open({{"jl_bind", "guid:{" + guid + "}"}});
    const auto text = [&] { return window.input->bandPlan({600, window.frames.band.h}, std::nullopt).text; };
    CHECK_EQ(text(), std::string("B"));
    CHECK(window.input->playlist() == size_t(1));
    CHECK_EQ(titleOf(window, 5), std::string("B track 5"));
    playlists()[1].name = "Other";
    rig.tell();
    CHECK_EQ(text(), std::string("Other"));
    menuAt(rig, window, PanelPart::Band, Point{20, 5});
    CHECK(window.menu.layoutItems);
    CHECK_EQ(window.count("menu 2"), 1);
    CHECK_EQ(window.menu.items.size(), size_t(1));
    CHECK_EQ(window.menu.items[0].title, std::string("SimPlaylist Preferences\xe2\x80\xa6"));

    FakeWindow &gone = rig.open({{"jl_bind", "guid:{00000000-0000-0000-0000-0000000000AB}"}});
    CHECK_EQ(gone.input->bandPlan({600, 28}, std::nullopt).text, std::string("Playlist not found"));
    CHECK(gone.paint().noTracks);
    click(rig, window, at(window, 4));
    CHECK_EQ(selected(1), std::string("000010"));
    CHECK_EQ(selected(0), std::string("000000000"));
    CHECK(rig.callbacks->events().isWatched(*playlistRefAt(1)));
    window.input->closed();
    CHECK(!rig.callbacks->events().isWatched(*playlistRefAt(1)));
}

TEST(the_list_with_the_focus_has_the_hosts_selection) {
    reset();
    addAlbums("A", 9);
    addAlbums("B", 6);
    Rig rig;
    const std::string guid = playlistRefAt(1)->toString();
    FakeWindow &window = rig.open(), &bound = rig.open({{"jl_bind", "guid:{" + guid + "}"}});
    const auto holders = [](const std::string &what) {
        const Lines all = std::exchange(log(), {});
        return std::count_if(all.begin(), all.end(), [&](const std::string &line) { return line.starts_with("holder ") && line.find(what) != std::string::npos; });
    };
    window.focusTo(PanelPart::FindBar);
    bound.focusTo(PanelPart::FindBar);
    click(rig, bound, at(bound, 2));
    holders("");
    bound.focusTo(PanelPart::List);
    CHECK_EQ(holders("sets"), 1);                             // its own tracks
    bound.focusTo(PanelPart::FindBar);
    window.focusTo(PanelPart::List);
    CHECK_EQ(holders("tracks"), 1);                           // the active playlist's
}

TEST(its_own_focus_that_comes_back_late_moves_nothing) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    click(rig, window, at(window, 1));
    CHECK_EQ(playlists()[0].focus, size_t(1));
    const auto focus = [&] { const auto ring = window.paint().focus; return ring ? ring->line.y : -1; };
    const auto comes = [](size_t to) {
        eachSingle(playlist_callback_single::flag_on_item_focus_change, [to](playlist_callback_single &c) { c.on_item_focus_change(0, to); });
    };
    comes(1);                                                 // its own, on its way as the next key comes
    window.input->key(pressed(Key::Down));
    const double ahead = focus();
    rig.tell();
    CHECK_EQ(playlists()[0].focus, size_t(2));
    CHECK_EQ(focus(), ahead);
    comes(6);                                                 // from elsewhere
    rig.settle();
    CHECK(focus() != ahead);
}

TEST(a_shifted_click_does_not_reach_back_to_another_playlist) {
    reset();
    addAlbums("A", 9);
    addAlbums("B", 9);
    playlists()[1].focus = 3;
    Rig rig;
    FakeWindow &window = rig.open();
    click(rig, window, at(window, 7));
    active() = 1;
    rig.tell();
    click(rig, window, at(window, 4), ModShift);
    CHECK_EQ(selected(1), std::string("000010000"));
}

TEST(the_quit_lets_go_of_every_track) {
    for (const int with : {0, 1, 2, 3}) {
        reset();
        addAlbums("A", 9);
        Rig rig;
        if (with == 2) rig.set(simplaylist_config::kDisplayStyle, kDisplayStyleGrid);
        const metadb_handle_ptr track = playlists()[0].items[with == 2 ? 3 : 4];   // an open album is known by its first
        const int64_t before = holdersOf(track);
        FakeWindow &window = rig.open();
        const Point where = with == 2 ? Point{} : at(window, 4);
        if (with == 1) window.input->pressed(PanelPart::List, pointer(where));
        if (with == 2) {                                      // the album is open
            const Rect tile = window.paint().tiles.at(1).cover;
            click(rig, window, {tile.x + tile.w / 2, tile.y + tile.h / 2});
            CHECK(window.paint().block.has_value());
        }
        if (with == 3) {
            window.input->pressed(PanelPart::List, pointer(where));
            window.input->dragged(PanelPart::List, pointer({where.x + 20, where.y + 20}));
            window.dragged.reset();
        }
        CHECK(holdersOf(track) > before);
        window.input->quitting();
        CHECK_EQ(holdersOf(track), before);
    }
}

TEST(the_holder_follows_the_focus) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    const auto holders = [] {
        Lines all = std::exchange(log(), {});
        std::erase_if(all, [](const std::string &line) { return !line.starts_with("holder "); });
        return all;
    };
    window.focusTo(PanelPart::FindBar);
    CHECK(rowOf(window.paint(), 0) != nullptr);
    holders();
    window.focusTo(PanelPart::List);
    rig.settle();
    window.end();
    window.input.reset();
    CHECK((holders() == Lines{"holder 1 goes"}));             // given back with the panel
}

// MARK: - Editing a tag

struct Editing : Rig {
    FakeWindow *window = nullptr;
    // A second, slow click on the title of a focused track.
    void ask(int64_t track, int place = kTitle) {
        const Point where = at(*window, track, place);
        window->pointer = where;
        for (int i = 0; i < 2; i++) {
            const double now = std::chrono::duration<double>(clock->awake()).count();
            window->input->pressed(PanelPart::List, pointer(where, 0, 1, now));
            window->input->released(PanelPart::List, pointer(where, 0, 1, now));
            wait(2000);                                       // the click waits for a second one, then the tag is read
        }
    }
    FakeWindow &opened() {
        window = &open();
        ask(1);
        CHECK(window->field.has_value());
        said();
        window->did.clear();
        return *window;
    }
};

TEST(a_tag_is_edited_in_its_cell) {
    reset();
    addAlbums("A", 9);
    Editing rig;
    FakeWindow &window = rig.opened();
    if (!window.field) return;
    CHECK_EQ(window.field->text, std::string("A track 1"));
    CHECK_EQ(window.field->spoken, std::string("Edit Title of A track 1"));
    const RowPaintPlan plan = window.paint();
    const PaintRow *row = rowOf(plan, 1);
    CHECK(row && window.field->frame.y >= row->box.y - 3 && window.field->frame.bottom() <= row->box.bottom() + 3);
    window.typed = "Better";
    window.endField(TagFieldEnd::Return);
    CHECK_EQ(writes(), size_t(1));
    CHECK(written("TITLE") == std::vector<std::string>{"Better"});
    CHECK(!window.field.has_value());
    CHECK_EQ(window.count("field closes at once"), 1);
}

TEST(a_tag_is_edited_in_a_list_that_has_scrolled) {
    for (const char *style : {"list", "rows"}) {
        reset();
        addAlbums("A", 300);
        Editing rig;
        rig.window = &rig.open({{"jl_style", style}});
        FakeWindow &window = *rig.window;
        window.scroll(900);
        const RowPaintPlan plan = window.paint();
        int64_t track = -1;
        for (const PaintRow &row : plan.rows) {
            if (row.box.y > window.offset.y + 60 && !row.texts.empty()) track = std::max(track, (int64_t)row.index);
        }
        CHECK(track > 9);
        if (track < 0) continue;
        rig.ask(track, std::string(style) == "rows" ? BrowserLinks::kTitleLinePlace : kTitle);
        CHECK(window.field.has_value());
        if (window.field) CHECK_EQ(window.field->text, "A track " + std::to_string(track));
    }
}

TEST(a_tag_that_cannot_be_saved_leaves_the_field_after_return_alone) {
    reset();
    addAlbums("A", 9);
    Editing rig;
    FakeWindow &window = rig.opened();
    window.typed = "A\xFF";                                    // not UTF-8
    window.endField(TagFieldEnd::Return);
    CHECK(window.field.has_value());
    CHECK_EQ(window.count("beep"), 1);
    window.endField(TagFieldEnd::Left);
    CHECK(!window.field.has_value());                         // closed at once, and nothing asked of it later
    CHECK_EQ(window.count("beep"), 1);
    rig.settle();
    CHECK_EQ(window.count("beep"), 2);                        // the save came a turn later
    CHECK_EQ(writes(), size_t(0));
}

TEST(escape_saves_nothing_and_leaving_saves_a_turn_later) {
    reset();
    addAlbums("A", 9);
    Editing rig;
    FakeWindow &window = rig.opened();
    window.typed = "Better";
    window.endField(TagFieldEnd::Escape);
    rig.settle();
    CHECK(said().empty());
    CHECK(!window.field.has_value());
    rig.ask(1);
    CHECK(window.field.has_value());
    said();
    window.typed = "Better";
    window.endField(TagFieldEnd::Left);
    CHECK_EQ(writes(), size_t(0));
    rig.settle();
    CHECK_EQ(writes(), size_t(1));
    CHECK_EQ(window.count("field closes at once"), 1);        // Escape's
}

TEST(leaving_an_emptied_field_keeps_the_tag_and_return_removes_it) {
    reset();
    addAlbums("A", 9);
    Editing rig;
    FakeWindow &window = rig.opened();
    for (const char *nothing : {"", "  ", " ; "}) {
        window.typed = nothing;
        window.endField(TagFieldEnd::Left);
        CHECK(!window.field.has_value());
        rig.settle();
        CHECK_EQ(writes(), size_t(0));
        rig.ask(1);
        CHECK(window.field.has_value());
        said();
    }
    window.typed = "";
    window.endField(TagFieldEnd::Return);
    CHECK_EQ(writes(), size_t(1));
    CHECK(written("TITLE").empty());
}

TEST(a_menu_a_press_and_a_drop_end_the_field) {
    for (const int how : {0, 1, 2}) {
        reset();
        addAlbums("A", 9);
        Editing rig;
        FakeWindow &window = rig.opened();
        window.typed = "Better";
        FakeDrop drop;
        if (how == 0) menuAt(rig, window, PanelPart::List, at(window, 4));
        if (how == 1) window.input->pressed(PanelPart::List, pointer(at(window, 4)));
        if (how == 2) window.input->dropped(drop, at(window, 4), false);
        CHECK(!window.field.has_value());
        rig.settle();
        CHECK_EQ(writes(), size_t(1));
    }
}

TEST(the_header_leaves_an_open_field_alone_until_it_sorts) {
    for (const int how : {0, 1, 2}) {
        reset();
        addAlbums("A", 9);
        Editing rig;
        FakeWindow &window = rig.opened();
        window.typed = "Better";
        const auto cell = [&] { return window.input->headerPlan({window.frames.header.w, window.frames.header.h}, {0, 0, 2000, 100}).cells.at(3).box; };
        const Rect was = cell();
        if (how == 0) {
            window.input->pressed(PanelPart::Header, pointer({was.right(), 8}));
            window.input->dragged(PanelPart::Header, pointer({was.right() + 33, 8}));
            window.input->released(PanelPart::Header, pointer({was.right() + 33, 8}));
            CHECK_NEAR(cell().w, was.w + 33, 0.01);
        }
        if (how == 1) menuAt(rig, window, PanelPart::Header, Point{was.x + 20, 8});
        if (how == 2) {
            const PanelPointer p = pointer({(double)columnX(window, kTitle), 8});
            window.input->pressed(PanelPart::Header, p);
            window.input->released(PanelPart::Header, p);
        }
        rig.settle();
        CHECK_EQ(window.field.has_value(), how != 2);
        CHECK_EQ(writes(), size_t(how == 2 ? 1 : 0));
    }
}

TEST(the_field_moves_with_the_document_and_goes_when_its_track_does) {
    reset();
    addAlbums("A", 300);
    Editing rig;
    FakeWindow &window = rig.opened();
    if (!window.field) return;
    const Rect was = window.field->frame;
    window.input->wheel({.dy = -1, .modifiers = ModMacControl}, WheelPhase::None);   // the covers' column gets wider
    CHECK(window.field.has_value());
    CHECK_NEAR(window.field->frame.x, was.x + 10, 0.01);
    window.scroll(30);
    CHECK_NEAR(window.field->frame.y, was.y, 0.01);           // in the document's points
    playlists()[0].items.erase(playlists()[0].items.begin() + 1);
    playlists()[0].selected.erase(playlists()[0].selected.begin() + 1);
    rig.tell();
    CHECK(!window.field.has_value());
    CHECK_EQ(writes(), size_t(0));
}

TEST(a_field_that_cannot_have_the_focus_is_no_field) {
    reset();
    addAlbums("A", 9);
    Editing rig;
    rig.window = &rig.open();
    rig.window->takesTagField = false;
    rig.ask(1);
    CHECK(rig.window->count("field opens") >= 1);
    menuAt(rig, *rig.window, PanelPart::List, at(*rig.window, 4));
    CHECK_EQ(rig.window->count("field closes"), 0);
}

TEST(a_file_that_cannot_be_written_opens_no_field) {
    reset();
    addAlbums("A", 9);
    Editing rig;
    std::string asked;
    rig.parts->mayWrite = [&](const std::string &path) { return asked = path, false; };
    rig.window = &rig.open();
    rig.ask(1);
    CHECK(!rig.window->field.has_value());
    CHECK(asked.find("1.flac") != std::string::npos);
}

TEST(configured_anew_it_saves_what_is_typed_in_a_tag) {
    for (const bool left : {false, true}) {
        reset();
        addAlbums("A", 9);
        Editing rig;
        FakeWindow &window = rig.opened();
        window.typed = "Better";
        if (left) window.endField(TagFieldEnd::Left);         // its save is still to come
        window.input->configure({{"jl_style", "rows"}});
        CHECK(!window.field.has_value());
        CHECK_EQ(writes(), size_t(1));
        rig.settle();
        CHECK_EQ(writes(), size_t(1));
        if (writes() == 1) CHECK(written("TITLE") == std::vector<std::string>{"Better"});
    }
}

TEST(a_field_left_as_the_panel_hides_saves_nothing) {
    reset();
    addAlbums("A", 9);
    Editing rig;
    FakeWindow &window = rig.opened();
    window.typed = "Better";
    window.endField(TagFieldEnd::Left);
    window.seen.hidden = true;
    window.input->sceneChanged();
    rig.settle();
    CHECK_EQ(writes(), size_t(0));
}

TEST(a_minimised_window_keeps_the_field_and_what_is_typed) {
    for (const bool wholeApp : {false, true}) {               // or every window of the program is hidden
        reset();
        addAlbums("A", 9);
        Editing rig;
        FakeWindow &window = rig.opened();
        window.typed = "Better";
        const PanelScene shown = window.seen;
        window.seen.windowActive = false;
        window.seen.windowMinimised = !wholeApp;
        window.seen.windowShown = !wholeApp;
        window.input->sceneChanged();
        rig.settle();
        CHECK(window.field.has_value());
        window.seen = shown;
        window.input->sceneChanged();
        rig.settle();
        CHECK(window.field.has_value());
        CHECK_EQ(writes(), size_t(0));
        if (!window.field) continue;
        window.endField(TagFieldEnd::Return);
        CHECK_EQ(writes(), size_t(1));
        if (writes() == 1) CHECK(written("TITLE") == std::vector<std::string>{"Better"});
    }
}

TEST(another_look_or_playlist_ends_the_field_unsaved_and_the_rest_leaves_it) {
    struct Case { const char *name; bool ends; std::function<void(Rig &)> act; };
    const Case cases[] = {
        {"another row size", true, [](Rig &rig) { rig.set(simplaylist_config::kDisplaySize, 2); rig.settingsWritten(); }},
        {"another style", true, [](Rig &rig) { rig.set(simplaylist_config::kDisplayStyle, kDisplayStyleRows); rig.settingsWritten(); }},
        {"another playlist", true, [](Rig &rig) { active() = 1; rig.tell(); }},
        {"the same settings again", false, [](Rig &rig) { rig.settingsWritten(); }},
        {"a new track playing", false, [](Rig &rig) { world::setPlaying(0, 1); rig.callbacks->events().newTrack(); }},
        {"another track's tags", false, [](Rig &rig) { rig.tellTags(0, 5); }},
    };
    for (const Case &c : cases) {
        reset();
        addAlbums("A", 9);
        addAlbums("B", 6);
        Editing rig;
        FakeWindow &window = rig.opened();
        window.typed = "Better";
        c.act(rig);
        rig.settle();
        CHECK_EQ(std::string(c.name) + (window.field ? " leaves it" : " ends it"), std::string(c.name) + (c.ends ? " ends it" : " leaves it"));
        CHECK_EQ(writes(), size_t(0));
        CHECK_EQ(window.typed, std::string("Better"));
    }
}

TEST(a_field_in_a_panel_that_hides_or_leaves_its_window_goes) {
    for (const bool hides : {false, true}) {
        reset();
        addAlbums("A", 9);
        Editing rig;
        FakeWindow &window = rig.opened();
        window.typed = "Better";
        if (hides) window.seen.hidden = true;
        else window.seen = {};
        window.input->sceneChanged();
        CHECK(!window.field.has_value());
        rig.settle();
        CHECK_EQ(writes(), size_t(0));
    }
}

TEST(a_tag_read_too_late_opens_no_field) {
    for (const int change : {0, 1, 2}) {                      // none, one before the read's answer, one that the answer finds waiting
        reset();
        addAlbums("A", 9);
        Editing rig;
        FakeWindow &window = rig.open();
        const Point where = at(window, 1);
        window.pointer = where;
        const auto press = [&] {
            const PanelPointer p = pointer(where, 0, 1, std::chrono::duration<double>(rig.clock->awake()).count());
            window.input->pressed(PanelPart::List, p);
            window.input->released(PanelPart::List, p);
            rig.tell();
        };
        press();
        rig.wait(2000);
        press();
        rig.executor->advance(Millis(2000));                  // the read is asked for and stays out
        CHECK(!window.field.has_value());
        const auto edit = [&] {
            playlists()[0].items.erase(playlists()[0].items.begin());
            playlists()[0].selected.erase(playlists()[0].selected.begin());
            rig.announce();
        };
        if (change == 1) edit();
        rig.executor->runWorkers();
        if (change == 2) edit();
        rig.settle();
        CHECK_EQ(window.field.has_value(), change == 0);
    }
}

TEST(the_quit_lets_go_of_the_field_and_saves_no_tag) {
    reset();
    addAlbums("A", 9);
    Editing rig;
    FakeWindow &window = rig.opened();
    window.typed = "Better";
    window.input->quitting();
    CHECK(!window.field.has_value());
    rig.settle();
    CHECK_EQ(writes(), size_t(0));
}

// MARK: - The status pill

struct WithStatus : Rig {
    WithStatus() { statuses.now = lineOf("Scanning 3 of 12"), statuses.all = {operation(1, "Scan"), operation(2, "Copy")}; }
    void drawn(FakeWindow &window) {
        window.paint();
        window.input->firstDrawn();
        wait(1000);
        window.did.clear();
    }
};

TEST(the_line_goes_to_one_panel_and_its_press_opens_the_list) {
    reset();
    addAlbums("A", 9);
    WithStatus rig;
    FakeWindow &window = rig.open(), &other = rig.open();
    rig.drawn(window);
    rig.drawn(other);
    CHECK(window.pill.has_value() != other.pill.has_value());
    FakeWindow &shown = window.pill ? window : other;
    if (!shown.pill) return;
    CHECK_EQ(shown.input->pillPlan({shown.pill->w, shown.pill->h}).text->text, std::string("Scanning 3 of 12"));
    CHECK(shown.input->spoken(PanelPart::StatusPill).find("Scanning 3 of 12") != std::string::npos);
    shown.input->pressed(PanelPart::StatusPill, pointer({5, 5}, 0, 1, 7));
    CHECK(shown.listOpen);
    CHECK_EQ(shown.rows.size(), size_t(2));
    shown.closeList(7.5);                                     // by a press on the pill, which comes to the pill too
    shown.input->pressed(PanelPart::StatusPill, pointer({5, 5}, 0, 1, 7.5));
    CHECK(!shown.listOpen);
    shown.input->pressed(PanelPart::StatusPill, pointer({5, 5}, 0, 1, 8));
    CHECK(shown.listOpen);
}

TEST(configured_anew_the_panel_closes_its_list_and_has_its_pill_again) {
    reset();
    addAlbums("A", 9);
    WithStatus rig;
    FakeWindow &window = rig.open();
    rig.drawn(window);
    CHECK(window.pill.has_value());
    window.input->pressed(PanelPart::StatusPill, pointer({5, 5}, 0, 1, 7));
    CHECK(window.listOpen);
    window.input->configure({{"jl_style", "rows"}});
    CHECK(!window.listOpen);
    CHECK(!window.pill.has_value());
    rig.wait(1000);
    CHECK(window.pill.has_value());
    CHECK(!window.listOpen);
    window.input->pressed(PanelPart::StatusPill, pointer({5, 5}, 0, 1, 9));
    CHECK(window.listOpen);
    rig.statuses.now.reset();
    rig.statuses.all.clear();
    window.closeList(std::nullopt);
    rig.statuses.changed();
    rig.wait(5000);
    CHECK(!window.pill.has_value());
}

TEST(a_screen_reader_opens_and_closes_the_list) {
    reset();
    addAlbums("A", 9);
    WithStatus rig;
    FakeWindow &window = rig.open();
    CHECK(!window.input->pillPressed());                      // no line yet
    rig.drawn(window);
    CHECK(window.input->pillPressed());
    CHECK(!window.input->pillPressed());
    CHECK_EQ(window.count("list closes"), 1);
    window.listCanOpen = false;
    CHECK(!window.input->pillPressed());
    window.listCanOpen = true;
    CHECK(window.input->pillPressed());
    rig.statuses.now.reset();
    rig.statuses.changed();
    rig.wait(5000);
    CHECK(window.listOpen && window.pill.has_value());        // the last line stays under an open list
    window.closeList(std::nullopt);
    rig.wait(1000);
    CHECK(!window.pill.has_value());
}

TEST(a_list_too_small_for_the_pill_closes_what_it_opened) {
    reset();
    addAlbums("A", 9);
    WithStatus rig;
    FakeWindow &window = rig.open();
    rig.drawn(window);
    window.input->pillPressed();
    CHECK(window.listOpen);
    window.resize({40, 400});
    CHECK(!window.pill.has_value());
    CHECK(!window.listOpen);
    window.resize({600, 400});
    CHECK(window.pill.has_value());
    CHECK(!window.listOpen);
}

TEST(the_list_says_there_is_nothing_and_shows_times) {
    reset();
    addAlbums("A", 9);
    WithStatus rig;
    rig.statuses.all = {operation(1, "Scan")};
    rig.statuses.all[0].state = status::State::Succeeded;
    rig.statuses.all[0].endedMs = std::chrono::duration_cast<Millis>(rig.clock->wall().time_since_epoch()).count() + 3 * 3600 * 1000;
    FakeWindow &window = rig.open();
    rig.drawn(window);
    window.input->pillPressed();
    CHECK_EQ(window.rows.size(), size_t(1));
    if (!window.rows.empty()) CHECK_EQ(window.rows[0].time, std::string("Done 3.0 am"));
    constexpr int64_t kDay = 24 * 3600 * 1000;
    const std::string today = rig.parts->services.calendar->displayDate(rig.clock->wall());
    for (const int64_t days : {-3, 1}) {                      // each beside one of today, which has no date
        rig.statuses.all[0].endedMs += days * kDay;
        window.input->pillPressed();
        window.input->pillPressed();
        if (window.rows.empty()) continue;
        const std::string &time = window.rows[0].time;
        CHECK(time.starts_with("Done ") && time.ends_with(", 3.0 am") && time.find(today) == std::string::npos);
        CHECK_EQ(time.size(), std::string("Done 2001-01-01, 3.0 am").size());
        rig.statuses.all[0].endedMs -= days * kDay;
    }
    window.input->pillPressed();
    rig.statuses.all.clear();
    window.input->pillPressed();
    CHECK_EQ(window.rows.size(), size_t(1));
    if (!window.rows.empty()) CHECK(window.rows[0].message);
}

TEST(a_hidden_panel_gives_the_line_to_another) {
    reset();
    addAlbums("A", 9);
    WithStatus rig;
    FakeWindow &window = rig.open();
    rig.drawn(window);
    CHECK(window.pill.has_value());
    window.input->pillPressed();
    window.seen.hidden = true;
    window.input->sceneChanged();
    CHECK(!window.listOpen);
    FakeWindow &other = rig.open();
    rig.drawn(other);
    CHECK(other.pill.has_value());
    other.end();
    window.seen.hidden = false;
    window.input->sceneChanged();
    rig.wait(2000);
    CHECK(window.pill.has_value());
}

// MARK: - Covers, tips and commands

TEST(the_window_hears_that_a_command_has_come_or_gone) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    CHECK(!window.input->can(PanelCommand::Remove));
    click(rig, window, at(window, 2));
    CHECK(window.input->can(PanelCommand::Remove));
    CHECK(window.count("commands") >= 1);
    run(rig, window, PanelCommand::Find);
    rig.wait(100);
    window.did.clear();
    window.input->findEdited("3");
    CHECK(window.input->can(PanelCommand::FindNext));
    CHECK(window.count("commands") >= 1);
    window.did.clear();
    window.input->findClosed(false);
    CHECK(!window.input->can(PanelCommand::FindNext));
    CHECK(window.count("commands") >= 1);
    window.did.clear();
    playlists()[0].items.clear();
    playlists()[0].selected.clear();
    rig.tell();
    CHECK(!window.input->can(PanelCommand::SelectAll));
    CHECK(window.count("commands") >= 1);
    addAlbums("B", 1);
    rig.tell();
    window.did.clear();
    playlists()[0].items = playlists()[1].items;
    playlists()[0].selected = {false};
    rig.tell();
    CHECK(window.input->can(PanelCommand::SelectAll));
    CHECK(window.count("commands") >= 1);
}

TEST(tips_name_the_column_and_the_album) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    rig.set(simplaylist_config::kHeaderDisplayStyle, 3);
    FakeWindow &window = rig.open();
    window.input->hovered(PanelPart::Header, Point{(double)columnX(window, kTitle), 8});
    CHECK_EQ(window.tip, std::string("Title"));
    window.input->hovered(PanelPart::Header, std::nullopt);
    CHECK_EQ(window.tip, std::string());
    const ToolTip tip = window.input->listToolTip({10, 10});
    CHECK(tip.text.find("A 0") != std::string::npos);
    CHECK(tip.over.contains({10, 10}));
    CHECK(window.input->listToolTip(at(window, 2)).text.empty());
    playlists()[0].focus = 4;
    rig.tell();
    CHECK(window.input->spoken(PanelPart::List).find("A 1") != std::string::npos);
}

// MARK: - More of the links

TEST(what_the_user_does_meanwhile_ends_the_wait_of_a_click) {
    for (int how = 0; how < 6; how++) {
        reset();
        browserLists();
        Rig rig;
        withBrowser(rig);
        FakeWindow &window = rig.open();
        window.reachable = window.searchTakes = true;
        const Point where = at(window, 2, kArtist);
        window.pointer = where;
        window.input->hovered(PanelPart::List, where);
        window.input->pressed(PanelPart::List, pointer(where));
        window.input->released(PanelPart::List, pointer(where));
        CHECK(window.watching);
        if (how == 0) window.input->sawInput(InputSeen::Press, 0);
        if (how == 1) window.input->sawInput(InputSeen::Key, 0);
        if (how == 2) window.input->wheel({.dy = 3}, WheelPhase::None);
        if (how == 3) window.queued = true;                   // seen only as the wait ends
        if (how == 4) window.buttons = true;
        if (how == 5) window.input->sawInput(InputSeen::Modifiers, 0);   // which ends nothing
        CHECK_EQ(window.watching, how >= 3);
        rig.wait(1000);
        CHECK_EQ(window.ways.size(), size_t(how == 5));
    }
}

TEST(under_another_view_there_is_no_link) {
    reset();
    browserLists();
    Rig rig;
    withBrowser(rig);
    FakeWindow &window = rig.open();
    window.reachable = window.searchTakes = window.covered = true;
    const Point where = at(window, 2, kArtist);
    window.pointer = where;
    window.input->hovered(PanelPart::List, where);
    CHECK(window.cursor == Cursor::Arrow);
}

TEST(a_way_that_no_search_takes_beeps) {
    reset();
    browserLists();
    Rig rig;
    withBrowser(rig);
    FakeWindow &window = rig.open();
    window.reachable = true;
    const Point where = at(window, 2, kArtist);
    window.pointer = where;
    window.input->hovered(PanelPart::List, where);
    click(rig, window, where);
    rig.wait(1000);
    CHECK_EQ(window.ways.size(), size_t(1));
    CHECK_EQ(window.count("beep"), 1);
}

TEST(keys_of_the_browsers_list_lead_to_its_search) {
    reset();
    browserLists();
    playlists()[1].focus = 0;
    Rig rig;
    withBrowser(rig);
    FakeWindow &window = rig.open({{"jl_bind", "role:browser"}});
    window.searchTakes = true;
    CHECK(type(rig, window, pressed(Key::Up)));
    CHECK(type(rig, window, pressed(Key::Left)));
    CHECK(type(rig, window, pressed(Key::Right)));
    CHECK((window.moves == std::vector<SearchMove>{SearchMove::Field, SearchMove::PreviousSource, SearchMove::NextSource}));
    window.searchTakes = false;
    CHECK(!type(rig, window, pressed(Key::Right)));
}

// MARK: - More of the drags

TEST(a_drag_of_what_cannot_be_read_says_so) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    const Point from = at(window, 1);
    window.input->pressed(PanelPart::List, pointer(from));
    playlists().clear();                                      // and nobody has said so yet
    active() = SIZE_MAX;
    window.input->dragged(PanelPart::List, pointer({from.x + 20, from.y + 20}));
    CHECK(window.dragged.has_value());
    if (!window.dragged) return;
    CHECK(!window.dragged->captured);
    CHECK_EQ(window.dragged->tracks.get_count(), size_t(0));
    FakeDrop own;
    own.own = own.entitiesIn = true;
    CHECK(!window.input->dropped(own, from, false));
    window.input->dragEnded(DropEffect::None);
}

TEST(the_browser_gives_up_no_track_to_a_move) {
    reset();
    browserLists();
    Rig rig;
    withBrowser(rig);
    FakeWindow &window = rig.open(), &browser = rig.open({{"jl_bind", "role:browser"}});
    FakeDrop drop;
    drop.own = drop.entitiesIn = true;
    const Point from = at(browser, 1), to = at(window, 7);
    browser.input->pressed(PanelPart::List, pointer(from));
    browser.input->dragged(PanelPart::List, pointer({from.x + 20, from.y + 20}));
    CHECK(window.input->dragOver(drop, to, false) == DropEffect::Copy);
    CHECK(browser.input->dragOver(drop, at(browser, 7), false) == DropEffect::Move);   // its own order may change
    CHECK(window.input->dropped(drop, to, false));
    browser.input->dragEnded(DropEffect::Copy);
    rig.tell();
    CHECK_EQ(playlists()[0].items.size(), size_t(10));
    CHECK_EQ(playlists()[1].items.size(), size_t(9));
}

TEST(what_a_move_does_is_asked_anew_for_another_playlist_and_drag) {
    reset();
    browserLists();
    Rig rig;
    withBrowser(rig);
    FakeWindow &window = rig.open(), &source = rig.open({{"jl_bind", "role:nowplaying"}});
    FakeDrop drop;
    drop.own = drop.entitiesIn = true;
    const Point from = at(source, 1), to = at(window, 7);
    source.input->pressed(PanelPart::List, pointer(from));
    source.input->dragged(PanelPart::List, pointer({from.x + 20, from.y + 20}));
    CHECK(window.input->dragOver(drop, to, false) == DropEffect::Move);
    active() = 1;                                             // the Browser comes under it
    rig.tell();
    CHECK(window.input->dragOver(drop, to, false) == DropEffect::Copy);
    window.input->dragLeft();
    rig.router.browser = 0;                                   // and is another playlist as it comes back
    CHECK(window.input->dragOver(drop, to, false) == DropEffect::Move);
    source.input->dragEnded(DropEffect::None);
}

TEST(a_panel_that_closes_during_its_drag_still_gives_the_tracks) {
    for (const bool quits : {false, true}) {                  // before the drag has ended
        reset();
        browserLists();
        Rig rig;
        withBrowser(rig);
        FakeWindow &window = rig.open(), &source = rig.open({{"jl_bind", "role:nowplaying"}});
        const Point from = at(source, 1), to = at(window, 7);
        source.input->pressed(PanelPart::List, pointer(from));
        source.input->dragged(PanelPart::List, pointer({from.x + 20, from.y + 20}));
        CHECK(source.dragged.has_value());
        source.dragged.reset();
        source.end();
        FakeDrop drop;
        drop.own = drop.entitiesIn = true;
        CHECK(window.input->dragOver(drop, to, false) == DropEffect::Move);
        window.input->dragLeft();
        if (quits) {
            window.end();
            CHECK(ownDrag().capture.has_value());
            rig.callbacks->quit();
        } else {
            source.input->dragEnded(DropEffect::None);
            CHECK(window.input->dragOver(drop, to, false) == DropEffect::Copy);   // as any other of its kind
        }
        CHECK(!ownDrag().capture.has_value());
    }
}

TEST(a_copy_is_not_a_drag_that_is_on) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    click(rig, window, at(window, 1));
    window.input->run(PanelCommand::Copy);
    CHECK(window.clip.has_value() && window.clip->captured && !window.clip->movesFiles);
    FakeDrop drop;
    drop.own = drop.entitiesIn = true;
    CHECK(window.input->dragOver(drop, at(window, 5), false) == DropEffect::Copy);   // no capture is held for it
}

TEST(the_focus_ring_is_gone_for_a_moment_after_a_drag) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    const Point from = at(window, 1);
    window.input->pressed(PanelPart::List, pointer(from));
    window.input->dragged(PanelPart::List, pointer({from.x + 20, from.y + 20}));
    window.input->dragEnded(DropEffect::None);
    CHECK(!window.paint().focus.has_value());
    rig.wait(150);
    CHECK(window.paint().focus.has_value());
}

TEST(a_resize_whose_press_is_taken_back_keeps_its_width) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    const auto plan = [&] { return window.input->headerPlan({window.frames.header.w, window.frames.header.h}, {0, 0, 2000, 100}); };
    const HeaderCell cell = plan().cells.at(3);
    window.input->pressed(PanelPart::Header, pointer({cell.box.right(), 8}));
    window.input->dragged(PanelPart::Header, pointer({cell.box.right() + 33, 8}));
    window.input->pressCancelled(PanelPart::Header);
    window.input->dragged(PanelPart::Header, pointer({cell.box.right() + 99, 8}));
    rig.wait(1000);
    CHECK_NEAR(plan().cells.at(3).box.w, cell.box.w + 33, 0.01);
    FakeWindow &next = rig.open();
    CHECK_NEAR(next.input->headerPlan({600, 24}, {0, 0, 2000, 100}).cells.at(3).box.w, cell.box.w + 33, 0.01);
}

TEST(a_wider_panel_gives_its_room_to_the_column_that_stretches) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    const auto width = [&] {
        const HeaderPlan plan = window.input->headerPlan({window.frames.header.w, window.frames.header.h}, {0, 0, 4000, 100});
        double most = 0;
        for (const HeaderCell &cell : plan.cells) most = std::max(most, cell.box.right());
        return most;
    };
    window.resize({1400, 400});
    const double before = width();
    window.resize({1700, 400});
    rig.wait(100);
    CHECK_NEAR(width() - before, 300, 0.01);
    CHECK_NEAR(rowOf(window.paint(), 1)->box.w, window.listSize().w, 60);
}

// MARK: - Prompts

TEST(a_sort_pattern_may_be_answered_when_the_panel_is_gone) {
    for (const bool gone : {false, true}) {
        reset();
        addAlbums("A", 9);
        Rig rig;
        FakeWindow &window = rig.open();
        window.pick = kSortEntryId + 1;                       // "Sort by..."
        menuAt(rig, window, PanelPart::List, at(window, 1));
        CHECK_EQ(window.prompts.size(), size_t(1));
        if (window.prompts.empty()) return;
        CHECK_EQ(window.prompts[0].title, std::string(kSortPromptTitle));
        if (gone) {
            window.end();
            window.input.reset();
        }
        said();
        window.answer("%artist%");
        rig.wait(100);
        CHECK_EQ(said().empty(), gone);
    }
}

// MARK: - Grid

TEST(a_grid_selects_opens_and_plays_albums) {
    reset();
    addAlbums("A", 60);
    Rig rig;
    FakeWindow &window = rig.open({{"jl_style", "grid"}});
    RowPaintPlan plan = window.paint();
    CHECK(plan.style == kDisplayStyleGrid);
    CHECK(plan.tiles.size() >= 4);
    if (plan.tiles.size() < 4) return;
    CHECK(window.input->heading(1, -1, true).front().font == albumFont(1));   // the caption, in the face its height is made for
    const Rect tile = plan.tiles[1].cover;
    const Point middle{tile.x + tile.w / 2 - window.offset.x, tile.y + tile.h / 2 - window.offset.y};
    click(rig, window, middle);
    CHECK_EQ(selected(0).substr(0, 9), std::string("000111000"));
    plan = window.paint();
    CHECK(plan.block.has_value());                            // the album is open: its tracks lie under its row of tiles
    CHECK(rowOf(plan, 3) != nullptr);
    CHECK(window.input->wantsKey(pressed(Key::Escape)));
    CHECK(type(rig, window, pressed(Key::Escape)));
    CHECK(!window.paint().block.has_value());
    said();
    click(rig, window, middle, 0, 1);
    click(rig, window, middle, 0, 2);
    const Lines did = said();
    CHECK_EQ(std::count(did.begin(), did.end(), std::string("play 0:3")), 1);
    window.input->menuWanted(PanelPart::List, middle);
    CHECK_EQ(window.menu.host->tracks.get_count(), size_t(3));
}

TEST(a_grid_that_scrolls_under_a_click_opens_the_album) {
    reset();
    addAlbums("A", 200);
    Rig rig;
    FakeWindow &window = rig.open({{"jl_style", "grid"}});
    const RowPaintPlan plan = window.paint();
    CHECK(plan.tiles.size() >= 4);
    if (plan.tiles.size() < 4) return;
    const Rect tile = plan.tiles[1].cover;
    const Point middle{tile.x + tile.w / 2 - window.offset.x, tile.y + tile.h / 2 - window.offset.y};
    window.input->pressed(PanelPart::List, pointer(middle));
    window.scroll(30);
    window.input->released(PanelPart::List, pointer(middle));
    rig.settle();
    CHECK(window.paint().block.has_value());
}

// MARK: - The panels of the component

TEST(the_open_panels_answer_for_all_of_them) {
    reset();
    browserLists();
    Rig rig;
    withBrowser(rig);
    CHECK(!rig.panels.any());
    FakeWindow &first = rig.open(), &second = rig.open({{"jl_bind", "role:browser"}});
    CHECK(rig.panels.any());
    CHECK_EQ(rig.panels.all().size(), size_t(2));
    CHECK(rig.panels.browserOnScreen());
    CHECK_EQ(rig.panels.forBuilder().specs.size(), size_t(2));
    CHECK(rig.panels.forBuilder().idle);
    CHECK(!rig.panels.anyDrawn());
    second.paint();
    second.input->firstDrawn();
    rig.settle();
    CHECK(rig.panels.anyDrawn());
    second.end();
    CHECK_EQ(rig.panels.all().size(), size_t(1));
    CHECK(!rig.panels.browserOnScreen());
    first.end();
    CHECK(!rig.panels.any());
}

// MARK: - What reaches what

// The choice of a column in the header's menu, which shows or hides it.
void toggleColumn(Rig &rig, FakeWindow &window, const std::string &name) {
    window.whileMenu = [&] {
        const auto find = [&](const auto &self, const std::vector<MenuItem> &items) -> int {
            for (const MenuItem &item : items) {
                if (item.id >= kColumnChoiceId && item.title == name) return item.id;
                if (const int inside = self(self, item.children)) return inside;
            }
            return 0;
        };
        window.pick = find(find, window.menuItems);
    };
    menuAt(rig, window, PanelPart::Header, Point{200, 5});
    CHECK(window.pick != 0);
    window.pick = 0;
    window.whileMenu = nullptr;
    rig.settle();
}
void clickHeader(Rig &rig, FakeWindow &window, int column) {
    const PanelPointer p = pointer({(double)columnX(window, column), 8});
    window.input->pressed(PanelPart::Header, p);
    window.input->released(PanelPart::Header, p);
    rig.settle();
    rig.tell();
}
// Where a track's row is in the panel, whatever is above the list.
double topOf(FakeWindow &window, int64_t track) {
    const RowPaintPlan plan = window.paint();
    const PaintRow *row = rowOf(plan, track);
    CHECK(row != nullptr);
    return row ? row->box.y - window.offset.y + window.frames.list.y : -10000;
}
void removeFirst(size_t list, size_t count) {
    playlists()[list].items.erase(playlists()[list].items.begin(), playlists()[list].items.begin() + (ptrdiff_t)count);
    playlists()[list].selected.erase(playlists()[list].selected.begin(), playlists()[list].selected.begin() + (ptrdiff_t)count);
}

TEST(a_file_with_several_tracks_inside_opens_no_field) {
    for (const uint32_t inside : {1u, 3u}) {                  // a write for one would touch the tags of all
        reset();
        addAlbums("A", 9);
        subsongs() = inside;
        Editing rig;
        rig.window = &rig.open();
        rig.ask(1);
        CHECK_EQ(rig.window->field.has_value(), inside == 1);
    }
}

TEST(a_tag_that_is_not_there_has_what_the_cell_shows_as_its_placeholder) {
    reset();
    addAlbums("A", 9);
    Song song;
    song.path = "/m/A/bare.flac";
    song.titles = {{"%title%", "Bare"}, {"%artist%", "Of the album"}, {"[%artist%]", "Of the album"}, {"album", "A 0"}};
    song.tags = {{"TITLE", {"Bare"}}};
    playlists()[0].items[1] = makeTrack(song);
    Editing rig;
    rig.window = &rig.open();
    rig.ask(1, kArtist);
    CHECK(rig.window->field.has_value());
    if (!rig.window->field) return;
    CHECK_EQ(rig.window->field->text, std::string());
    CHECK_EQ(rig.window->field->placeholder, std::string("Of the album"));
}

TEST(playing_keeps_the_queue_only_where_the_setting_says_so) {
    for (const bool browser : {false, true}) {
        for (const bool keeps : {false, true}) {
            for (const Key key : {Key::Return, Key::Space}) {
                if (!browser && key == Key::Space) continue;  // the host's own play or pause
                reset();
                browserLists();
                Rig rig;
                if (browser) withBrowser(rig);
                rig.settings->setBool(simplaylist_config::getFullKey(simplaylist_config::kDoubleClickPreservesQueue), keeps);
                FakeWindow &window = browser ? rig.open({{"jl_bind", "role:browser"}}) : rig.open();
                click(rig, window, at(window, 3));
                t_playback_queue_item waiting;
                waiting.m_playlist = 0;
                waiting.m_item = 5;
                waiting.m_handle = playlists()[0].items[5];
                queue().push_back(waiting);
                said();
                rig.router.asked.clear();
                type(rig, window, pressed(key));
                const Lines did = said();
                CHECK_EQ(std::ranges::count(did, std::string("play 0:3")), browser ? 0 : 1);
                CHECK_EQ(rig.router.asked.size(), size_t(browser));
                CHECK_EQ(std::ranges::count_if(did, [](const std::string &line) { return line.starts_with("queue "); }) > 0, keeps);
            }
        }
    }
}

TEST(the_menu_is_about_the_clicked_track_and_not_the_focused_one) {
    reset();
    browserLists();
    Rig rig;
    withBrowser(rig);
    FakeWindow &window = rig.open();
    window.reachable = window.searchTakes = true;
    click(rig, window, at(window, 1));
    click(rig, window, at(window, 4), ModShift);
    CHECK_EQ(playlists()[0].focus, size_t(4));
    window.pick = (int)TrackCommand::GoToArtist;
    menuAt(rig, window, PanelPart::List, at(window, 2));
    CHECK_EQ(window.menu.host->tracks.get_count(), size_t(4));
    CHECK_EQ(window.ways.size(), size_t(1));
    if (!window.ways.empty()) CHECK_EQ(window.ways[0].location, std::string("file:///m/A/2.flac"));
}

TEST(a_switch_there_and_back_renews_the_commands) {
    reset();
    addAlbums("A", 9);
    addAlbums("B", 6);
    Rig rig;
    FakeWindow &window = rig.open();
    active() = 1;
    CHECK(!window.input->playlist().has_value());             // asked while the panel hasn't heard of it
    rig.announce();
    active() = 0;
    rig.announce();
    window.did.clear();
    rig.settle();
    CHECK(window.input->playlist() == size_t(0));
    CHECK(window.count("commands") >= 1);
}

TEST(a_sort_that_cannot_run_beeps) {
    for (const bool late : {false, true}) {                   // locked before the click, or while the sort was under way
        reset();
        addAlbums("A", 9);
        Rig rig;
        FakeWindow &window = rig.open();
        if (!late) playlists()[0].lock = playlist_lock::filter_reorder;
        const PanelPointer p = pointer({(double)columnX(window, kTitle), 8});
        window.input->pressed(PanelPart::Header, p);
        window.input->released(PanelPart::Header, p);
        CHECK_EQ(window.count("beep"), late ? 0 : 1);
        playlists()[0].lock = playlist_lock::filter_reorder;
        rig.settle();
        CHECK_EQ(window.count("beep"), 1);
        CHECK_EQ(order(0), std::string("0 1 2 3 4 5 6 7 8"));
        CHECK(!marked(window, kTitle, false));
    }
}

TEST(a_sort_gives_the_list_the_focus) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    window.focusTo(PanelPart::FindBar);
    clickHeader(rig, window, kTitle);
    CHECK(window.focused == PanelPart::List);
}

TEST(a_hidden_column_takes_its_sort_mark_with_it) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    const auto chevrons = [&] {
        const HeaderPlan plan = window.input->headerPlan({window.frames.header.w, window.frames.header.h}, {0, 0, 2000, 100});
        return std::ranges::count_if(plan.cells, [](const HeaderCell &cell) { return cell.chevron.has_value(); });
    };
    clickHeader(rig, window, kTitle);
    CHECK_EQ(chevrons(), 1);
    toggleColumn(rig, window, "Artist");                      // another one
    CHECK_EQ(chevrons(), 1);
    toggleColumn(rig, window, "Title");
    CHECK_EQ(chevrons(), 0);
    toggleColumn(rig, window, "Title");
    CHECK_EQ(chevrons(), 0);                                  // back, without it
}

TEST(find_looks_again_once_tags_have_changed) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    std::string changed = "other";
    const metadb_handle_ptr track = playlists()[0].items[6];
    rig.parts->findText = [&, track](const metadb_handle_ptr &item) { return item == track ? changed : std::string("name"); };
    FakeWindow &window = rig.open();
    run(rig, window, PanelCommand::Find);
    window.input->findEdited("wanted");
    rig.settle();
    CHECK(!window.input->findBar().canStep);
    changed = "wanted";
    rig.tellTags(0, 6);
    CHECK(!window.input->findBar().canStep);                  // it waits for more of them
    rig.wait(400);
    CHECK_EQ(window.input->findBar().status, std::string("1 of 1"));
}

TEST(a_preview_that_ends_leaves_the_columns_and_the_place_as_they_were) {
    for (const double width : {130.0, 420.0, 900.0}) {   // the first is narrower than the columns can get
        reset();
        addAlbums("A", 90);
        Rig rig;
        FakeWindow &window = rig.open();
        window.resize({width, 400});
        rig.settle();
        window.offset.x = std::min(40.0, window.document.w - window.listSize().w);
        window.input->scrolled(window.offset);
        const double x = window.offset.x;
        CHECK_EQ(x > 0, width < 200);
        const auto widths = [&] {
            std::vector<double> all;
            for (const HeaderCell &cell : window.input->headerPlan({4000, 24}, {0, 0, 4000, 100}).cells) all.push_back(cell.box.w);
            return all;
        };
        const std::vector<double> before = widths();
        window.whileMenu = [&] {
            window.menu.submenu(kStyleSubmenuId, true);
            window.menu.highlighted(choiceOf(kDisplayStyleRows));
            rig.wait(200);
            CHECK(window.paint().style == kDisplayStyleRows);
            window.menu.highlighted(0);
            rig.wait(200);
            CHECK(window.paint().style == kDisplayStyleList);
            CHECK_NEAR(window.offset.x, x, 0.01);
            CHECK(widths() == before);
            window.menu.submenu(kStyleSubmenuId, false);
        };
        menuAt(rig, window, PanelPart::Header, Point{100, 5});
        rig.wait(500);
        CHECK_NEAR(window.offset.x, x, 0.01);
        CHECK(widths() == before);
    }
}

TEST(a_preview_keeps_its_track_in_place_through_an_edit) {
    reset();
    addAlbums("A", 300);
    Rig rig;
    FakeWindow &window = rig.open();
    window.scroll(3000);
    const int64_t track = trackInView(window);
    click(rig, window, at(window, track));
    const double top = topOf(window, track);
    window.whileMenu = [&] {
        window.menu.submenu(kStyleSubmenuId, true);
        window.menu.highlighted(choiceOf(kDisplayStyleRows));
        rig.wait(200);
        CHECK_NEAR(topOf(window, track), top, 1);
        removeFirst(0, 30);
        playlists()[0].focus = (size_t)track - 30;
        rig.tell();
        window.menu.highlighted(0);
        rig.wait(200);
        CHECK_NEAR(topOf(window, track - 30), top, 1);
        window.menu.submenu(kStyleSubmenuId, false);
    };
    menuAt(rig, window, PanelPart::Header, Point{100, 5});
    rig.wait(500);
    CHECK_NEAR(topOf(window, track - 30), top, 1);
}

TEST(a_tracks_menu_previews_around_the_clicked_track) {
    reset();
    addAlbums("A", 300);
    Rig rig;
    FakeWindow &window = rig.open();
    window.resize({600, 900});
    window.scroll(3000);
    const int64_t clicked = trackInView(window), first = clicked - 6;
    click(rig, window, at(window, first));
    click(rig, window, at(window, clicked), ModShift);        // the selection's own would be the first
    const double top = topOf(window, clicked), other = topOf(window, first);
    window.whileMenu = [&] {
        window.menu.submenu((int)TrackCommand::StyleMenu, true);
        window.menu.highlighted(choiceOf(kDisplayStyleRows));
        rig.wait(200);
        CHECK_NEAR(topOf(window, clicked), top, 1);
        CHECK(std::abs(topOf(window, first) - other) > 1);
        window.menu.submenu((int)TrackCommand::StyleMenu, false);
    };
    menuAt(rig, window, PanelPart::List, at(window, clicked));
    CHECK_EQ(window.count("menu 0"), 1);
    rig.wait(500);
}

TEST(a_release_after_an_edit_is_not_about_the_track_that_came_there) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    click(rig, window, at(window, 1));
    click(rig, window, at(window, 4), ModShift);
    const Point where = at(window, 3);
    window.input->pressed(PanelPart::List, pointer(where));   // its release alone would select it alone
    removeFirst(0, 1);
    rig.tell();
    window.input->released(PanelPart::List, pointer(where));
    rig.tell();
    CHECK_EQ(selected(0), std::string("11110000"));
}

TEST(a_grid_keeps_its_album_in_view_as_the_columns_change) {
    reset();
    addAlbums("A", 900);
    Rig rig;
    FakeWindow &window = rig.open({{"jl_style", "grid"}});
    window.scroll(6000);
    const auto firstWhole = [&] {
        const RowPaintPlan plan = window.paint();
        const auto tile = std::ranges::find_if(plan.tiles, [&](const GridTile &each) { return each.cover.y >= window.offset.y; });
        return tile == plan.tiles.end() ? int64_t(-1) : tile->group;
    };
    const int64_t album = firstWhole();
    CHECK(album > 20);
    for (const double width : {1300.0, 330.0}) {
        window.resize({width, 400});
        rig.settle();
        const RowPaintPlan plan = window.paint();
        CHECK(std::ranges::any_of(plan.tiles, [&](const GridTile &each) { return each.group == album; }));
        window.resize({600, 400});
        rig.settle();
        CHECK_EQ(firstWhole(), album);
    }
}

TEST(the_browsers_echo_follows_what_plays_and_its_list) {
    for (const bool stops : {false, true}) {
        reset();
        browserLists();
        playlists()[2].items = playlists()[1].items;          // Now Playing, as filled from the Browser
        playlists()[2].selected.assign(9, false);
        active() = 2;                                         // of the others only the active playlist's edits are told
        Rig rig;
        withBrowser(rig);
        router::Origin origin;
        origin.gen = 7;
        rig.router.origins[1] = origin;
        origin.via = router::kViaBrowser;
        rig.router.origins[2] = origin;
        FakeWindow &window = rig.open({{"jl_bind", "role:browser"}});
        world::setPlaying(2, 3);
        rig.callbacks->events().newTrack();
        rig.settle();
        const auto echoes = [&] {
            const RowPaintPlan plan = window.paint();
            return rowOf(plan, 3) && rowOf(plan, 3)->playing.has_value();
        };
        CHECK(echoes());
        if (stops) {
            world::setPlaying(SIZE_MAX, SIZE_MAX);
            rig.callbacks->events().playbackStopped();
            rig.settle();
        } else {
            std::reverse(playlists()[2].items.begin(), playlists()[2].items.end());   // its own order now
            rig.tell();
        }
        CHECK(!echoes());
    }
}

TEST(what_plays_makes_the_texts_anew) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    CHECK_EQ(titleOf(window, 4), std::string("A track 4"));
    setTitle(playlists()[0].items[4], "%title%", "plays");    // as by %isplaying%
    world::setPlaying(0, 4);
    rig.callbacks->events().newTrack();
    rig.settle();
    CHECK_EQ(titleOf(window, 4), std::string("plays"));
    setTitle(playlists()[0].items[4], "%title%", "has played");
    world::setPlaying(SIZE_MAX, SIZE_MAX);
    rig.callbacks->events().playbackStopped();
    rig.settle();
    CHECK_EQ(titleOf(window, 4), std::string("has played"));
}

TEST(a_queue_change_shows_where_its_column_does) {
    for (const bool shown : {false, true}) {
        reset();
        addAlbums("A", 9);
        Rig rig;
        FakeWindow &window = rig.open();
        window.resize({1600, 400});
        if (shown) toggleColumn(rig, window, "Queue #");
        const auto texts = [&] {
            std::string all;
            const RowPaintPlan plan = window.paint();
            if (const PaintRow *row = rowOf(plan, 5)) {
                for (const PaintText &text : row->texts) all += std::string(window.input->rowText(5, text.place)) + "|";
            }
            return all;
        };
        CHECK(texts().find("[1]") == std::string::npos);
        t_playback_queue_item waiting;
        waiting.m_playlist = 0;
        waiting.m_item = 5;
        waiting.m_handle = playlists()[0].items[5];
        queue().push_back(waiting);
        window.areas.clear();
        rig.callbacks->events().queueChanged();
        rig.settle();
        CHECK_EQ(!window.areas.empty(), shown);
        CHECK_EQ(texts().find("[1]") != std::string::npos, shown);
    }
}

TEST(a_focus_from_elsewhere_is_scrolled_to) {
    reset();
    addAlbums("A", 300);
    Rig rig;
    FakeWindow &window = rig.open();
    CHECK(rowOf(window.paint(), 200) == nullptr);
    playlists()[0].focus = 200;
    rig.tell();
    CHECK(rowOf(window.paint(), 200) != nullptr);
}

TEST(a_shortcut_ends_the_wait_of_a_click) {
    reset();
    browserLists();
    Rig rig;
    withBrowser(rig);
    FakeWindow &window = rig.open();
    window.reachable = window.searchTakes = true;
    const Point where = at(window, 2, kArtist);
    window.pointer = where;
    window.input->hovered(PanelPart::List, where);
    click(rig, window, where);
    CHECK(window.watching);
    CHECK(window.input->shortcut(letter("z", ModPrimary)));
    CHECK(!window.watching);
    rig.wait(1000);
    CHECK(window.ways.empty());
}

TEST(show_in_browser_wants_a_browser_that_can_be_seen) {
    reset();
    browserLists();
    Rig rig;
    withBrowser(rig);
    FakeWindow &window = rig.open();
    click(rig, window, at(window, 2));
    rig.router.asked.clear();
    CHECK(type(rig, window, pressed(Key::Return, ModAlt)));
    CHECK_EQ(window.count("beep"), 1);
    CHECK(rig.router.asked.empty());
    rig.open({{"jl_bind", "role:browser"}});
    rig.router.asked.clear();
    CHECK(type(rig, window, pressed(Key::Return, ModAlt)));
    CHECK_EQ(window.count("beep"), 1);
    CHECK((rig.router.asked == Lines{"show 1"}));
}

TEST(discs_and_durations_have_their_headings) {
    reset();
    addAlbums("A", 6, 6);
    for (size_t i = 0; i < 6; i++) setTitle(playlists()[0].items[i], "disc", i < 3 ? "Disc 1" : "Disc 2");
    Rig rig;
    rig.parts->grouping = [] { return GroupingPatterns{"album", "disc", ""}; };
    rig.settings->setBool(simplaylist_config::getFullKey(simplaylist_config::kShowGroupDuration), true);
    FakeWindow &window = rig.open();
    std::string said;
    for (const PaintRow &row : window.paint().rows) {
        if (!row.heading) continue;
        for (const HeadingRun &run : window.input->heading(row.heading->group, row.heading->subgroup, false)) said += run.text + "|";
    }
    CHECK(said.starts_with("A 0|"));
    CHECK(said.find("6:00") != std::string::npos);
    CHECK(said.find("Disc 1|") != std::string::npos && said.find("Disc 2|") != std::string::npos);
}

TEST(the_bands_menu_leads_to_the_page_of_what_the_panel_is) {
    for (const bool role : {false, true}) {
        reset();
        browserLists();
        Rig rig;
        withBrowser(rig);
        FakeWindow &window = rig.open({{"jl_bind", role ? "role:browser" : "guid:{" + playlistRefAt(0)->toString() + "}"}});
        window.pick = 1;
        said();
        menuAt(rig, window, PanelPart::Band, Point{20, 5});
        const Lines did = said();
        CHECK_EQ(did.size(), size_t(1));
        if (!did.empty()) CHECK_EQ((did[0].find("000000BE") != std::string::npos), role);
    }
}

// The search's one source, which has the artist of every track.
struct OneSource final : search::SearchSurroundings, search::SearchRouter {
    struct Provider final : search::SearchProvider {
        const OneSource &all;
        explicit Provider(const OneSource &of) : all(of) {}
        void read(Facts &out) override { out.name = "Source", out.guid = "{S}", out.caps = jl_cap_resolve, out.kinds = jl_kind_bit(jl_kind_track); }
        jl_source_state state(std::string &) override { return all.ready ? jl_state_ready : jl_state_signed_out; }
        uint32_t debounceMs() override { return 0; }
        jl_context naturalContext(jl_entity_kind) override { return {}; }
        void openSettings() override {}
        std::shared_ptr<search::SearchTask> search(const jl_search_query &, LocalScope, size_t, std::shared_ptr<search::SearchSink>) override { return nullptr; }
        std::shared_ptr<search::SearchTask> resolve(const jl_entity_ref *, size_t, const search::ResolveHow &, std::shared_ptr<search::ResolveSink>) override { return nullptr; }
        bool related(const std::string &, uint32_t, jl_relation, jl_entity_kind &, std::string &) override { return true; }
    };
    bool ready = true;
    void providers(const std::function<void(std::shared_ptr<search::SearchProvider>)> &each) override { each(std::make_shared<Provider>(*this)); }
    void say(const std::string &) override {}
    search::TrackHandle keep(metadb_handle *) override { return nullptr; }
    search::TrackHandle trackAt(const std::string &, uint32_t) override { return nullptr; }
    std::shared_ptr<const search::SearchTracks> tracksOf(const std::vector<search::TrackHandle> &) override { return nullptr; }
    HostFileStats fileStats(const search::TrackHandle &) override { return {}; }
    std::string localGuid() override { return {}; }
    uint64_t localCorpus() override { return 0; }
    bool localStale() override { return false; }
    std::string localSortPattern() override { return {}; }
    void releaseLocal() override {}
    void stopLocal() override {}
    bool browsingOn() override { return true; }
    bool show(const search::SearchTracks &, const FoundShow &, const TrackSet *, ShowBy, std::optional<ShowHold> &) override { return false; }
    bool play(const search::SearchTracks &, size_t, const FoundShow &, bool) override { return false; }
    bool queue(const search::SearchTracks &) override { return false; }
    bool holds(ShowHold &) override { return false; }
    std::optional<ShowHold> browserHold() override { return std::nullopt; }
    std::optional<size_t> placeInBrowser(const search::SearchTracks &, size_t) override { return std::nullopt; }
};

TEST(a_link_goes_to_the_tracks_own_source_while_that_is_ready) {
    for (const bool ready : {true, false}) {
        reset();
        browserLists();
        Rig rig;
        withBrowser(rig);
        OneSource source;
        source.ready = ready;
        search::SearchHost host(source, source, *rig.executor, *rig.clock, *rig.settings);
        rig.parts->search = &host;
        FakeWindow &window = rig.open();
        window.reachable = window.searchTakes = true;
        const Point where = at(window, 2, kArtist);
        window.pointer = where;
        window.input->hovered(PanelPart::List, where);
        click(rig, window, where);
        rig.wait(1000);
        CHECK_EQ(window.ways.size(), size_t(1));
        if (!window.ways.empty()) CHECK_EQ(window.ways[0].provider, std::string(ready ? "{S}" : ""));
        window.end();
        rig.parts->search = nullptr;
        host.stopForQuit();
    }
}

// MARK: - Straight into another window

TEST(what_was_begun_ends_as_the_panel_moves_to_another_window) {
    const int one = 1, two = 2;
    for (const bool left : {false, true}) {                   // the field's save was still to come
        reset();
        addAlbums("A", 9);
        Editing rig;
        FakeWindow &window = rig.opened();
        window.seen.window = &one;
        window.input->sceneChanged();                         // from none that was named
        CHECK(!window.field.has_value());
        rig.ask(1);
        CHECK(window.field.has_value());
        window.typed = "Better";
        window.input->sceneChanged();                         // the same one
        CHECK(window.field.has_value());
        if (left) window.endField(TagFieldEnd::Left);
        window.seen.window = &two;
        window.input->sceneChanged();
        CHECK(!window.field.has_value());
        rig.settle();
        CHECK_EQ(writes(), size_t(0));
        rig.ask(1);
        CHECK(window.field.has_value());                      // and it goes on there
    }
}

TEST(a_click_that_waits_ends_as_the_panel_moves_or_hides) {
    const int one = 1;
    for (const bool hides : {false, true}) {
        reset();
        browserLists();
        Rig rig;
        withBrowser(rig);
        FakeWindow &window = rig.open();
        window.reachable = window.searchTakes = true;
        const Point where = at(window, 2, kArtist);
        window.pointer = where;
        window.input->hovered(PanelPart::List, where);
        click(rig, window, where);
        CHECK(window.watching && window.cursor == Cursor::Hand);
        if (hides) window.seen.hidden = true;
        else window.seen.window = &one;
        window.input->sceneChanged();
        CHECK(!window.watching && window.cursor == Cursor::Arrow);
        rig.wait(1000);
        CHECK(window.ways.empty());
    }
}

TEST(the_status_list_closes_as_the_panel_moves_and_the_line_stays) {
    const int one = 1;
    reset();
    addAlbums("A", 9);
    WithStatus rig;
    FakeWindow &window = rig.open();
    rig.drawn(window);
    CHECK(window.input->pillPressed());
    window.seen.window = &one;
    window.input->sceneChanged();
    CHECK(!window.listOpen);
    CHECK_EQ(window.count("list closes"), 1);
    rig.wait(2000);
    CHECK(window.pill.has_value());
    CHECK_EQ(window.count("no pill"), 0);
    CHECK(window.input->pillPressed());
}

TEST(the_pill_has_its_whole_line_as_its_tip) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    FakeWindow &window = rig.open();
    auto &panel = static_cast<PanelController &>(*window.input);
    const std::string whole(400, 'x');
    CHECK(window.pillTip.text.empty());
    panel.showLine(lineOf(whole.c_str()), false);
    CHECK_EQ(window.pillTip.text, whole);
    CHECK(window.pillTip.over == Rect(0, 0, window.pill->w, window.pill->h));
    window.did.clear();
    panel.showLine(lineOf(whole.c_str()), false);
    CHECK_EQ(window.count("tip"), 0);
    window.resize({300, 400});                                // narrower, and so is the pill
    CHECK(window.pillTip.over == Rect(0, 0, window.pill->w, window.pill->h));
    panel.hidePill();
    panel.showLine(lineOf(""), false);
    CHECK(window.pillTip.text.empty());
    panel.showLine(lineOf("Copying"), false);
    CHECK_EQ(window.pillTip.text, std::string("Copying"));
    CHECK(window.tip.empty());                                // the header's is its own
    window.pillTip = {};
    window.input->configure({{"jl_style", "rows"}});
    static_cast<PanelController &>(*window.input).showLine(lineOf("Copying"), false);
    CHECK_EQ(window.pillTip.text, std::string("Copying"));    // made anew, it is told again
}

// --- The notes of every playlist (PlaylistNotesService.h) ---

// The property, whose name and bytes are what every version finds its notes by.
std::string storedNotes(size_t list) {
    const auto &all = playlists().at(list).properties;
    if (all.empty()) return "none";
    CHECK_EQ(all.size(), 1u);
    CHECK_EQ(all.begin()->first, "79535678-C91C-4BCA-ACB1-2C029BAA3AC2");
    return all.begin()->second;
}
std::string noteBytes(size_t count, size_t at, const std::string &next, const std::string &previous) {
    return "{\"count\":" + std::to_string(count) + ",\"notes\":[{\"at\":" + std::to_string(at) + ",\"next\":{\"p\":\"file:///m/A/" + next +
           ".flac\",\"s\":0},\"prev\":{\"p\":\"file:///m/A/" + previous + ".flac\",\"s\":0},\"style\":\"plain\",\"text\":\"n\"}],\"v\":1}";
}
PlaylistRef refOf(size_t list) { return PlaylistRef::fromGuid(playlists().at(list).guid); }
size_t placeOfNote(Rig &rig, size_t list) {
    const std::vector<Note> notes = rig.notes.store().notesOf(refOf(list));
    return notes.size() == 1 ? notes[0].at : SIZE_MAX;
}

TEST(a_playlists_notes_follow_it_and_are_saved_in_it) {
    reset();
    addAlbums("A", 6);
    addAlbums("B", 3);
    for (const size_t shown : {size_t{0}, size_t{1}}) {      // the same for a playlist no panel shows
        active() = shown;
        Rig rig;
        auto &tracks = playlists()[0].items;
        const std::vector<metadb_handle_ptr> all = tracks;
        PlaylistNotesStore &store = rig.notes.store();
        const auto turn = [&](size_t selected) { playlists()[0].selected.assign(selected, false), rig.tell(); };

        turn(6);
        CHECK_EQ(storedNotes(0), "none");
        const uint64_t draft = store.beginDraft(refOf(0), 2);
        CHECK(store.edit(refOf(0), draft, "n", "plain") == NoteSave::Saved);
        CHECK_EQ(storedNotes(0), noteBytes(6, 2, "2", "1"));

        tracks.erase(tracks.begin());
        turn(5);
        CHECK_EQ(placeOfNote(rig, 0), 1u);
        CHECK_EQ(storedNotes(0), noteBytes(6, 2, "2", "1")); // not in the callback, nor in its turn
        rig.wait(1100);
        CHECK_EQ(storedNotes(0), noteBytes(5, 1, "2", "1"));

        std::reverse(tracks.begin(), tracks.end());          // 5 4 3 2 1
        turn(5);
        CHECK_EQ(placeOfNote(rig, 0), 3u);
        tracks.insert(tracks.begin(), all[0]);
        turn(6);
        CHECK_EQ(placeOfNote(rig, 0), 4u);
        tracks[4] = playlists()[1].items[0];                 // other tracks in the same places
        pfc::bit_array_bittable which(6);
        which.set(4, true);
        eachPlaylist(playlist_callback::flag_on_items_replaced, [&](playlist_callback &c) {
            c.on_items_replaced(0, which, pfc::list_t<playlist_callback::t_on_items_replaced_entry>());
        });
        rig.remember();
        rig.wait(1100);
        CHECK_EQ(storedNotes(0), noteBytes(5, 1, "2", "1")); // of several changes, a second after the last
        rig.wait(1100);
        CHECK(storedNotes(0).find("file:///m/B/0.flac") != std::string::npos);

        // As an undo does it.
        tracks.clear();
        turn(0);
        tracks = all;
        turn(6);
        CHECK_EQ(placeOfNote(rig, 0), 2u);

        // What the last second changed is saved at the quit, and nothing after it.
        tracks.erase(tracks.begin());
        turn(5);
        rig.callbacks->quit();
        CHECK_EQ(storedNotes(0), noteBytes(5, 1, "2", "1"));
        rig.wait(1100);
        CHECK_EQ(storedNotes(0), noteBytes(5, 1, "2", "1"));
        CHECK_EQ(storedNotes(1), "none");
        tracks = all;
        playlists()[0].selected.assign(6, false);
        playlists()[0].properties.clear();
    }
}

TEST(the_browser_takes_no_note_and_a_closed_playlist_keeps_none) {
    reset();
    addAlbums("A", 3);
    addAlbums("B", 3);
    Rig rig;
    PlaylistNotesStore &store = rig.notes.store();
    rig.router.browser = 1;
    CHECK(store.allowed(refOf(1)) == NotesAllowed::Yes);     // Browsing is off
    rig.browse(true);
    CHECK(store.allowed(refOf(1)) == NotesAllowed::NotHere);
    CHECK_EQ(store.beginDraft(refOf(1), 0), 0u);

    const PlaylistRef a = refOf(0);
    const uint64_t draft = store.beginDraft(a, 1);
    CHECK(store.edit(a, draft, "n", "plain") == NoteSave::Saved);
    Playlist again = playlists()[0];
    again.properties.clear();
    playlists().erase(playlists().begin());
    active() = 0;
    rig.router.browser = 0;
    const pfc::bit_array_one first(0);
    eachPlaylist(playlist_callback::flag_on_playlists_removed, [&](playlist_callback &c) { c.on_playlists_removed(first, 2, 1); });
    CHECK(store.edit(a, draft, "m", "plain") == NoteSave::Gone);
    playlists().push_back(again);                            // another with its identity and no notes
    CHECK(store.notesOf(a).empty());
}

// --- The notes in the panel ---

uint64_t addNote(Rig &rig, size_t list, size_t at, const std::string &words, bool underHeader = false, const std::string &style = "plain") {
    PlaylistNotesStore &store = rig.notes.store();
    const uint64_t id = store.beginDraft(refOf(list), at, underHeader);
    CHECK(store.edit(refOf(list), id, words, style) == NoteSave::Saved);
    return id;
}
// What stands in the rows from the top: "=" a heading, a track's number, and a note's words.
std::string rowsOf(FakeWindow &window) {
    std::string all;
    for (const PaintRow &row : window.paint().rows) {
        const std::string one = row.note ? row.note->words : row.index >= 0 ? std::to_string(row.index) : row.heading ? "=" : "";
        if (!one.empty()) all += (all.empty() ? "" : " ") + one;
    }
    return all;
}
// In the middle of a note, as the pointer has it, or x points from the list's left edge.
Point onNote(FakeWindow &window, const std::string &words, double x = 300) {
    for (const PaintRow &row : window.paint().rows) {
        if (row.note && row.note->words == words) return {x, row.box.y + row.box.h / 2 - window.offset.y};
    }
    CHECK(!"the note is in view");
    return {-1000, -1000};
}
std::string wordsIn(Rig &rig, size_t list) {
    std::string all;
    for (const Note &note : rig.notes.store().notesOf(refOf(list))) {
        all += (all.empty() ? "" : " ") + std::to_string(note.at) + (note.underHeader ? "u:" : ":") + note.words + "/" + note.style;
    }
    return all;
}
void chooseIn(Rig &rig, FakeWindow &window, Point where, int id) {
    window.pick = id;
    menuAt(rig, window, PanelPart::List, where);
    window.pick = 0;
}
TEST(each_panel_shows_its_playlists_notes) {
    reset();
    addAlbums("A", 6);
    addAlbums("B", 3);
    Rig rig;
    addNote(rig, 0, 0, "first");
    addNote(rig, 0, 3, "second", true);
    addNote(rig, 0, 6, "end");
    addNote(rig, 1, 1, "other");
    FakeWindow &window = rig.open();
    const std::string guid = pfc::print_guid(playlists()[1].guid).get_ptr();
    FakeWindow &bound = rig.open({{"jl_bind", "guid:{" + guid + "}"}});
    CHECK_EQ(rowsOf(window), "first = 0 1 2 = second 3 4 5 end");
    CHECK_EQ(rowsOf(bound), "= 0 other 1 2");

    // A reorder that keeps every album pushes no rows.
    auto &tracks = playlists()[0].items;
    std::swap(tracks[4], tracks[5]);
    rig.tell();
    CHECK_EQ(rowsOf(window), "first = 0 1 2 = second 3 4 5 end");
    std::rotate(tracks.begin(), tracks.begin() + 3, tracks.end());
    rig.tell();
    CHECK_EQ(rowsOf(window), "= second 0 1 2 first = 3 4 5 end");
    tracks.erase(tracks.begin());
    playlists()[0].selected.pop_back();
    rig.tell();
    CHECK_EQ(rowsOf(window), "second = 0 1 first = 2 3 4 end");   // its track went, so that header is another's

    active() = 1;
    rig.tell();
    CHECK_EQ(rowsOf(window), "= 0 other 1 2");
    active() = SIZE_MAX;
    rig.tell();
    CHECK_EQ(rowsOf(window), "");
    active() = 0;
    rig.tell();
    CHECK_EQ(rowsOf(window), "second = 0 1 first = 2 3 4 end");
    CHECK_EQ(rowsOf(bound), "= 0 other 1 2");
    tracks.clear();
    playlists()[0].selected.clear();
    rig.tell();
    CHECK_EQ(rowsOf(window), "second first end");            // what's left of an emptied list
    FakeDrop drop;
    CHECK(window.input->dragOver(drop, {200, 200}, false) == DropEffect::Copy);  // and it takes any drag
}

TEST(the_browser_shows_no_note) {
    reset();
    browserLists();
    Rig rig;
    addNote(rig, 1, 0, "before Browsing");
    withBrowser(rig);
    active() = 1;
    FakeWindow &window = rig.open();
    CHECK(rowsOf(window).find("before") == std::string::npos);
    menuAt(rig, window, PanelPart::List, at(window, 1));
    CHECK(itemOf(window.menuItems, (int)TrackCommand::NoteMenu) == nullptr);
}

TEST(grid_keeps_the_notes_and_shows_none) {
    reset();
    addAlbums("A", 6);
    Rig rig;
    addNote(rig, 0, 0, "first");
    FakeWindow &window = rig.open();
    const auto style = [&](DisplayStyle to) { rig.set(simplaylist_config::kDisplayStyle, to), rig.settingsWritten(); };
    const PanelAccess panel(*window.input);
    style(kDisplayStyleGrid);
    CHECK_EQ(panel.rows().rowCount(), 6);
    CHECK_EQ(panel.notes().size(), size_t(1));
    CHECK(rowsOf(window).find("first") == std::string::npos);
    chooseIn(rig, window, {30, 30}, 0);
    CHECK(itemOf(window.menuItems, (int)TrackCommand::NoteMenu) == nullptr);
    style(kDisplayStyleRows);
    CHECK_EQ(rowsOf(window), "first = 0 1 2 = 3 4 5");
    CHECK_EQ(window.paint().rows[0].box.h, rowsHeaderHeight(1));
    style(kDisplayStyleList);
    CHECK_EQ(rowsOf(window), "first = 0 1 2 = 3 4 5");
    CHECK_EQ(window.paint().rows[0].box.h, 22.0);
    rig.set(simplaylist_config::kDisplaySize, 2);
    rig.settingsWritten();
    CHECK_EQ(window.paint().rows[0].box.h, panel.rows().rowHeight);
    // Before any rows come: a row in Grid is a track.
    SimPlaylistSettings grid = panel.settings();
    grid.displayStyle = kDisplayStyleGrid;
    panel.takeSettings(grid);
    CHECK(panel.rows().noteIndexForRow(0) == -1 && panel.rows().playlistIndexForRow(0) == 0);
}

TEST(a_note_that_comes_leaves_the_rows_where_they_are) {
    for (const DisplayStyle style : {kDisplayStyleList, kDisplayStyleRows}) {
        reset();
        addAlbums("A", 90);
        Rig rig;
        rig.set(simplaylist_config::kDisplayStyle, style);
        FakeWindow &window = rig.open();
        const PanelAccess panel(*window.input);
        const auto told = [&] { rig.panels.alive()[0]->notesChanged(refOf(0)), rig.settle(); };
        const uint64_t top = addNote(rig, 0, 0, "top");
        told();
        CHECK_EQ(window.offset.y, 0.0);                      // a list at its top shows it
        CHECK_EQ(rowsOf(window).substr(0, 5), "top =");

        panel.scrollTo(panel.rows().yOffsetForRow(panel.rows().rowForPlaylistIndex(40)) + 5);
        const auto before = panel.anchor();
        const uint64_t above = addNote(rig, 0, 20, "above", false, "sticky"), below = addNote(rig, 0, 90, "below");
        told();
        const auto after = panel.anchor();
        CHECK(before && after && before->index == 40 && after->index == 40 && before->offset == 5 && after->offset == 5);
        const uint64_t generation = panel.generation();
        const double y = window.offset.y;
        told();
        CHECK_EQ(panel.generation(), generation);            // the same notes
        auto &controller = static_cast<PanelController &>(*window.input);
        controller.revealNote(below, refOf(0));
        CHECK(window.offset.y > y);
        CHECK_EQ(window.offset.y + panel.paintState().metrics.view.h - window.document.h, window.offset.y);
        CHECK(rowsOf(window).ends_with("below"));
        controller.revealNote(above, refOf(0));
        CHECK(rowsOf(window).starts_with("above"));
        const double here = window.offset.y;
        controller.revealNote(top + 1000, refOf(0));         // none of these
        CHECK_EQ(window.offset.y, here);

        FakeDrop drop;
        drop.tracksIn = true;
        window.input->dragOver(drop, {300, 100}, false);
        CHECK(panel.dropRow() >= 0);
        addNote(rig, 0, 1, "one more");
        told();
        CHECK_EQ(panel.dropRow(), -1);                       // that row has another number now
    }
}

TEST(a_drop_above_a_track_lands_there_and_shows_above_its_notes) {
    reset();
    addAlbums("A", 6);
    Rig rig;
    addNote(rig, 0, 2, "a");
    addNote(rig, 0, 2, "b");
    FakeWindow &window = rig.open();
    const PanelAccess panel(*window.input);
    const int64_t row = panel.rows().rowForPlaylistIndex(2);
    const int64_t drop = panel.dropRowAt({300, panel.rowBox(row).y + 2});
    CHECK_EQ(drop, row - 2);
    CHECK_EQ(panel.rows().insertionPlaylistIndexForDropRow(drop), 2);
}

TEST(a_press_on_a_note_is_no_tracks) {
    for (const DisplayStyle style : {kDisplayStyleList, kDisplayStyleRows}) {
        reset();
        addAlbums("A", 9);
        Rig rig;
        rig.set(simplaylist_config::kDisplayStyle, style);
        rig.set(simplaylist_config::kAlbumArtSize, 32);
        addNote(rig, 0, 0, "before");                        // neither the first note nor the last is the one pressed
        const uint64_t id = addNote(rig, 0, 2, "inside");
        addNote(rig, 0, 9, "after");
        FakeWindow &window = rig.open();
        run(rig, window, PanelCommand::SelectAll);
        said();
        const Point note = onNote(window, "inside");
        for (const unsigned held : {0u, (unsigned)ModPrimary, (unsigned)ModShift}) click(rig, window, note, held);
        CHECK_EQ(selected(0), "111111111");
        window.input->pressed(PanelPart::List, pointer(note));
        window.input->dragged(PanelPart::List, pointer({note.x, note.y + 60}));
        window.input->released(PanelPart::List, pointer({note.x, note.y + 60}));
        CHECK_EQ(window.count("drag"), 0);
        CHECK(rig.noteWindows.forms.empty());                // one click opens nothing

        click(rig, window, note, 0, 1);
        click(rig, window, note, 0, 2);
        CHECK_EQ(rig.noteWindows.forms.size(), size_t(1));
        CHECK(rig.noteWindows.forms[0].title == "Edit Note" && rig.noteWindows.forms[0].words == "inside" && rig.noteWindows.forms[0].style == "plain");
        CHECK(said().empty());                               // and nothing plays
        rig.noteWindows.cancel();
        CHECK_EQ(wordsIn(rig, 0), "0:before/plain 2:inside/plain 9:after/plain");
        window.input->pressed(PanelPart::List, pointer(note, 0, 2));
        window.input->pressCancelled(PanelPart::List);
        window.input->released(PanelPart::List, pointer(note, 0, 2));
        CHECK_EQ(rig.noteWindows.forms.size(), size_t(1));

        menuAt(rig, window, PanelPart::List, note);
        CHECK(!window.menu.host && itemOf(window.menuItems, (int)NoteCommand::Delete));
        CHECK_EQ(selected(0), "111111111");
        click(rig, window, at(window, 3));                   // a track after it is a track as ever
        CHECK_EQ(selected(0), "000100000");
        CHECK(rig.notes.store().notesOf(refOf(0))[1].id == id);
        chooseIn(rig, window, onNote(window, "inside"), kNoteStyleId + 2);
        CHECK_EQ(wordsIn(rig, 0), "0:before/plain 2:inside/heading 9:after/plain");
    }
}

TEST(beside_a_note_the_covers_are_the_albums) {
    reset();
    addAlbums("A", 6);
    Rig rig;
    rig.set(simplaylist_config::kAlbumArtSize, 32);
    addNote(rig, 0, 2, "inside");
    addNote(rig, 0, 3, "between");
    addNote(rig, 0, 6, "end");
    FakeWindow &window = rig.open();
    click(rig, window, onNote(window, "inside", 10));
    CHECK_EQ(selected(0), "111000");
    menuAt(rig, window, PanelPart::List, onNote(window, "inside", 10));
    CHECK(window.menu.host.has_value());
    said();
    const int menus = window.count("menu 0");
    for (const char *name : {"between", "end"}) {
        const Point beside = onNote(window, name, 10);
        click(rig, window, beside);
        click(rig, window, beside, 0, 2);
        menuAt(rig, window, PanelPart::List, beside);
    }
    CHECK_EQ(selected(0), "111000");
    CHECK_EQ(window.count("menu 0"), menus);
    CHECK(rig.noteWindows.forms.empty() && said().empty());
}

TEST(the_whole_note_is_its_tool_tip) {
    reset();
    addAlbums("A", 6);
    Rig rig;
    addNote(rig, 0, 2, "First line\nand second", false, "quiet");
    FakeWindow &window = rig.open();
    const ToolTip tip = window.input->listToolTip(onNote(window, "First line and second"));
    CHECK_EQ(tip.text, "First line\nand second");
    const PanelAccess panel(*window.input);
    CHECK(tip.over == panel.rowBox(panel.rowOfNote(panel.notes()[0].id)));
    CHECK(window.input->listToolTip(at(window, 2)).text.empty());
}

TEST(a_note_is_added_where_the_menu_says) {
    const auto id = [](TrackCommand command) { return (int)command; };
    for (const TrackCommand where : {TrackCommand::NoteAboveTrack, TrackCommand::NoteAboveAlbum, TrackCommand::NoteAtEnd}) {
        reset();
        addAlbums("A", 6);
        Rig rig;
        FakeWindow &window = rig.open(), &other = rig.open();
        chooseIn(rig, window, at(window, 4), id(where));
        const MenuItem *add = itemOf(window.menuItems, id(TrackCommand::NoteMenu));
        CHECK(add && add->title == "Add Note" && add->children.size() == 4);
        if (add) for (const MenuItem &item : add->children) CHECK(item.enabled);
        CHECK_EQ(rig.noteWindows.forms.size(), size_t(1));
        CHECK(rig.noteWindows.forms[0].title == "Add Note" && rig.noteWindows.forms[0].style == "plain" && rig.noteWindows.forms[0].words.empty());
        CHECK_EQ(rowsOf(window), "= 0 1 2 = 3 4 5");         // not there while it is written
        rig.noteWindows.save("new", "heading");
        const std::string rows = where == TrackCommand::NoteAboveTrack   ? "= 0 1 2 = 3 new 4 5"
                                 : where == TrackCommand::NoteAboveAlbum ? "= 0 1 2 new = 3 4 5"
                                                                         : "= 0 1 2 = 3 4 5 new";
        CHECK_EQ(rowsOf(window), rows);
        CHECK_EQ(rowsOf(other), rows);
        CHECK(rig.notes.store().notesOf(refOf(0))[0].style == "heading");
    }
    // Under the album's header when it is the first track's.
    reset();
    addAlbums("A", 6);
    Rig rig;
    FakeWindow &window = rig.open();
    chooseIn(rig, window, at(window, 3), id(TrackCommand::NoteAboveTrack));
    rig.noteWindows.save("under");
    chooseIn(rig, window, at(window, 3), id(TrackCommand::NoteAboveAlbum));
    rig.noteWindows.save("above");
    CHECK_EQ(rowsOf(window), "= 0 1 2 above = under 3 4 5");
    chooseIn(rig, window, at(window, 3), id(TrackCommand::NoteAtEnd));
    rig.noteWindows.cancel();
    CHECK_EQ(rig.notes.store().notesOf(refOf(0)).size(), size_t(2));
    CHECK(rig.noteWindows.prompts.empty());
}

TEST(a_new_note_scrolls_into_view_in_the_panel_that_asked) {
    reset();
    addAlbums("A", 90);
    Rig rig;
    FakeWindow &window = rig.open(), &other = rig.open();
    chooseIn(rig, window, at(window, 1), (int)TrackCommand::NoteAtEnd);
    rig.noteWindows.save("far below");
    CHECK(rowsOf(window).ends_with("far below"));
    CHECK_EQ(other.offset.y, 0.0);
}

TEST(add_note_says_why_it_cant) {
    reset();
    addAlbums("A", 0);
    playlists()[0].properties["79535678-C91C-4BCA-ACB1-2C029BAA3AC2"] = "{\"v\":99}";
    addAlbums("B", 2);
    Rig rig;
    for (size_t i = 0; i < kMaxNotes; i++) addNote(rig, 1, 2, "n");
    active() = 1;
    FakeWindow &window = rig.open();
    const auto items = [&] {
        const MenuItem *add = itemOf(window.menuItems, (int)TrackCommand::NoteMenu);
        CHECK(add && add->children.size() == 1 && !add->children[0].enabled);
        return add ? add->children[0].title : "";
    };
    menuAt(rig, window, PanelPart::List, at(window, 0));
    CHECK_EQ(items(), "This Playlist Has as Many Notes as It Can");
    playlists()[1].properties["79535678-C91C-4BCA-ACB1-2C029BAA3AC2"] = "{\"v\":99}";
    Rig later;                                               // as after the next launch
    FakeWindow &again = later.open();
    menuAt(later, again, PanelPart::List, at(again, 0));
    const MenuItem *add = itemOf(again.menuItems, (int)TrackCommand::NoteMenu);
    CHECK(add && add->children.size() == 1 && !add->children[0].enabled &&
          add->children[0].title == "This Playlist's Notes Can't Be Read by This Version");
}

TEST(a_note_being_written_moves_with_its_playlist) {
    reset();
    addAlbums("A", 6);
    addAlbums("B", 3);
    Rig rig;
    FakeWindow &window = rig.open();
    chooseIn(rig, window, at(window, 4), (int)TrackCommand::NoteAboveTrack);
    playlists()[0].items.erase(playlists()[0].items.begin());
    playlists()[0].selected.pop_back();
    active() = 1;
    rig.tell();
    rig.noteWindows.save("kept");
    CHECK_EQ(wordsIn(rig, 0), "3u:kept/plain");
    CHECK_EQ(rowsOf(window), "= 0 1 2");                     // another playlist is shown
    active() = 0;
    rig.tell();
    CHECK_EQ(rowsOf(window), "= 0 1 = 2 kept 3 4");
}

TEST(a_menu_kept_open_over_a_change_adds_no_note) {
    for (const bool closed : {false, true}) {
        reset();
        addAlbums("A", 6);
        Rig rig;
        FakeWindow &window = rig.open();
        window.whileMenu = [&] {
            auto &tracks = playlists()[0].items;
            tracks.erase(tracks.begin());
            playlists()[0].selected.pop_back();
            rig.tell();
            window.whileMenu = nullptr;
        };
        chooseIn(rig, window, at(window, closed ? 5 : 2), (int)TrackCommand::NoteAboveTrack);
        CHECK(rig.noteWindows.forms.empty());
        CHECK(rig.noteWindows.prompts.size() == 1 && rig.noteWindows.prompts[0].title == "No note was added");
        CHECK_EQ(wordsIn(rig, 0), "");
    }
}

TEST(a_note_that_wasnt_saved_is_written_again) {
    reset();
    addAlbums("A", 6);
    Rig rig;
    FakeWindow &window = rig.open();
    NoteWindows &dialogs = rig.noteWindows;
    chooseIn(rig, window, at(window, 1), (int)TrackCommand::NoteAboveTrack);
    dialogs.save(" \n", "quiet");
    CHECK_EQ(dialogs.forms.size(), size_t(2));
    CHECK(dialogs.forms[1].problem == noteProblem(NoteSave::Refused) && dialogs.forms[1].title == "Add Note" && dialogs.forms[1].words == " \n" &&
          dialogs.forms[1].style == "quiet");
    refusesProperties() = true;
    dialogs.save("words", "quiet");
    CHECK_EQ(dialogs.forms.size(), size_t(3));
    CHECK(dialogs.forms[2].problem == noteProblem(NoteSave::Failed) && dialogs.forms[2].words == "words" && dialogs.forms[2].style == "quiet");
    CHECK_EQ(rowsOf(window), "= 0 1 2 = 3 4 5");
    refusesProperties() = false;
    dialogs.save("words", "quiet");
    CHECK_EQ(rowsOf(window), "= 0 words 1 2 = 3 4 5");
    CHECK(dialogs.prompts.empty());
}

TEST(a_note_whose_place_is_gone_can_be_copied) {
    for (const int button : {0, 1}) {
        reset();
        addAlbums("A", 6);
        Rig rig;
        const uint64_t id = addNote(rig, 0, 1, "old");
        FakeWindow &window = rig.open();
        click(rig, window, onNote(window, "old"), 0, 2);
        CHECK(rig.notes.store().remove(refOf(0), id) == NoteSave::Saved);
        rig.noteWindows.save("long work");
        CHECK_EQ(rig.noteWindows.forms.size(), size_t(1));
        CHECK(rig.noteWindows.prompts.size() == 1 && rig.noteWindows.prompts[0].message == "long work");
        rig.noteWindows.answered(button);
        CHECK(rig.noteWindows.copied == (button == 0 ? Lines{"long work"} : Lines{}));
    }
}

TEST(the_editor_outlives_its_panel) {
    for (const bool atOnce : {false, true}) {                // atOnce: the answer comes inside the menu's choice, as on the Mac
        reset();
        addAlbums("A", 6);
        Rig rig;
        FakeWindow &window = rig.open(), &other = rig.open();
        const auto ends = [&] {
            window.end();
            window.input.reset();
            if (atOnce) rig.noteWindows.save("still saved");
        };
        const Point where = at(window, 1);
        if (atOnce) rig.noteWindows.whileOpen = ends;
        window.pick = (int)TrackCommand::NoteAboveTrack;
        const std::shared_ptr<PanelInput> held = atOnce ? nullptr : window.input;
        window.input->menuWanted(PanelPart::List, where);
        rig.settle();
        if (!atOnce) {
            ends();
            rig.noteWindows.save("still saved");
        }
        rig.settle();
        CHECK_EQ(wordsIn(rig, 0), "1u:still saved/plain");
        CHECK_EQ(rowsOf(other), "= 0 still saved 1 2 = 3 4 5");
    }
}

TEST(a_notes_menu_styles_moves_and_deletes_it) {
    reset();
    addAlbums("A", 6);
    Rig rig;
    addNote(rig, 0, 3, "n");
    FakeWindow &window = rig.open(), &other = rig.open();
    const auto choose = [&](int id) { chooseIn(rig, window, onNote(window, "n"), id); };
    const auto item = [&](NoteCommand command) { return itemOf(window.menuItems, (int)command); };
    choose(kNoteStyleId + 2);
    CHECK(itemOf(window.menuItems, kNoteStyleId)->checked);
    CHECK_EQ(wordsIn(rig, 0), "3:n/heading");
    CHECK(window.paint().rows.size() == other.paint().rows.size());
    choose(0);
    CHECK(itemOf(window.menuItems, kNoteStyleId + 2)->checked && !itemOf(window.menuItems, kNoteStyleId)->checked);
    CHECK_EQ(wordsIn(rig, 0), "3:n/heading");

    CHECK_EQ(rowsOf(window), "= 0 1 2 n = 3 4 5");
    for (const char *rows : {"= 0 1 2 = n 3 4 5", "= 0 1 2 = 3 n 4 5", "= 0 1 2 = 3 4 n 5", "= 0 1 2 = 3 4 5 n"}) {
        choose((int)NoteCommand::MoveDown);                  // past the album's header first
        CHECK_EQ(rowsOf(window), rows);
        CHECK_EQ(rowsOf(other), rows);
    }
    choose((int)NoteCommand::MoveUp);
    CHECK(!item(NoteCommand::MoveDown)->enabled && item(NoteCommand::MoveUp)->enabled);
    CHECK_EQ(rowsOf(window), "= 0 1 2 = 3 4 n 5");

    choose((int)NoteCommand::Edit);
    CHECK(rig.noteWindows.forms.back().title == "Edit Note" && rig.noteWindows.forms.back().style == "heading");
    rig.noteWindows.save("n", "plain");
    CHECK(rig.noteWindows.prompts.empty());

    choose((int)NoteCommand::Delete);
    CHECK(rig.noteWindows.prompts.size() == 1 && rig.noteWindows.prompts[0].title == "Delete this note?" && rig.noteWindows.destroying[0]);
    rig.noteWindows.answered(1);
    CHECK_EQ(rowsOf(other), "= 0 1 2 = 3 4 n 5");
    choose((int)NoteCommand::Delete);
    rig.noteWindows.answered(0);
    CHECK_EQ(rowsOf(window), "= 0 1 2 = 3 4 5");
    CHECK_EQ(rowsOf(other), "= 0 1 2 = 3 4 5");
    CHECK_EQ(storedNotes(0), "none");
}

uint64_t addSticky(Rig &rig, size_t at, const std::string &words, bool over, const NoteLook &look = {}) {
    PlaylistNotesStore &store = rig.notes.store();
    const uint64_t id = store.beginDraft(refOf(0), at, true, over);
    CHECK(store.edit(refOf(0), id, words, "sticky") == NoteSave::Saved && store.setLook(refOf(0), id, look) == NoteSave::Saved);
    return id;
}
// A sticky note as it is kept: its size, and what else is true of it.
std::string lookIn(Rig &rig, uint64_t id) {
    for (const Note &note : rig.notes.store().notesOf(refOf(0))) {
        if (note.id != id) continue;
        return std::to_string(note.look.width) + "x" + std::to_string(note.look.lines) + (note.look.collapsed ? " folded" : "") + (note.over ? " over" : "");
    }
    return "gone";
}
void drag(Rig &rig, FakeWindow &window, Point from, Point to) {
    window.input->pressed(PanelPart::List, pointer(from));
    window.input->dragged(PanelPart::List, pointer(to));
    window.input->released(PanelPart::List, pointer(to));
    rig.tell();
}

TEST(a_sticky_notes_corner_resizes_it) {
    for (const DisplayStyle style : {kDisplayStyleList, kDisplayStyleRows}) {
        reset();
        addAlbums("A", 9);
        Rig rig;
        rig.set(simplaylist_config::kDisplayStyle, style);
        const uint64_t id = addSticky(rig, 2, "n", false);
        FakeWindow &window = rig.open(), &other = rig.open();
        const PanelAccess panel(*window.input), beside(*other.input);
        const Rect paper = panel.paperOf(id), row = panel.rowBox(panel.rowOfNote(id));
        CHECK_EQ(paper.w, 250.0);
        CHECK(paper.y > row.y && paper.bottom() < row.bottom());
        const double line = (paper.h - 16) / 2;
        const Point corner{paper.right() - 4, paper.bottom() - 4}, to{corner.x - 50, corner.y + 2 * line};
        said();
        window.input->pressed(PanelPart::List, pointer(corner));
        window.input->dragged(PanelPart::List, pointer(to));
        CHECK_EQ(lookIn(rig, id), "250x2");                  // nothing is saved while it's dragged
        CHECK(panel.paperOf(id) == (Rect{paper.x, paper.y, 200, paper.h + 2 * line}));
        CHECK_EQ(panel.rowBox(panel.rowOfNote(id)).h, row.h + 2 * line);
        CHECK(beside.paperOf(id) == paper);
        window.input->released(PanelPart::List, pointer(to));
        rig.tell();
        CHECK_EQ(lookIn(rig, id), "200x4");
        CHECK(beside.paperOf(id) == panel.paperOf(id));
        CHECK_EQ(window.count("drag"), 0);
        CHECK_EQ(selected(0), "000000000");
        const Rect larger = panel.paperOf(id);
        drag(rig, window, {larger.right() - 4, larger.bottom() - 4}, {-900, -900});
        CHECK_EQ(lookIn(rig, id), "80x1");

        // The size it is kept with comes back when it can't be saved, and when the press is taken away.
        const Rect least = panel.paperOf(id);
        const Point end{least.right() - 4, least.bottom() - 4};
        click(rig, window, end);
        CHECK_EQ(lookIn(rig, id), "80x1");
        refusesProperties() = true;
        drag(rig, window, end, {end.x + 90, end.y});
        refusesProperties() = false;
        CHECK(rig.noteWindows.prompts.size() == 1 && panel.paperOf(id) == least);
        window.input->pressed(PanelPart::List, pointer(end));
        window.input->dragged(PanelPart::List, pointer({end.x + 90, end.y}));
        CHECK_EQ(panel.paperOf(id).w, 170.0);
        window.input->pressCancelled(PanelPart::List);
        CHECK(panel.paperOf(id) == least);
        CHECK_EQ(lookIn(rig, id), "80x1");
        CHECK(rig.noteWindows.forms.empty());
    }
}

TEST(a_sticky_note_folds_away_by_its_button) {
    for (const DisplayStyle style : {kDisplayStyleList, kDisplayStyleRows}) {
        reset();
        addAlbums("A", 9);
        Rig rig;
        rig.set(simplaylist_config::kDisplayStyle, style);
        const uint64_t id = addSticky(rig, 2, "n", false);
        FakeWindow &window = rig.open();
        const PanelAccess panel(*window.input);
        const Rect open = panel.paperOf(id);
        click(rig, window, {open.right() - 8, open.y + 8});
        CHECK_EQ(lookIn(rig, id), "250x2 folded");
        CHECK_EQ(panel.rowBox(panel.rowOfNote(id)).h, style == kDisplayStyleRows ? 28.0 : 22.0);
        const Point middle = panel.paperOf(id).centre();
        click(rig, window, middle, 0, 2);
        CHECK(rig.noteWindows.forms.empty());                // the second click of that double-click
        window.input->pressed(PanelPart::List, pointer(middle));
        window.input->released(PanelPart::List, pointer({middle.x, middle.y + 90}));
        rig.tell();
        CHECK_EQ(lookIn(rig, id), "250x2 folded");
        click(rig, window, middle);
        CHECK_EQ(lookIn(rig, id), "250x2");
        CHECK(panel.paperOf(id) == open);
        CHECK_EQ(selected(0), "000000000");
    }
}

TEST(a_note_over_a_track_takes_no_row_and_every_press_on_it) {
    for (const DisplayStyle style : {kDisplayStyleList, kDisplayStyleRows}) {
        reset();
        addAlbums("A", 6);
        Rig rig;
        rig.set(simplaylist_config::kDisplayStyle, style);
        const uint64_t id = addSticky(rig, 2, "sheet", true), tag = addSticky(rig, 2, "tag", true, {.collapsed = true});
        FakeWindow &window = rig.open();
        const PanelAccess panel(*window.input);
        CHECK_EQ(rowsOf(window), "= 0 1 2 = 3 4 5");
        CHECK_EQ(window.paint().notesOver.size(), size_t(2));
        CHECK_EQ(panel.rowOfNote(id), -1);
        const Rect track = panel.rowBox(panel.rows().rowForPlaylistIndex(2)), sheet = panel.paperOf(id), tab = panel.paperOf(tag);
        CHECK_EQ(sheet.y, track.y + 2);
        CHECK(sheet.right() == window.listSize().w - 52 && sheet.w == 250);
        CHECK(tab.w == 26 && tab.y >= track.y && tab.bottom() <= track.bottom());

        click(rig, window, {30, panel.rowBox(panel.rows().rowForPlaylistIndex(5)).centre().y - window.offset.y});
        const std::string before = selected(0);
        const Point body{sheet.x + 60, sheet.bottom() - 6};
        said();
        click(rig, window, body);
        CHECK_EQ(selected(0), before);
        click(rig, window, body, 0, 2);
        CHECK(rig.noteWindows.forms.size() == 1 && rig.noteWindows.forms[0].words == "sheet");
        rig.noteWindows.cancel();
        CHECK(said().empty());                               // and nothing plays
        menuAt(rig, window, PanelPart::List, body);
        CHECK(!window.menu.host && itemOf(window.menuItems, (int)NoteCommand::Over)->checked);
        const ToolTip tip = window.input->listToolTip(body);
        CHECK(tip.text == "sheet" && tip.over == sheet);
        drag(rig, window, {sheet.x + 4, sheet.bottom() - 4}, {sheet.x + 44, sheet.bottom() - 4});
        CHECK_EQ(lookIn(rig, id), "210x2 over");
        CHECK_EQ(panel.paperOf(id).right(), sheet.right());
        click(rig, window, tab.centre());
        CHECK_EQ(lookIn(rig, tag), "250x2 over");
        CHECK_EQ(selected(0), before);
        click(rig, window, {panel.paperOf(tag).x - 8, track.y + track.h / 2});
        CHECK_EQ(selected(0), "001000");                  // beside it is the track

        window.areas.clear();
        window.resize({700, 400});
        CHECK(!window.areas.empty());
        CHECK_EQ(panel.paperOf(id).right(), window.listSize().w - 52);
        rig.set(simplaylist_config::kDisplayStyle, kDisplayStyleGrid);
        rig.settingsWritten();
        CHECK(window.paint().notesOver.empty());
        CHECK(window.input->listToolTip(body).text.empty());
    }
}

TEST(a_note_over_a_track_is_scrolled_to) {
    for (const DisplayStyle style : {kDisplayStyleList, kDisplayStyleRows}) {
        reset();
        addAlbums("A", 90);
        Rig rig;
        rig.set(simplaylist_config::kDisplayStyle, style);
        const uint64_t last = addSticky(rig, 89, "last", true, {.lines = 8}), first = addSticky(rig, 3, "first", true), end = addSticky(rig, 90, "end", true);
        FakeWindow &window = rig.open();
        const PanelAccess panel(*window.input);
        auto &controller = static_cast<PanelController &>(*window.input);
        CHECK(panel.paperOf(last).bottom() <= window.document.h);   // it stays in the list
        CHECK(panel.rowOfNote(end) >= 0);                    // where there is no track it has a row
        const auto shows = [&](uint64_t id) {
            const Rect paper = panel.paperOf(id), seen{window.offset.x, window.offset.y, window.listSize().w, window.listSize().h};
            return !paper.empty() && paper == intersection(paper, seen);
        };
        CHECK(!shows(last));
        controller.revealNote(last, refOf(0));
        CHECK(shows(last) && !shows(first));
        controller.revealNote(first, refOf(0));
        CHECK(shows(first));
        if (style == kDisplayStyleRows) continue;            // which has no sideways
        for (const char *wide : {"Date", "Codec", "Bitrate", "Sample Rate"}) toggleColumn(rig, window, wide);
        window.resize({300, 400});
        window.offset.x = window.document.w - window.listSize().w;
        window.input->scrolled(window.offset);
        CHECK(window.offset.x > 0 && !shows(first));
        controller.revealNote(first, refOf(0));
        CHECK(shows(first));
    }
}

TEST(a_panel_can_close_while_a_failed_resize_is_told) {
    reset();
    addAlbums("A", 6);
    Rig rig;
    const uint64_t id = addSticky(rig, 2, "n", false);
    FakeWindow &window = rig.open();
    const Rect paper = PanelAccess(*window.input).paperOf(id);
    const Point corner{paper.right() - 4, paper.bottom() - 4};
    refusesProperties() = true;
    rig.noteWindows.whileOpen = [&] {
        window.end();
        window.input.reset();
    };
    window.input->pressed(PanelPart::List, pointer(corner));
    window.input->dragged(PanelPart::List, pointer({corner.x - 50, corner.y}));
    window.input->released(PanelPart::List, pointer({corner.x - 50, corner.y}));
    refusesProperties() = false;
    CHECK_EQ(rig.noteWindows.prompts.size(), size_t(1));
    CHECK_EQ(lookIn(rig, id), "250x2");
    rig.settle();
}

TEST(a_new_note_can_lie_over_its_track) {
    reset();
    addAlbums("A", 6);
    Rig rig;
    FakeWindow &window = rig.open();
    chooseIn(rig, window, at(window, 4), (int)TrackCommand::NoteOverTrack);
    CHECK(rig.noteWindows.forms.size() == 1 && rig.noteWindows.forms[0].style == "sticky");
    rig.noteWindows.save("new", "sticky");
    CHECK_EQ(wordsIn(rig, 0), "4u:new/sticky");
    CHECK_EQ(rowsOf(window), "= 0 1 2 = 3 4 5");
    CHECK(window.paint().notesOver.size() == 1 && window.paint().notesOver[0].words == "new");
}

TEST(a_sticky_notes_menu_changes_its_look_and_place) {
    reset();
    addAlbums("A", 6);
    Rig rig;
    const uint64_t id = addSticky(rig, 3, "n", false, {5, 320, false});
    FakeWindow &window = rig.open();
    const PanelAccess panel(*window.input);
    const auto choose = [&](NoteCommand command) {
        const Rect paper = panel.paperOf(id);
        chooseIn(rig, window, {paper.x + paper.w / 2, paper.centre().y}, (int)command);
    };
    choose(NoteCommand::Collapse);
    CHECK_EQ(lookIn(rig, id), "320x5 folded");
    choose(NoteCommand::UsualSize);
    CHECK_EQ(lookIn(rig, id), "250x2 folded");
    choose(NoteCommand::Over);
    CHECK_EQ(lookIn(rig, id), "250x2 folded over");
    CHECK_EQ(rowsOf(window), "= 0 1 2 = 3 4 5");
    choose(NoteCommand::Collapse);
    CHECK_EQ(lookIn(rig, id), "250x2 over");
    choose(NoteCommand::MoveDown);
    CHECK_EQ(wordsIn(rig, 0), "4u:n/sticky");
    choose(NoteCommand::Over);
    CHECK_EQ(lookIn(rig, id), "250x2");
    CHECK_EQ(rowsOf(window), "= 0 1 2 = 3 n 4 5");
    CHECK(rig.noteWindows.prompts.empty());
}

TEST(a_sticky_notes_corner_has_its_cursor) {
    reset();
    addAlbums("A", 90);
    Rig rig;
    const uint64_t id = addSticky(rig, 1, "n", false), over = addSticky(rig, 4, "o", true);
    FakeWindow &window = rig.open();
    const PanelAccess panel(*window.input);
    const auto moveTo = [&](Point where) {
        window.pointer = where;
        window.input->hovered(PanelPart::List, where);
        return window.cursor;
    };
    const Rect paper = panel.paperOf(id), sheet = panel.paperOf(over);
    const Point corner{paper.right() - 4, paper.bottom() - 4};
    CHECK(moveTo(paper.centre()) == Cursor::Arrow);
    CHECK(moveTo(corner) == Cursor::ResizeBottomRight);
    CHECK(window.input->cursorWanted(PanelPart::List, corner));
    CHECK(moveTo(paper.centre()) == Cursor::Arrow);
    CHECK(!window.input->cursorWanted(PanelPart::List, paper.centre()));
    CHECK(moveTo({sheet.x + 4, sheet.bottom() - 4}) == Cursor::ResizeBottomLeft);
    window.input->hovered(PanelPart::List, std::nullopt);
    CHECK(window.cursor == Cursor::Arrow);
    CHECK(moveTo(corner) == Cursor::ResizeBottomRight);
    window.scroll(300);
    CHECK(window.cursor == Cursor::Arrow);                   // it went from under the pointer
    window.scroll(0);
    CHECK(window.cursor == Cursor::ResizeBottomRight);
    window.covered = true;
    window.cursor = Cursor::Text;
    CHECK(moveTo(corner) == Cursor::Text);                   // another view's
    window.covered = false;
    CHECK(moveTo(corner) == Cursor::ResizeBottomRight);
    window.pointer = Point{corner.x + 60, corner.y};
    drag(rig, window, corner, *window.pointer);
    CHECK_EQ(lookIn(rig, id), "310x2");
    CHECK(window.cursor == Cursor::ResizeBottomRight);
    // The corner stops at the least width, the mouse goes on.
    const Rect wide = panel.paperOf(id);
    window.pointer = Point{wide.x + 20, wide.bottom() - 4};
    drag(rig, window, {wide.right() - 4, wide.bottom() - 4}, *window.pointer);
    CHECK_EQ(lookIn(rig, id), "80x2");
    CHECK(window.cursor == Cursor::Arrow);
}

TEST(a_note_let_go_of_in_grid_keeps_its_size) {
    reset();
    addAlbums("A", 9);
    Rig rig;
    const uint64_t id = addSticky(rig, 2, "n", false);
    FakeWindow &window = rig.open();
    const PanelAccess panel(*window.input);
    const Rect paper = panel.paperOf(id);
    const Point corner{paper.right() - 4, paper.bottom() - 4}, to{corner.x - 50, corner.y};
    window.input->pressed(PanelPart::List, pointer(corner));
    window.input->dragged(PanelPart::List, pointer(to));
    CHECK_EQ(panel.paperOf(id).w, 200.0);
    rig.set(simplaylist_config::kDisplayStyle, kDisplayStyleGrid);
    rig.settingsWritten();
    CHECK(panel.paperOf(id).empty());                         // Grid shows no notes
    window.input->released(PanelPart::List, pointer(to));
    rig.set(simplaylist_config::kDisplayStyle, kDisplayStyleList);
    rig.settingsWritten();
    CHECK_EQ(lookIn(rig, id), "250x2");
    CHECK_EQ(panel.paperOf(id).w, 250.0);
}

TEST(a_note_over_a_track_covers_its_links) {
    reset();
    browserLists();
    Rig rig;
    withBrowser(rig);
    const uint64_t id = addSticky(rig, 2, "n", true, {.width = 1000});
    FakeWindow &window = rig.open();
    window.reachable = window.searchTakes = true;
    const PanelAccess panel(*window.input);
    const Point where = at(window, 2, kArtist);
    CHECK(panel.paperOf(id).contains(where));
    window.pointer = where;
    window.input->hovered(PanelPart::List, where);
    CHECK(window.cursor == Cursor::Arrow);
    CHECK(rig.notes.store().remove(refOf(0), id) == NoteSave::Saved);
    rig.panels.alive()[0]->notesChanged(refOf(0));
    window.input->hovered(PanelPart::List, where);
    CHECK(window.cursor == Cursor::Hand);
}

TEST(a_note_that_moves_out_of_view_is_followed) {
    reset();
    addAlbums("A", 90);
    Rig rig;
    addNote(rig, 0, 1, "n");
    FakeWindow &window = rig.open();
    const PanelAccess panel(*window.input);
    window.menuLater = true;
    chooseIn(rig, window, onNote(window, "n"), 0);
    window.scroll(600);
    window.pick = (int)NoteCommand::MoveDown;
    window.chooseLater();
    CHECK(rowsOf(window).starts_with("n 2"));
}

TEST(a_refused_change_from_a_notes_menu_says_so) {
    reset();
    addAlbums("A", 6);
    Rig rig;
    const uint64_t id = addNote(rig, 0, 0, "n");
    FakeWindow &window = rig.open();
    const auto &prompts = rig.noteWindows.prompts;
    refusesProperties() = true;
    chooseIn(rig, window, onNote(window, "n"), kNoteStyleId + 1);
    CHECK(prompts.size() == 1 && prompts[0].message == noteUnchanged(NoteSave::Failed)->message);
    CHECK_EQ(wordsIn(rig, 0), "0:n/plain");
    refusesProperties() = false;
    chooseIn(rig, window, onNote(window, "n"), (int)NoteCommand::MoveUp);   // off, yet asked for
    CHECK(prompts.size() == 2 && prompts[1].message == noteUnchanged(NoteSave::Refused)->message);
    for (const int choice : {kNoteStyleId + 1, (int)NoteCommand::MoveDown}) {
        const uint64_t gone = rig.notes.store().notesOf(refOf(0)).empty() ? addNote(rig, 0, 0, "n") : id;
        rig.panels.alive()[0]->notesChanged(refOf(0));
        const size_t before = prompts.size();
        window.whileMenu = [&] { rig.notes.store().remove(refOf(0), gone); };
        chooseIn(rig, window, onNote(window, "n"), choice);
        window.whileMenu = nullptr;
        CHECK(prompts.size() == before + 1 && prompts.back().message == noteUnchanged(NoteSave::Gone)->message);
        CHECK_EQ(rowsOf(window), "= 0 1 2 = 3 4 5");
    }
}

TEST(a_notes_menu_is_about_the_playlist_it_was_opened_on) {
    reset();
    addAlbums("A", 6);
    addAlbums("B", 3);
    Rig rig;
    addNote(rig, 0, 3, "n");
    FakeWindow &window = rig.open();
    window.menuLater = true;
    chooseIn(rig, window, onNote(window, "n"), 0);
    active() = 1;
    rig.tell();
    window.pick = (int)NoteCommand::MoveDown;
    window.chooseLater();
    CHECK_EQ(wordsIn(rig, 0), "4:n/plain");                  // no header is known of a list that isn't shown
    CHECK(rig.noteWindows.prompts.empty());
}

TEST(a_panel_made_anew_shows_its_notes) {
    reset();
    addAlbums("A", 6);
    Rig rig;
    addNote(rig, 0, 1, "n");
    FakeWindow &window = rig.open();
    window.input->configure({{"jl_style", "rows"}});
    rig.settle();
    CHECK_EQ(rowsOf(window), "= 0 n 1 2 = 3 4 5");
}

}  // namespace world
