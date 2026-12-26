//
//  IntakeTagWindowTests.cpp
//  foo_jl_intake_mac
//
//  The tag review window without its controls (IntakeTagWindow).
//   - what it shows: fixtures/tagwindow/shown.txt was recorded from the
//     controls of the macOS window for replies.json (invented): every text,
//     colour, tooltip, spoken label, button state and column width, before a
//     release, opened, with picks, after another reply and blocked;
//   - what the user does, as Tests/IntakeTagReviewWindowTests.mm does it on
//     the real window: clicks, keys, typing, a column's picks, the buttons,
//     closing with and without the prompt.
//
#include "Suite.h"
#include "TagWindowFake.h"

#include <fstream>
#include <sstream>

#include "common/Json.h"
#include "intake/IntakeTagWindowLayout.h"

using namespace jl;
using namespace jl::intake;

namespace {

std::string fileText(const char *name) {
    std::ifstream in(std::string(JL_FIXTURES "/tagwindow/") + name, std::ios::binary);
    std::stringstream all;
    all << in.rdbuf();
    return all.str();
}

TagRelease reply(const char *which) {
    const Json all = parseJson(fileText("replies.json")).value();
    const TagsParseResult r = parseTagsReply(*all.find(which), {}, kPosix);
    CHECK(r.ok, "the reply is read");
    return r.release;
}

struct Rig {
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    double now = 100;
    std::shared_ptr<TagWindow> window = TagWindow::create(executor, [this] { return now; });
    std::shared_ptr<TagViewFake::Seen> view = watch(window);
    std::vector<TagRequest> requests;
    std::vector<std::string> undos, switches;
    int closes = 0, picks = 0;

    Rig() {
        window->events.request = [this](TagRequest r) { requests.push_back(r); };
        window->events.undo = [this](const std::string &id) { undos.push_back(id); };
        window->events.switchSource = [this](TagSource s, const std::string &id) {
            switches.push_back(std::string(tagSourceKey(s)) + " " + id);
        };
        window->events.closed = [this] { closes++; };
        window->events.picksChanged = [this] { picks++; };
    }
    explicit Rig(const char *which) : Rig() { window->open(reply(which)); }

