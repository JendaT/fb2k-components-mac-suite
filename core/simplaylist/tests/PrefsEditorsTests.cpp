//
//  PrefsEditorsTests.cpp
//  foo_simplaylist_mac
//
//  The preferences pages' pattern fields (PrefsEditors.h): when typing, leaving, switching, ticking and replacing a typo
//  store, tell and show, and that a save that waits outlives the page.
//

#include "TestHarness.h"

#include "common/tests/Fakes.h"
#include "simplaylist/ConfigDefaults.h"
#include "simplaylist/ConfigKeys.h"
#include "simplaylist/PrefsEditors.h"
#include "simplaylist/PrefsText.h"

#include <chrono>

using namespace jl;
using namespace jl::simplaylist;
using jl::simplaylist::simplaylist_config::getFullKey;
using namespace std::chrono_literals;
using enum PatternField;

namespace {

#define CHECK_TEXT(actual, expected, what) CHECK(std::string(actual) == std::string(expected), what)

const char *const kPresets =
    R"({"active_index":1,"presets":[)"
    R"({"name":"First","header":{"display":"text","pattern":"[%artist%]"},"subgroups":[{"display":"text","pattern":"Disc"}]},)"
    R"({"name":"Second","header":{"display":"text","pattern":"[%album%]"},"grouping_pattern":"%date%","grouping_pattern_enabled":true},)"
    R"({"name":"Third","header":{"display":"text","pattern":""}}]})";

struct PresetPage {
    std::unique_ptr<SettingsStore> settings = makeMemorySettings();
    presets::Store presets{configIOOver(*settings)};
    ManualExecutor executor;
    int saves = 0, failed = 0, texts = 0, states = 0, previews = 0;
    std::shared_ptr<PresetEditor> editor;

