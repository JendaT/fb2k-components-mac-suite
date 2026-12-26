//
//  IntakeSetupSheetModelTests.cpp
//  foo_jl_intake
//
//  What a click or an edit in the setup sheet does: what the flow hears,
//  what the controls hold, and that a later render leaves them alone.
//

#include "intake/IntakeSetupSheetModel.h"
#include "intake/tests/SetupSheetCases.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;
using Texts = std::vector<std::string>;

namespace {

struct Events final : SetupSheetEvents {
    Texts heard;
    SetupSpec spec;
    std::function<void()> onSpec;
    void continuePressed() override { heard.push_back("continue"); }
    void back() override { heard.push_back("back"); }
    void closePressed() override { heard.push_back("close"); }
    void checkAgain() override { heard.push_back("check"); }
    void createPressed() override { heard.push_back("create"); }
    void buildPressed() override { heard.push_back("build"); }
    void setSpec(const SetupSpec &s) override {
        heard.push_back("spec");
        spec = s;
        if (onSpec) onSpec();
    }
    void setJournalPath(const std::string &p) override { heard.push_back("journal " + p); }
    void setRulesDir(const std::string &p) override { heard.push_back("rules " + p); }
};

struct Sheet {
    std::shared_ptr<Events> events = std::make_shared<Events>();
    SetupSheetModel s{events};
    int reloads = 0;
    explicit Sheet(const SetupModel &m) {
        s.onRows = [this] { reloads++; };
        CHECK(s.show(m), "the first page is built");
    }
    Texts heard() { return std::exchange(events->heard, {}); }
};

} // anonymous namespace

TEST(pages) {
    g_context = "pages";
    Sheet t(setup_cases::model(SetupPage::Library));
    SetupModel m = setup_cases::model(SetupPage::Library);
    CHECK(!t.s.show(m), "the same page again");
    m.mode = SetupMode::MapsOnly;
    CHECK(t.s.show(m), "another mode");
    m.page = SetupPage::Maps;
    CHECK(t.s.show(m), "another page");
}

TEST(typing) {
    g_context = "typing";
    SetupModel m = setup_cases::model(SetupPage::Library);
    Sheet t(m);
    CHECK(t.s.inputs().sameAsLibrary, "no hi-res library: the same");
    t.s.typed(SetupPart::LibraryField, "/new");
    CHECK(t.heard() == Texts{"spec"} && t.events->spec.library == "/new", "the whole spec");
    CHECK(t.events->spec.income == m.spec.income && t.events->spec.journalPath == m.spec.journalPath, "with the rest");
    t.s.show(m);
    CHECK_EQ(t.s.inputs().library, "/new", "a render leaves the field alone");
    t.s.typed(SetupPart::HiresField, "/hires");
    CHECK_EQ(t.events->spec.hiresLibrary, "", "not while it is the same");
    t.s.setSameAsLibrary(false);
    CHECK_EQ(t.events->spec.hiresLibrary, "/hires", "what the field holds counts again");
    t.s.setSameAsLibrary(true);
    CHECK_EQ(t.events->spec.hiresLibrary, "", "the same again");

    m.page = SetupPage::Journal;
    t.s.show(m);
    CHECK_EQ(t.s.inputs().library, m.spec.library, "a new page starts from the model");
    t.heard();
    t.s.typed(SetupPart::JournalField, "/j");
    m.page = SetupPage::Rules;
    t.s.show(m);
    t.s.typed(SetupPart::RulesField, "/r");
    t.s.typed(SetupPart::Summary, "x");
    CHECK(t.heard() == Texts({"journal /j", "rules /r"}), "their own events");
    CHECK_EQ(t.s.inputs().rulesDir, "/r", "kept");
}

// A folder chooser that returns after its page has gone.
TEST(lateEdits) {
    g_context = "late";
    using enum SetupPart;
    const auto after = [](SetupPage page, const std::function<void(SetupSheetModel &)> &edit) {
        SetupModel m = setup_cases::model(page == SetupPage::Journal ? SetupPage::Library : SetupPage::Journal);
        Sheet t(m);
        m.page = page;
        t.s.show(m);
        edit(t.s);
        const SetupInputs in = setupInputs(m), &now = t.s.inputs();
        CHECK(now.income == in.income && now.library == in.library && now.hiresLibrary == in.hiresLibrary &&
                  now.sameAsLibrary == in.sameAsLibrary && now.journalPath == in.journalPath && now.rulesDir == in.rulesDir,
              "the inputs stay");
        CHECK_EQ(t.reloads, 0, "no rows to read");
        return t.heard();
    };
    const auto type = [](SetupPart field) { return [field](SetupSheetModel &s) { s.typed(field, "/late"); }; };
    CHECK(after(SetupPage::Rules, type(JournalField)).empty(), "the journal, on Rules");
    CHECK(after(SetupPage::Maps, type(RulesField)).empty(), "the rules folder, on Maps");
    CHECK(after(SetupPage::Journal, type(LibraryField)).empty(), "the library, on Journal");
    CHECK(after(SetupPage::Journal, type(HiresField)).empty(), "the hi-res library, on Journal");
    CHECK(after(SetupPage::Library, [](SetupSheetModel &s) { s.addFolders({"/late"}); }).empty(), "folders, on Library");
    CHECK(after(SetupPage::Library, [](SetupSheetModel &s) { s.removeRows({0}); }).empty(), "removing, on Library");
    CHECK(after(SetupPage::Library, [](SetupSheetModel &s) { s.typedInRow(0, SetupCell::Name, "x"); }).empty(),
          "a cell, on Library");
    CHECK(after(SetupPage::Journal, [](SetupSheetModel &s) { s.setSameAsLibrary(false); }).empty(),
          "Same as library, on Journal");
}