    TagTableRowPtr row(const char *path, const char *field) const { return window->rowAt(tagRowKey(path, field)); }
    TagCell cell(const char *path, const char *field, TagColumn column, bool selected = false) const {
        return window->cell(*row(path, field), column, selected).value_or(TagCell());
    }
    const TagPick *picked(const char *path, const char *field) const { return window->model().pick(path, field); }
    TagKeyResult key(Key k, const TagTableRowPtr &on, unsigned modifiers = 0) {
        return window->key({k, {}, modifiers, false}, on.get());
    }
    bool type(const char *path, const char *field, const char *text) {
        const std::optional<std::string> start = window->beginTyping(*row(path, field));
        if (!start) return false;
        window->endTyping(true, *start, text);
        return true;
    }
};

std::string quoted(const std::string &s) {
    std::string out = "\"";
    for (char c : s) out += c == '\n' ? std::string("\\n") : std::string(1, c);
    return out + "\"";
}

const char *name(Role r) {
    switch (r) {
        case Role::Text: return "text";
        case Role::SecondaryText: return "second";
        case Role::TertiaryText: return "third";
        default: return "?";
    }
}

const char *name(TagHintColour c, bool dimmed) {
    if (dimmed) return "third";
    switch (c) {
        case TagHintColour::Green: return "green";
        case TagHintColour::Red: return "red";
        case TagHintColour::Orange: return "orange";
        case TagHintColour::Grey:
        case TagHintColour::None: return "second";
    }
    return "?";
}

// The lines the recorder wrote for one step.
std::string shown(const TagWindow &w, const char *step, const std::string &selected, std::vector<double> &widths,
                  const std::vector<double> &fitted) {
    std::ostringstream out;
    out << "== " << step << "\n";
    const TagHeader h = w.header();
    const TagControlStates c = w.controls();
    out << "window " << quoted(h.windowTitle) << "\n";
    const auto line = [&](const std::string &s) {
        if (!s.empty()) out << "line " << quoted(s) << "\n";
    };
    line(h.title);
    line(h.status);
    line(h.statusChange);
    line(h.mb.text);
    line(h.discogs.text);
    for (const std::string &s : h.issues) line(s);
    line(h.recovery);
    line(h.write);
    line(h.note);
    for (const TagSourceLine *s : {&h.mb, &h.discogs}) {
        if (!s->hasMenu) continue;
        for (const auto &r : s->releases) {
            out << "item " << quoted(r.title) << " " << r.id << (r.current ? " checked" : "") << "\n";
        }
    }
    for (const TagUndoRecord &u : c.undoRecords) out << "item " << quoted(tagUndoLabel(u)) << " " << u.undoId << "\n";
    const auto button = [&](const char *what, const TagButton &b) {
        out << what << " " << quoted(b.title) << (b.shown ? "" : " hidden") << (b.enabled ? "" : " off") << " tip "
            << quoted(b.tip) << "\n";
    };
    button("apply", c.apply);
    button("preview", c.preview);
    button("better", c.allBetter);
    button("clear", c.clear);
    button("undo", c.undo);
    button("finish", c.finish);
    button("again", c.readAgain);
    const TagFooter f = w.footer();
    out << "footer " << quoted(f.counts) << " remember" << (f.rememberEnabled ? "" : " off") << " "
        << quoted(f.rememberNames) << "\n";

    static const char *const ids[] = {"field", "current", "mb", "discogs", "canonical", "new"};
    const std::vector<TagColumn> columns = w.columns();
    if (!fitted.empty()) widths = fitted;
    for (size_t i = 0; i < columns.size(); i++) {
        const TagColumnSpec &spec = tagColumnSpec(columns[i]);
        out << "column " << quoted(w.columnTitle(columns[i])) << " " << widths[i] << " " << spec.minWidth << " tip "
            << quoted(spec.tip) << "\n";
    }
    const std::function<void(const TagTableRowPtr &)> visit = [&](const TagTableRowPtr &row) {
        const bool open = w.expanded(row->key), chosen = row->key == selected;
        out << (row->children.empty() ? " " : open ? "-" : "+");
        if (row->kind == TagTableRow::Kind::Group) {
            const TagGroupCell g = w.groupCell(*row);
            out << " group " << quoted(g.title) << (g.dimmed ? " third" : " text") << " note " << quoted(g.note)
                << " tip " << quoted(g.tip);
        } else {
            out << " row";
        }
        out << (chosen ? " selected" : "") << "\n";
        for (TagColumn column : columns) {
            const std::optional<TagCell> cell = w.cell(*row, column, chosen);
            if (!cell) continue;
            out << "  " << ids[static_cast<size_t>(column)] << ": " << quoted(cell->text) << " " << name(cell->colour);
            if (cell->smallFont) out << " fine";
            if (!cell->hint.empty()) out << " hint " << cell->hint << " " << name(cell->hintColour, cell->hintDimmed);
            if (!cell->agree.empty()) out << " " << cell->agree;
            if (cell->mark != TagMark::None) out << " mark " << (cell->mark == TagMark::Check ? "yellow" : "orange");
            if (cell->picked) out << " picked";
            if (cell->focused) out << " focused";
            out << " tip " << quoted(cell->tip);
            if (!cell->spoken.empty()) out << " spoken " << quoted(cell->spoken);
            out << "\n";
        }
        if (open) {
            for (const TagTableRowPtr &child : row->children) visit(child);
        }
    };
    for (const TagTableRowPtr &row : w.rows()) visit(row);
    return out.str();
}

} // namespace