    explicit PresetPage(const char *json = kPresets) {
        if (json) settings->setString(getFullKey("group_presets"), json);
        editor = PresetEditor::make(presets, executor,
                                    {.preview = [this](std::string_view p) { previews++; return "<" + std::string(p) + ">"; },
                                     .saved = [this](bool ok) { saves++; failed += !ok; },
                                     .showTexts = [this] { texts++; },
                                     .showStates = [this] { states++; }});
        editor->load();
    }
    std::string json() { return settings->getString(getFullKey("group_presets"), ""); }
    presets::Preset stored(std::size_t i) { return presets::parse(json())[i]; }
    int newSaves() { return std::exchange(saves, 0); }
};

void loading() {
    g_context = "loading";
    PresetPage page;
    CHECK(page.editor->names() == (std::vector<std::string>{"First", "Second", "Third"}), "the presets");
    CHECK_EQ(page.editor->active(), std::size_t(1), "the active one");
    CHECK_TEXT(page.editor->text(Header), "[%album%]", "its header");
    CHECK_TEXT(page.editor->text(Group), "%date%", "its group pattern");
    CHECK(page.editor->ticked() && page.editor->boxEnabled() && page.editor->enabled(Group), "on");
    CHECK_TEXT(page.editor->line(Header).line, "Preview: <[%album%]>", "a preview");
    for (const PatternField field : kPatternFields) page.editor->editingEnded(field);
    page.editor->choose(1);
    page.editor->choose(7);
    page.executor.advance(2s);
    CHECK(page.saves == 0 && page.json() == kPresets, "looking around writes nothing");

    PresetPage defaults(nullptr);
    CHECK(!defaults.editor->names().empty() && defaults.saves == 0 && defaults.json().empty(), "the built-in ones, not written");
    PresetPage none(R"({"active_index":0,"presets":[]})");
    CHECK(none.editor->names() == defaults.editor->names() && none.saves == 0, "an empty list is as none");
}

void typing() {
    g_context = "typing";
    PresetPage page;
    page.previews = 0;
    page.editor->typed(Header, "[%artist%] a");
    page.executor.advance(300ms);
    page.editor->typed(Header, "[%artist%] ab");
    CHECK_TEXT(page.editor->line(Header).line, "Preview: <[%album%]>", "the preview is put off");
    page.executor.advance(399ms);
    CHECK(page.previews == 0 && page.saves == 0, "not yet");
    page.executor.advance(1ms);
    CHECK_EQ(page.previews, 1, "the preview first");
    CHECK_TEXT(page.editor->line(Header).line, "Preview: <[%artist%] ab>", "of the last text");
    page.executor.advance(99ms);
    CHECK_EQ(page.newSaves(), 0, "still not");
    page.executor.advance(1ms);
    CHECK_EQ(page.newSaves(), 1, "saved once");
    CHECK_TEXT(page.stored(1).headerPattern, "[%artist%] ab", "the last text");
    page.editor->editingEnded(Header);
    CHECK_EQ(page.newSaves(), 0, "leaving adds nothing");
    page.editor->typed(Subgroup, "Side");
    page.editor->editingEnded(Subgroup);
    CHECK_EQ(page.newSaves(), 1, "leaving saves at once");
    page.executor.advance(2s);
    CHECK_EQ(page.newSaves(), 0, "and calls the waiting save off");
    CHECK_TEXT(page.stored(1).subgroupPattern(), "Side", "stored");
    CHECK_TEXT(page.stored(0).subgroupPattern(), "Disc", "in this preset alone");

    page.editor->typed(Header, "");
    CHECK(!page.editor->boxEnabled() && !page.editor->enabled(Group) && page.editor->ticked(), "without a header no group pattern");
    CHECK_TEXT(page.editor->line(Group).line, "", "nor its line");
    page.editor->typed(Header, "%trackno%");
    CHECK(page.editor->line(Header).warning, "a typo shows at once");
}

void switching() {
    g_context = "switching";
    PresetPage page;
    page.editor->typed(Header, "typed");
    page.editor->choose(2);
    CHECK_EQ(page.newSaves(), 1, "saved with the switch");
    CHECK_TEXT(page.stored(1).headerPattern, "typed", "into the one it was typed for");
    CHECK_TEXT(page.stored(2).headerPattern, "", "not the new one");
    CHECK_EQ(presets::activeIndex(page.json()), 2, "which is active");
    CHECK(page.editor->text(Header).empty() && !page.editor->ticked() && !page.editor->boxEnabled(), "and shown");
    page.executor.advance(2s);
    CHECK_EQ(page.newSaves(), 0, "nothing comes after");
}

void ticking() {
    g_context = "the box";
    PresetPage page;
    page.editor->tick(false);
    CHECK_EQ(page.newSaves(), 1, "saved at once");
    CHECK(page.stored(1).groupingPattern == "%date%" && !page.stored(1).groupingPatternEnabled, "off, the pattern kept");
    CHECK(!page.editor->enabled(Group) && page.editor->line(Group) == PatternLine{}, "the field off");
    page.editor->tick(true);
    page.editor->typed(Group, "");
    CHECK(page.editor->ticked(), "a cleared one still on while typing");
    page.executor.advance(500ms);
    CHECK(!page.stored(1).groupingPatternEnabled && page.editor->ticked(), "stored as off");
    page.editor->editingEnded(Group);
    CHECK(!page.editor->ticked() && !page.editor->enabled(Group), "and shown so after leaving");
    page.newSaves();
    page.editor->tick(true);
    CHECK_TEXT(page.editor->text(Group), presets::kDefaultGroupingPattern, "ticked with none: the default one");
    CHECK_TEXT(page.stored(1).groupingPattern, presets::kDefaultGroupingPattern, "stored");

    // A click on the box ends the field's editing, with the box already off.
    page.editor->take(Group, "%genre%");
    page.editor->takeTick(false);
    page.editor->editingEnded(Group);
    CHECK(page.stored(1).groupingPattern == "%genre%" && !page.stored(1).groupingPatternEnabled, "never stored as on");
}

void replacing() {
    g_context = "a typo";
    PresetPage page;
    page.editor->typed(Subgroup, "%discno% %TrackNo%");
    CHECK_TEXT(page.editor->line(Subgroup).replaceTitle, "Replace with %tracknumber%", "the first of the table");
    page.editor->replaceTypo(Subgroup);
    CHECK_TEXT(page.editor->text(Subgroup), "%discno% %tracknumber%", "that one alone");
    CHECK_EQ(page.newSaves(), 1, "saved at once");
    page.editor->replaceTypo(Subgroup);
    CHECK_TEXT(page.stored(1).subgroupPattern(), "%discnumber% %tracknumber%", "then the next");
    page.newSaves();
    page.editor->replaceTypo(Subgroup);
    CHECK_EQ(page.newSaves(), 0, "none left");
    page.editor->typed(Group, "%trackno%");
    page.editor->tick(false);
    page.newSaves();
    page.editor->replaceTypo(Group);
    CHECK_EQ(page.newSaves(), 0, "not in a field that is off");
}

void closing() {
    g_context = "a closed page";
    PresetPage page;
    page.editor->typed(Header, "last");
    std::weak_ptr<PresetEditor> gone = page.editor;
    page.editor.reset();
    CHECK(!gone.expired(), "the save keeps it");
    page.executor.advance(500ms);
    CHECK_TEXT(page.stored(1).headerPattern, "last", "saved");
    CHECK(gone.expired(), "and then it goes");

    PresetPage left;
    left.editor->typed(Header, "last");
    PresetEditor *const raw = left.editor.get();
    left.editor.reset();
    raw->editingEnded(Header);
    CHECK_TEXT(left.stored(1).headerPattern, "last", "leaving saves with only the waiting save holding it");
}

// A page over a draft: Cancel destroys the store while a save waits.
void drafts() {
    for (const bool keep : {true, false}) {
        g_context = keep ? "a draft applied" : "a draft dropped";
        PresetPage page;
        page.previews = 0;
        page.editor->typed(Header, "last");
        keep ? page.editor->flush() : page.editor->discard();
        CHECK_EQ(page.newSaves(), keep ? 1 : 0, "saved now or not at all");
        CHECK_TEXT(page.stored(1).headerPattern, keep ? "last" : "[%album%]", "what's stored");
        for (const PatternField field : kPatternFields) page.editor->editingEnded(field);
        std::weak_ptr<PresetEditor> gone = page.editor;
        page.editor.reset();
        CHECK(gone.expired(), "nothing keeps the editor");
        page.executor.advance(2s);
        CHECK(page.newSaves() == 0 && page.previews == 0, "and nothing comes after");
    }
    g_context = "after a discard";
    PresetPage page;
    page.editor->typed(Header, "x");
    page.previews = 0;
    page.editor->discard();
    page.executor.advance(2s);
    CHECK_EQ(page.previews, 0, "no preview for what was dropped");
    page.editor->editingEnded(Header);
    page.editor->typed(Header, "%trackno%");
    page.editor->replaceTypo(Header);
    page.editor->tick(false);
    page.editor->choose(0);
    page.editor->flush();
    page.executor.advance(2s);
    CHECK(page.saves == 0 && page.json() == kPresets, "no way stores");
    page.editor->load();
    CHECK_TEXT(page.editor->text(Header), "[%album%]", "a load brings what's stored");
    page.editor->flush();
    CHECK_EQ(page.newSaves(), 0, "nothing typed, nothing to save");
    page.editor->typed(Header, "again");
    page.executor.advance(500ms);
    CHECK_TEXT(page.stored(1).headerPattern, "again", "and saves work again");

    g_context = "only the waiting save holds it";
    for (const bool keep : {true, false}) {
        PresetPage left;
        left.editor->typed(Header, "last");
        PresetEditor *const raw = left.editor.get();
        left.editor.reset();
        keep ? raw->flush() : raw->discard();
        CHECK_TEXT(left.stored(1).headerPattern, keep ? "last" : "[%album%]", "ends well");
    }

    g_context = "a damaged list";
    const char *const damaged = R"({"presets":[{"name":"First","header":{"pattern":"a"}},{"header":{}}]})";
    PresetPage odd(damaged);
    CHECK_EQ(odd.settings->keys("foo_simplaylist_mac.").size(), std::size_t(1), "a look adds no copy");
    odd.editor->typed(Header, "b");
    odd.editor->flush();
    CHECK_TEXT(odd.settings->getString(getFullKey("group_presets.corrupt"), ""), damaged, "the save does");
}

void failing() {
    g_context = "a store that fails";
    std::string log;
    simplaylist_config::ConfigIO io;
    io.read = [](const char *, std::string &) { return simplaylist_config::ConfigRead::Unreadable; };
    io.write = [](const char *, const std::string &) { return false; };
    io.readInt = [](const char *, std::int64_t fallback) { return fallback; };
    io.writeIntConfirmed = [](const char *, std::int64_t) { return false; };
    io.log = [&](const std::string &line) { log += line; };
    presets::Store presets(io);
    ManualExecutor executor;
    std::string told;
    const auto editor = PresetEditor::make(presets, executor, {.preview = [](std::string_view) { return std::string(); },
                                                               .saved = [&](bool ok) { told += ok ? 'y' : 'n'; },
                                                               .showTexts = [] {},
                                                               .showStates = [] {}});
    editor->load();
    editor->typed(Header, "x");
    editor->editingEnded(Header);
    CHECK_TEXT(told, "n", "says that nothing was saved");
}

void librarySort() {
    g_context = "the library sort pattern";
    const std::string fallback = simplaylist_config::kDefaultLibrarySelectionSortPattern;
    std::string stored;
    int stores = 0, sorts = 0;
    ManualExecutor executor;
    auto editor = LibrarySortEditor::make(executor, {.stored = [&] { return stored.empty() ? fallback : stored; },
                                                     .store = [&](const std::string &text) { stored = text; stores++; },
                                                     .sort = [&] { sorts++; },
                                                     .showText = [] {},
                                                     .showStates = [] {}});
    const auto done = [&] { return std::to_string(std::exchange(stores, 0)) + " " + std::to_string(std::exchange(sorts, 0)); };
    editor->load(true);
    editor->editingEnded();
    CHECK_TEXT(done(), "0 0", "looking around does nothing");
    CHECK_TEXT(editor->line().line, prefs_text::kLibrarySortNote, "its note");
    editor->typed("%title%");
    executor.advance(499ms);
    CHECK_TEXT(done(), "0 0", "not yet");
    executor.advance(1ms);
    CHECK_TEXT(done(), "1 0", "stored, not sorted while typing");
    editor->editingEnded();
    CHECK_TEXT(done(), "0 1", "sorted on leaving");
    editor->editingEnded();
    CHECK_TEXT(done(), "0 0", "once");
    editor->typed("");
    editor->editingEnded();
    CHECK_TEXT(done() + stored, "1 1", "emptied: the default again");
    editor->typed(fallback);
    editor->editingEnded();
    CHECK_TEXT(done(), "0 0", "the default typed out is the same");
    editor->typed("%trackno%");
    editor->enable(false);
    editor->replaceTypo();
    CHECK(editor->line().warning && editor->line().replaceTitle.empty() && editor->text() == "%trackno%", "no button while off");
    editor->enable(true);
    editor->replaceTypo();
    CHECK_TEXT(done() + stored, "1 1%tracknumber%", "replaced, stored and sorted");
    editor->typed("%artist%");
    editor.reset();
    executor.advance(500ms);
    CHECK_TEXT(done() + stored, "1 0%artist%", "a closed page still stores");

    for (const bool keep : {true, false}) {
        g_context = keep ? "the sort pattern applied" : "the sort pattern dropped";
        stored = "%title%";
        editor = LibrarySortEditor::make(executor, {.stored = [&] { return stored; },
                                                    .store = [&](const std::string &text) { stored = text; stores++; },
                                                    .sort = [&] { sorts++; },
                                                    .showText = [] {},
                                                    .showStates = [] {}});
        editor->load(true);
        CHECK(!editor->flush(), "nothing typed");
        editor->typed("%trackno%");
        if (keep) CHECK(editor->flush(), "stored now");
        else editor->discard();
        CHECK_TEXT(done() + stored, keep ? "1 0%trackno%" : "0 0%title%", "without sorting");
        editor->editingEnded();
        CHECK_TEXT(done(), keep ? "0 1" : "0 0", "the end of the editing sorts by a new one alone");
        if (!keep) {
            editor->typed("%discno%");
            editor->replaceTypo();
            executor.advance(2s);
            CHECK(!editor->flush(), "no way stores");
            CHECK_TEXT(done() + stored, "0 0%title%", "now or later");
            editor->load(true);
            editor->typed("%artist%");
            CHECK(editor->flush() && stored == "%artist%", "until a load");
            done();
        }
        const std::weak_ptr<LibrarySortEditor> gone = editor;
        editor.reset();
        CHECK(gone.expired(), "nothing keeps the editor");
        executor.advance(2s);
        CHECK_TEXT(done(), "0 0", "nothing comes after");
    }
}

}  // namespace

int main() {
    loading();
    typing();
    switching();
    ticking();
    replacing();
    closing();
    drafts();
    failing();
    librarySort();
    TEST_MAIN_END();
}