TEST(rows) {
    g_context = "rows";
    for (const auto style : {kPosix, kWindows}) {
        SetupModel m = setup_cases::model(SetupPage::Income);
        m.style = style;
        Sheet t(m);
        const std::string folder = style == kWindows ? "\\\\nas\\music\\new" : "/Volumes/tunes/new";
        t.s.addFolders({});
        CHECK(t.heard().empty(), "nothing chosen");
        t.s.addFolders({folder, folder + "er"});
        CHECK(t.heard() == Texts{"spec"} && t.reloads == 1, "once for both");
        CHECK(t.events->spec.income.size() == 4 && (t.events->spec.income[2] == SetupIncome{"new", folder, "web"}),
              "named by the folder");
        t.s.typedInRow(3, SetupCell::Name, "n");
        t.s.typedInRow(3, SetupCell::Folder, "f");
        t.s.typedInRow(3, SetupCell::Type, "manual");
        CHECK((t.events->spec.income[3] == SetupIncome{"n", "f", "manual"}), "each cell");
        t.heard();
        t.s.typedInRow(4, SetupCell::Name, "x");
        CHECK(t.heard().empty(), "no such row");
        m.spec = t.events->spec;
        t.s.show(m);
        CHECK_EQ(t.reloads, 1, "the model has caught up: nothing to read again");
        t.s.selectRows(2);
        t.s.removeRows({0, 2});
        CHECK(t.events->spec.income.size() == 2 && t.events->spec.income[0].name == "shared" &&
                  t.events->spec.income[1].name == "n",
              "the others in their order");
        CHECK(t.reloads == 2 && t.s.inputs().selectedRows == 0, "and none selected");
        t.heard();
        t.s.removeRows({});
        CHECK(t.heard().empty(), "nothing selected");
        t.s.show(m);
        CHECK(t.reloads == 3 && t.s.inputs().income == m.spec.income, "rows that the model has otherwise");
    }
}

// The flow answers an edit with a render at once.
TEST(anAnswerInTheMiddle) {
    g_context = "at once";
    SetupModel m = setup_cases::model(SetupPage::Income);
    Sheet t(m);
    int order = 0;
    t.events->onSpec = [&] {
        CHECK_EQ(t.reloads, ++order, "the table first, then the flow");
        m.spec = t.events->spec;
        t.s.show(m);
    };
    t.s.addFolders({"/a"});
    t.s.removeRows({0});
    CHECK(t.reloads == 2 && t.s.shown().spec.income == t.s.inputs().income, "and no second time");
}

TEST(clicks) {
    g_context = "clicks";
    const auto click = [](SetupModel m, void (SetupSheetModel::*what)()) {
        Sheet t(m);
        (t.s.*what)();
        return t.heard();
    };
    using S = SetupSheetModel;
    SetupModel m = setup_cases::model(SetupPage::Library);
    CHECK(click(m, &S::leftPressed) == Texts{"close"}, "Cancel");
    CHECK(click(m, &S::backPressed) == Texts{"back"}, "Back");
    CHECK(click(m, &S::ownerClosed) == Texts{"close"}, "the owner's window closes");
    CHECK(click(m, &S::rightPressed) == Texts{"continue"}, "Continue");
    m.spec.library.clear();
    CHECK(click(m, &S::rightPressed).empty(), "not while it is off");
    m = setup_cases::model(SetupPage::Rules);
    CHECK(click(m, &S::checkAgainPressed) == Texts{"check"}, "Check Again");
    CHECK(click(m, &S::rightPressed).empty(), "Create before the check");
    setup_cases::answered(m, true);
    CHECK(click(m, &S::rightPressed) == Texts{"create"}, "Create");
    m.create.phase = CreatePhase::Running;
    CHECK(click(m, &S::rightPressed).empty(), "no button while it writes");
    CHECK(click(setup_cases::model(SetupPage::Maps), &S::rightPressed) == Texts{"build"}, "Build");
    CHECK(click(setup_cases::model(SetupPage::Done), &S::rightPressed) == Texts{"close"}, "Done");
}