TEST(whatItShows) {
    g_context = "what it shows";
    Rig rig;
    TagWindow &w = *rig.window;
    std::vector<double> widths;
    std::string all;
    const auto step = [&](const char *title, const std::string &selected = {}) {
        all += shown(w, title, selected, widths, w.fitColumns(998));
    };
    step("before a release");
    w.setPlaceholderTitle("Find intake record: One");
    w.setHeaderNote("A note.");
    CHECK_EQ(w.header().windowTitle, "Find intake record: One", "the placeholder");
    CHECK_EQ(w.header().title, "Find intake record: One", "in the header too");
    w.open(reply("income"));
    step("opened");
    w.setExpanded("ids", true);
    w.setExpanded(tagRowKey("", "ALBUM"), true);
    CHECK(w.pick(*rig.row("", "ALBUMARTIST"), TagColumn::Discogs), "a pick");
    CHECK(w.pick(*rig.row("", "ALBUM"), TagColumn::Mb), "another");
    CHECK(w.pick(*rig.row("01.wav", "TITLE"), TagColumn::Discogs), "a third");
    w.model().pickTyped("01.wav", "ARTIST", "");
    w.modelChanged();
    w.setLiveStatus("placing");
    w.block(kTagControlApply | kTagControlClear | kTagControlSwitchRelease, "Writing tags");
    // The recorded window drew the ring where the last pick on the row put it.
    CHECK(w.focusColumn() == TagColumn::Discogs, "the focus is where the last pick was");
    step("picks", tagRowKey("", "ALBUMARTIST"));
    w.merge(reply("library"), TagReviewModel::MergeKind::Reread);
    w.unblock(kTagControlAll);
    w.setLiveStatus({});
    w.setHeaderNote({});
    step("library");
    w.block(kTagControlAll, "Reading");
    step("blocked");

    std::istringstream got(all), want(fileText("shown.txt"));
    std::string a, b;
    int number = 0;
    while (true) {
        const bool more = static_cast<bool>(std::getline(got, a)), wanted = static_cast<bool>(std::getline(want, b));
        if (!more && !wanted) break;
        number++;
        if (more && wanted && a == b) continue;
        CHECK_EQ(more ? a : "(nothing)", wanted ? b : "(nothing)", ("line " + std::to_string(number)).c_str());
    }
    CHECK(number > 200, "the recorded file is there");
}

TEST(clicks) {
    g_context = "clicks";
    Rig rig("income");
    TagWindow &w = *rig.window;
    const TagTableRowPtr artist = rig.row("", "ALBUMARTIST"), third = rig.row("03.m4a", "TITLE");
    rig.view->shown.clear();
    CHECK(w.pick(*artist, TagColumn::Mb), "a candidate is picked");
    CHECK_EQ(rig.picks, 1, "and reported");
    CHECK_EQ(rig.view->count("row " + artist->key), 1u, "its row is drawn again");
    CHECK_EQ(rig.view->count("table"), 0u, "the others aren't");
    CHECK(rig.view->count("footer") == 1 && rig.view->count("controls") == 1, "the footer and the buttons are");
    CHECK(!w.pick(*artist, TagColumn::Mb), "again: nothing changes");
    CHECK(w.pick(*artist, TagColumn::Current) && !rig.picked("", "ALBUMARTIST"), "Current clears it");
    CHECK(!w.pick(*artist, TagColumn::Field) && !w.pick(*artist, TagColumn::NewValue), "nothing to pick there");
    CHECK(!w.pick(*rig.row("", "DATE"), TagColumn::Canonical), "no candidate");
    CHECK(!w.pick(*third, TagColumn::Mb), "a file that takes no writes");
    CHECK(!w.pick(*w.rows()[0], TagColumn::Mb), "a group");
    const TagTableRowPtr value = rig.row("", "ALBUM")->children.at(0);
    CHECK(!w.pick(*value, TagColumn::Current) && !w.mayType(*value) && !w.columnChoice(*value, TagColumn::Mb),
          "one value of a mixed field is only shown");
    CHECK(!w.cell(*value, TagColumn::Mb, false) && !w.cell(*value, TagColumn::NewValue, false), "without other cells");

    w.click(*artist, TagColumn::Discogs);
    CHECK(rig.picked("", "ALBUMARTIST") && w.focusColumn() == TagColumn::Discogs, "a click picks and takes the focus");
    w.click(*rig.row("", "DATE"), TagColumn::Canonical);
    CHECK(w.focusColumn() == TagColumn::Discogs, "a click on an empty cell doesn't take it");
    w.click(*artist, TagColumn::Current);
    w.click(*artist, TagColumn::Mb);
    w.click(*artist, TagColumn::Current);
    CHECK(w.focusColumn() == TagColumn::Current && !rig.picked("", "ALBUMARTIST"), "a click on Current");
    // The picked cell clicked again: the row is drawn with the ring there, then the focus goes back.
    w.click(*artist, TagColumn::Mb);
    rig.key(Key::Left, artist);
    CHECK(w.focusColumn() == TagColumn::Current, "Left of MusicBrainz");
    w.click(*artist, TagColumn::Mb);
    CHECK(w.focusColumn() == TagColumn::Current, "a click on the picked cell leaves the focus");

    w.block(kTagControlPicks, "Writing tags");
    CHECK(!w.pick(*artist, TagColumn::Discogs) && !w.mayType(*artist) && !w.picksAllowed(), "picks blocked");
    w.unblock(kTagControlPicks);
    CHECK(w.pick(*artist, TagColumn::Discogs), "and allowed again");
}

TEST(keys) {
    g_context = "keys";
    Rig rig("income");
    TagWindow &w = *rig.window;
    const TagTableRowPtr artist = rig.row("", "ALBUMARTIST"), date = rig.row("", "DATE"), group = w.rows()[0];
    const TagTableRowPtr value = rig.row("", "ALBUM")->children.at(0);
    rig.view->shown.clear();
    CHECK(rig.key(Key::Right, artist) == TagKeyResult::Done && w.focusColumn() == TagColumn::Mb, "Right");
    CHECK_EQ(rig.view->count("row " + artist->key), 1u, "the ring moves");
    CHECK(rig.cell("", "ALBUMARTIST", TagColumn::Mb, true).focused && !rig.cell("", "ALBUMARTIST", TagColumn::Mb).focused,
          "only in the selected row");
    rig.key(Key::Right, artist);
    rig.key(Key::Right, artist);
    rig.key(Key::Right, artist);
    CHECK(w.focusColumn() == TagColumn::Canonical, "to the last");
    CHECK(rig.key(Key::Left, date) == TagKeyResult::Done && w.focusColumn() == TagColumn::Discogs, "Left, over an empty cell");
    CHECK(rig.key(Key::Space, artist) == TagKeyResult::Done, "Space");
    CHECK(rig.picked("", "ALBUMARTIST") && rig.picked("", "ALBUMARTIST")->source == TagSource::Discogs, "picks");
    CHECK(rig.key(Key::Return, artist) == TagKeyResult::Type, "Return types");
    CHECK(rig.key(Key::Space, group) == TagKeyResult::Toggle && rig.key(Key::Return, group) == TagKeyResult::Toggle,
          "both toggle a group");
    CHECK(rig.key(Key::Left, group) == TagKeyResult::Pass && rig.key(Key::Right, nullptr) == TagKeyResult::Pass,
          "the arrows are the table's own there");
    CHECK(rig.key(Key::Space, value) == TagKeyResult::Pass && rig.key(Key::Return, value) == TagKeyResult::Pass &&
              rig.key(Key::Space, nullptr) == TagKeyResult::Pass,
          "nothing on a value's line, nor without a selection");
    CHECK(rig.key(Key::Left, artist, ModAlt) == TagKeyResult::Pass && rig.key(Key::Escape, artist, ModShift) == TagKeyResult::Pass &&
              rig.key(Key::Down, artist) == TagKeyResult::Pass,
          "other keys are the table's");
    CHECK(rig.key(Key::Escape, nullptr) == TagKeyResult::Done && rig.view->prompts.size() == 1 && !w.closed(),
          "Escape asks to close");
}

TEST(typing) {
    g_context = "typing";
    Rig rig("income");
    TagWindow &w = *rig.window;
    const TagTableRowPtr artist = rig.row("01.wav", "ARTIST"), title = rig.row("01.wav", "TITLE");
    CHECK_EQ(w.beginTyping(*artist).value_or("?"), "A; B", "from the current value");
    CHECK(w.typing() && !w.mayType(*title) && !w.beginTyping(*title), "one at a time");
    w.endTyping(true, "A; B", "A; B");
    CHECK(!w.typing() && !rig.picked("01.wav", "ARTIST") && rig.picks == 0, "the start text picks nothing");
    CHECK(rig.type("01.wav", "ARTIST", "A; C; D") && rig.picked("01.wav", "ARTIST")->value == TagValue({"A", "C", "D"}),
          "artists are split");
    CHECK_EQ(w.footer().rememberNames, "Saves: A, C, D", "their names can be saved");
    CHECK(rig.type("01.wav", "TITLE", "") && rig.picked("01.wav", "TITLE")->value.empty(), "an empty text removes");
    CHECK_EQ(rig.picks, 2, "both reported");
    w.beginTyping(*title);
    w.endTyping(false, "", "dropped");
    CHECK(rig.picked("01.wav", "TITLE")->value.empty() && rig.picks == 2, "Escape drops the typing");
    CHECK_EQ(w.beginTyping(*rig.row("", "ALBUM")).value_or("?"), "", "nothing to start from where the files disagree");
    w.endTyping(false, "", "");
    CHECK(!w.mayType(*rig.row("03.m4a", "TITLE")) && !w.mayType(*w.rows()[0]), "no typing there");
    CHECK_EQ(w.beginTyping(*rig.row("", "DATE")).value_or("?"), "2026-03-01", "from the pick");
    w.endTyping(true, "2026-03-01", "2026-03-01");
    CHECK(rig.picked("", "DATE")->source == TagSource::Mb && rig.picked("", "DATE")->applied, "which stays as it was");

    // A control that can't show the start text as it is.
    CHECK(w.model().pickTyped("02.wav", "TITLE", "\uFEFFMarked") == TagPickStatus::Ok, "a value with a mark");
    CHECK_EQ(w.beginTyping(*rig.row("02.wav", "TITLE")).value_or("?"), "\uFEFFMarked", "the start text has it");
    w.endTyping(true, "Marked", "Marked");
    CHECK(rig.picked("02.wav", "TITLE")->value == TagValue({"\uFEFFMarked"}) && rig.picks == 2, "the field's own change picks nothing");

    // A reply waits for the end of the typing.
    w.beginTyping(*title);
    rig.view->shown.clear();
    w.merge(reply("income"), TagReviewModel::MergeKind::Reread);
    CHECK_EQ(rig.view->count("table"), 0u, "the table stays while typing");
    w.endTyping(true, "", "Kept");
    CHECK_EQ(rig.view->count("table"), 1u, "and is shown after it, once");
    CHECK(rig.picked("01.wav", "TITLE")->value == TagValue({"Kept"}), "with the typed value");
    w.beginTyping(*rig.row("01.wav", "TITLE"));
    rig.view->shown.clear();
    w.modelChanged();
    w.endTyping(false, "", "");
    CHECK_EQ(rig.view->count("table"), 1u, "dropped typing: after it too");
    w.beginTyping(*rig.row("01.wav", "TITLE"));
    rig.view->shown.clear();
    w.endTyping(false, "", "");
    CHECK_EQ(rig.view->shown.size(), 1u, "without a reply only the row");

    // A button pressed while typing takes the typed value first.
    w.beginTyping(*rig.row("02.wav", "TITLE"));
    rig.view->typed = "By Apply";
    w.press(TagRequest::Apply);
    CHECK(rig.picked("02.wav", "TITLE")->value == TagValue({"By Apply"}) && rig.requests.size() == 1, "Apply");
    // Blocked meanwhile: the typed text is lost.
    w.beginTyping(*rig.row("02.wav", "TITLE"));
    w.block(kTagControlPicks, "Writing tags");
    w.endTyping(true, "By Apply", "Too late");
    CHECK(rig.picked("02.wav", "TITLE")->value == TagValue({"By Apply"}), "picks blocked while typing");
}

TEST(dismissedPrompts) {
    g_context = "dismissed prompts";
    Rig rig("income");
    TagWindow &w = *rig.window;
    CHECK(rig.type("01.wav", "TITLE", "Typed"), "a pick to lose");
    rig.view->answer = -1;
    for (const int dismissed : {1, -1, -1000}) {
        w.requestClose();
        CHECK(!w.mayClose() && rig.view->open.size() == 2, "both ways to close ask");
        for (const auto &done : std::exchange(rig.view->open, {})) done(dismissed);
        CHECK(!w.closed() && rig.view->closes == 0, "nothing chosen: it stays");
    }

    // The close box may close it, and quit comes before it has: one close is enough.
    Rig quit("income");
    CHECK(quit.window->mayClose(), "nothing to lose");
    quit.window->closeWithoutAsking();
    CHECK_EQ(quit.view->closes, 0, "it closes already");
}

TEST(aColumn) {
    g_context = "a column";
    Rig rig("income");
    TagWindow &w = *rig.window;
    const TagTableRowPtr title = rig.row("01.wav", "TITLE");
    std::optional<TagColumnChoice> c = w.columnChoice(*title, TagColumn::Mb);
    CHECK(c && c->title == "Use MusicBrainz for TITLE on all tracks" && c->enabled, "the menu item");
    w.chooseColumn(c->source, c->field);
    CHECK(rig.view->prompts.empty() && rig.picked("01.wav", "TITLE") && rig.picked("02.wav", "TITLE") &&
              !rig.picked("03.m4a", "TITLE") && rig.picks == 1,
          "all tracks matched: picked at once");
    c = w.columnChoice(*title, TagColumn::Discogs);
    w.chooseColumn(c->source, c->field);
    CHECK_EQ(rig.view->prompts.size(), 1u, "some matched: asks");
    const TagPrompt p = rig.view->prompts.at(0);
    CHECK_EQ(p.message, "Use Discogs for TITLE on all tracks?", "the question");
    CHECK_EQ(p.info,
             "Discogs matched only some tracks of this album. These tracks get no Discogs value and keep theirs:",
             "its text");
    CHECK(p.lines == std::vector<std::string>({"1.02  Second"}), "the tracks left out");
    CHECK(p.buttons == std::vector<std::string>({"Use Discogs", "Cancel"}), "the buttons");
    CHECK(rig.picked("01.wav", "TITLE")->source == TagSource::Mb, "Cancel");
    rig.view->answer = -1;
    w.chooseColumn(c->source, c->field);
    w.block(kTagControlPicks, "Writing tags");
    rig.view->open.at(0)(0);
    CHECK(rig.picked("01.wav", "TITLE")->source == TagSource::Mb, "picks blocked by the time of the answer");
    CHECK(!w.columnChoice(*title, TagColumn::Mb)->enabled, "the item is off");
    w.unblock(kTagControlPicks);
    rig.view->open.at(0)(0);
    CHECK(rig.picked("01.wav", "TITLE")->source == TagSource::Discogs &&
              rig.picked("02.wav", "TITLE")->source == TagSource::Mb,
          "the matched track is picked");
    CHECK(!w.columnChoice(*rig.row("", "ALBUM"), TagColumn::Mb) && !w.columnChoice(*title, TagColumn::Current) &&
              !w.columnChoice(*title, TagColumn::NewValue) && !w.columnChoice(*title, TagColumn::Canonical) &&
              !w.columnChoice(*w.rows()[1], TagColumn::Mb),
          "no item there");
}

TEST(buttons) {
    g_context = "buttons";
    Rig rig("income");
    TagWindow &w = *rig.window;
    for (TagRequest r : {TagRequest::AllBetter, TagRequest::Preview, TagRequest::Apply, TagRequest::Clear,
                         TagRequest::Finish, TagRequest::ReadAgain, TagRequest::Stop}) {
        w.press(r);
        CHECK(rig.requests.back() == r, "each asks the flow");
    }
    rig.requests.clear();
    w.block(kTagControlApply, "Writing tags");
    w.press(TagRequest::Apply);
    CHECK(rig.requests.empty(), "Apply not while it is off");
    w.unblock(kTagControlApply);
    w.chooseRelease(TagSource::Mb, "aaaaaaaa-0000-4000-8000-000000000001");
    CHECK(rig.switches.empty(), "the release that is shown");
    w.chooseRelease(TagSource::Mb, "bbbbbbbb-0000-4000-8000-000000000001");
    CHECK(rig.switches == std::vector<std::string>({"mb bbbbbbbb-0000-4000-8000-000000000001"}), "another one");
    w.chooseUndo("u-1");
    CHECK(rig.undos == std::vector<std::string>({"u-1"}), "an undo record");

    CHECK(!w.rememberArtist(), "off at first");
    w.pick(*rig.row("", "ALBUMARTIST"), TagColumn::Mb);
    w.setRemember(true);
    CHECK(w.rememberArtist() && w.footer().remember, "on with an artist picked");
    w.pick(*rig.row("", "ALBUMARTIST"), TagColumn::Current);
    w.pick(*rig.row("", "ALBUMARTIST"), TagColumn::Mb);
    CHECK(!w.rememberArtist() && !w.footer().remember, "off again once none was");
}

TEST(linesOfTheFlow) {
    g_context = "lines of the flow";
    Rig rig("income");
    TagWindow &w = *rig.window;
    CHECK(!w.progress().shown && !w.notice(), "none at first");
    rig.now = 112;
    w.showProgress("Reading the files…", {}, 100, true);
    CHECK(w.progress().shown && w.progress().stoppable, "shown, with Stop");
    CHECK_EQ(w.progress().text, "Reading the files… 0:12", "its text");
    rig.view->shown.clear();
    rig.now = 113;
    rig.executor->advance(std::chrono::seconds(3));
    CHECK_EQ(rig.view->count("progress"), 3u, "each second");
    CHECK_EQ(w.progress().text, "Reading the files… 0:13", "the time goes on");
    w.setProgressNote("Still waiting");
    w.showProgress("Writing tags…", "(a library write takes a few minutes)", 100, false);
    CHECK_EQ(w.progress().text, "Writing tags… 0:13 (a library write takes a few minutes)", "with its detail");
    CHECK(w.progress().note == "Still waiting" && !w.progress().stoppable, "the note stays");
    w.hideProgress();
    CHECK(!w.progress().shown && w.progress().note.empty(), "both gone");
    rig.view->shown.clear();
    rig.executor->advance(std::chrono::seconds(3));
    CHECK(rig.view->shown.empty(), "and nothing ticks");

    TagNotice n;
    n.text = "Placed meanwhile";
    n.buttonTitle = "Reopen the comparison";
    CHECK(!n.hasButton(), "a title alone is no button");
    n.buttonRequest = TagRequest::Reopen;
    CHECK(n.hasButton(), "with a request it is");
    w.showNotice(n);
    w.pressNoticeButton();
    CHECK(w.notice() && rig.requests == std::vector<TagRequest>({TagRequest::Reopen}), "its button asks the flow");
    w.showNotice(std::nullopt);
    w.pressNoticeButton();
    CHECK(!w.notice() && rig.requests.size() == 1, "gone");

    TagApplyReply dry;
    dry.ok = true;
    w.showPreview(dry);
    CHECK(rig.view->prompts.size() == 1 && rig.view->prompts[0].message == "Preview: nothing would change" &&
              rig.view->prompts[0].info.empty() && rig.view->prompts[0].buttons == std::vector<std::string>({"OK"}),
          "a preview without changes has no second line");
}

TEST(whatStays) {
    g_context = "what stays";
    Rig rig("income");
    TagWindow &w = *rig.window;
    CHECK(w.expanded("album") && w.expanded("track:01.wav") && !w.expanded("ids"), "as the reply says at first");
    CHECK_EQ(w.fitColumns(998).size(), 6u, "all columns fitted");
    CHECK(w.fitColumns(500).empty(), "the same columns: the user's widths stay");
    w.setExpanded("track:01.wav", false);
    w.setExpanded("ids", true);
    w.pick(*rig.row("", "ALBUMARTIST"), TagColumn::Mb);
    rig.key(Key::Right, rig.row("", "ALBUMARTIST"));
    CHECK(w.focusColumn() == TagColumn::Discogs, "on Discogs");
    w.merge(reply("income"), TagReviewModel::MergeKind::Reread);
    CHECK(!w.expanded("track:01.wav") && w.expanded("ids"), "groups as the user left them");
    CHECK(rig.picked("", "ALBUMARTIST") && w.focusColumn() == TagColumn::Discogs && w.fitColumns(998).empty(),
          "the picks, the focus and the widths");
    rig.key(Key::Left, rig.row("", "ALBUMARTIST"));
    w.merge(reply("library"), TagReviewModel::MergeKind::Reread);
    CHECK(w.focusColumn() == TagColumn::Current, "the focus leaves a column that is hidden");
    CHECK_EQ(w.fitColumns(998).size(), 4u, "other columns are fitted");
    CHECK(tagColumnWidths(w.columns(), 10).empty(), "not without room");
    const std::vector<double> least = tagColumnWidths(w.columns(), 100);
    CHECK(least == std::vector<double>({110, 90, 90, 100}), "never below the least");
}

TEST(closing) {
    g_context = "closing";
    {
        Rig rig("library");
        rig.window->requestClose();
        CHECK(rig.window->closed() && rig.view->prompts.empty() && rig.closes == 1, "nothing picked: no question");
        rig.window->requestClose();
        rig.window->closeWithoutAsking();
        rig.window->press(TagRequest::Stop);
        rig.window->chooseUndo("u-1");
        rig.window->bringToFront();
        CHECK(rig.closes == 1 && rig.view->closes == 1 && rig.requests.empty() && rig.undos.empty() && rig.view->fronts == 0,
              "closed once, and silent after it");
    }
    {
        Rig rig("income");
        TagWindow &w = *rig.window;
        w.requestClose();
        CHECK(w.closed() && rig.view->prompts.empty(), "stored picks only: no question");
    }
    {
        Rig rig("income");
        TagWindow &w = *rig.window;
        w.pick(*rig.row("", "ALBUMARTIST"), TagColumn::Mb);
        CHECK(!w.mayClose() && rig.view->prompts.size() == 1, "the close box asks");
        CHECK_EQ(rig.view->prompts[0].message, "Close without applying the picked changes?", "the question");
        CHECK_EQ(rig.view->prompts[0].info, "1 picked change is not stored or written. It is lost when the window closes.",
                 "one change");
        CHECK(rig.view->prompts[0].buttons == std::vector<std::string>({"Discard and close", "Cancel"}), "its buttons");
        w.setRunningWrite(TagRunningWrite::Other);
        w.pick(*rig.row("01.wav", "TITLE"), TagColumn::Mb);
        w.requestClose();
        CHECK_EQ(rig.view->prompts.at(1).message, "Close without applying all picked changes?", "during a write");
        CHECK_EQ(rig.view->prompts.at(1).info,
                 "2 picked changes are not part of the running tag write. They are lost when the window closes.", "more");
        w.setRunningWrite(TagRunningWrite::Apply);
        CHECK(w.mayClose() && w.mayClose(), "Apply writes them all: no question");
        w.windowClosed();
        CHECK(rig.closes == 1 && rig.view->closes == 0, "the native window closed by itself");
    }
    {
        Rig rig("income");
        TagWindow &w = *rig.window;
        w.beginTyping(*rig.row("01.wav", "TITLE"));
        rig.view->typed = "Typed";
        rig.view->answer = 0;
        w.requestClose();
        CHECK(rig.view->prompts.size() == 1 && w.closed(), "what is being typed counts; Discard closes");
    }
    {
        Rig rig("income");
        TagWindow &w = *rig.window;
        w.beginTyping(*rig.row("01.wav", "TITLE"));
        rig.view->typed = "Typed";
        w.closeWithoutAsking();
        CHECK(w.closed() && !rig.picked("01.wav", "TITLE") && rig.view->prompts.empty(), "quit drops it");
    }
    {
        // The flow drops its only reference while the window tells it that it closed.
        Rig rig("library");
        std::weak_ptr<TagWindow> weak = rig.window;
        rig.window->events.closed = [&] { rig.window.reset(); };
        TagWindow *w = rig.window.get();
        w->closeWithoutAsking();
        CHECK(!weak.expired(), "it lives until the native close is over");
        rig.executor->runMain();
        CHECK(weak.expired(), "and no longer");
    }
}
