//
//  IntakePrefsModelTests.cpp
//  foo_jl_intake
//
//  What the preferences page does, without a page: the settings in its
//  controls and back, one notice for each round of writes, colours written
//  after the last change, not while a control is dragged; the disk asked on
//  the lane and old answers dropped; when doctor runs; the setup section's
//  buttons; Test CLI and Reload now; the setup sheet's settings, read again;
//  and answers after the page is gone. Paths in both systems' spelling.
//

#include "intake/IntakePrefsModel.h"
#include "common/tests/Fakes.h"
#include "intake/IntakeSettings.h"
#include "intake/tests/Suite.h"

#include <algorithm>
#include <map>
#include <set>

using namespace jl::intake;
using Texts = std::vector<std::string>;

namespace {

struct View final : PrefsView {
    std::map<PrefsPart, std::string> fields, prompts, shown;
    std::map<PrefsPart, bool> on;
    std::map<PrefsPart, std::size_t> marks;
    std::size_t level = 99;
    std::optional<IntakeRgba> wells[kTintSlotCount];
    bool off[kTintSlotCount] = {};
    RequirementsState requirements;
    RulesSection rules;
    std::vector<PrefsIncomeRow> income;
    bool testing = false;
    std::string unfinished;  // what the rules field gets when its edit ends
    std::string refusal;
    Texts &events;

    explicit View(Texts &e) : events(e) {}
    std::string typed(PrefsPart part) override { return fields[part]; }
    std::optional<IntakeRgba> tint(std::size_t slot) override { return wells[slot]; }
    void finishEditing() override {
        events.push_back("finish");
        if (!unfinished.empty()) fields[PrefsPart::RulesFolder] = std::exchange(unfinished, "");
    }
    void setTyped(PrefsPart part, const std::string &value) override { fields[part] = value; }
    void setPrompt(PrefsPart part, const std::string &prompt) override { prompts[part] = prompt; }
    void setOn(PrefsPart part, bool value) override { on[part] = value; }
    void setChoice(PrefsPart, std::size_t index) override { level = index; }
    void setTint(std::size_t slot, IntakeRgba colour) override { wells[slot] = colour; }
    void setTintOff(std::size_t slot, bool value) override { off[slot] = value; }
    void closeColourPicker(std::size_t slot) override { events.push_back("close " + std::to_string(slot)); }
    void setWords(PrefsPart part, const PrefsWords &words) override { shown[part] = words.all(); }
    void setMarks(PrefsPart part, const std::vector<PrefsMark> &all) override { marks[part] = all.size(); }
    void setRequirements(const RequirementsState &state) override { requirements = state; }
    void setRulesSection(const RulesSection &section) override { rules = section; }
    void setIncome(const std::vector<PrefsIncomeRow> &rows) override { income = rows; }
    void setTesting(bool value) override { testing = value; }
    bool openSetup(SetupMode mode, const SetupDefaults &defaults, std::string &why) override {
        events.push_back((mode == SetupMode::Full ? "open full " : "open maps ") + defaults.rulesDir);
        why = refusal;
        return refusal.empty();
    }
    void reveal(const std::string &path) override { events.push_back("reveal " + path); }
    void beep() override { events.push_back("beep"); }
};

IntakeRgba first(std::size_t slot) {
    return tintOf(IntakePalette(), kTintSlots[slot]);
}

constexpr const char *kLane = "com.foobar2000.intake.prefs-checks";

struct Player {
    jl::path::Style style;
    Texts events;
    std::unique_ptr<jl::SettingsStore> store = jl::makeMemorySettings();
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    LoaderStatus status;
    std::set<std::string> there;
    int diskAsked = 0;
    Texts environment;
    std::map<std::string, std::string> links;
    std::vector<std::function<void(bool, const std::string &)>> tests;
    std::vector<std::function<void(const LoaderStatus &)>> reloads;
    std::vector<std::function<void(const DoctorReply &)>> doctors;
    View view{events};
    std::unique_ptr<PrefsModel> model;

    explicit Player(jl::path::Style s = kPosix) : style(s) {
        status.state = LoaderState::Ready;
        status.cliInfo.cli = "0.6.0";
        status.cliInfo.hasCommands = true;
        status.cliInfo.commands = {"init", "doctor", "bootstrap"};
        status.cliInfo.hasFeatures = true;
        status.cliInfo.features = {kFeatureBootstrapSafe};
    }
    std::string in(const std::string &name) const { return style == kWindows ? "D:\\" + name : "/" + name; }
    void put(const char *key, const std::string &value) { store->setString(config::storedKey(key), value); }
    void put(const char *key, int value) { store->setInt(config::storedKey(key), value); }
    std::string got(const char *key) { return store->getString(config::storedKey(key), "(none)"); }
    std::int64_t number(const char *key) { return store->getInt(config::storedKey(key), -99); }
    void open() {
        PrefsHost h;
        h.settings = store.get();
        h.resetSetting = [this](const char *key) { store->erase(config::storedKey(key)); };
        h.settingsChanged = [this] { events.push_back("changed"); };
        h.executor = executor;
        const auto exists = [this](const std::string &p) { return diskAsked++, there.count(p) > 0; };
        const auto check = [exists](const std::string &p) { return exists(p) ? PathCheck::Ok : PathCheck::Missing; };
        h.disk = {{exists, exists}, check, check, check, exists,
                  [this] { return std::vector<MountEntry>{{in(""), "disk1", "local", true}}; },
                  [this](const std::string &path, std::string &target) {
                      if (links.count(path) == 0) return LinkCheck::NotLink;
                      target = links[path];
                      return LinkCheck::Link;
                  }};
        h.home = in("home");
        h.style = style;
        h.environment = [this] { return environment; };
        h.bundledCli = [this] { return BundledCli{in("bundled"), "0.6.0"}; };
        h.status = [this] { return status; };
        h.setupBusy = [] { return false; };
        h.setupBusyText = [] { return std::string(); };
        h.testCli = [this](auto done) { tests.push_back(done); };
        h.reload = [this](auto done) { reloads.push_back(done); };
        h.doctor = [this](auto done) { doctors.push_back(done); };
        model = std::make_unique<PrefsModel>(std::move(h), view);
        model->load();
    }
    void settled() { executor->runAll(); }
    // What happened since the last call.
    Texts happened() { return std::exchange(events, {}); }
};

void testSettings(jl::path::Style style) {
    g_context = style == kWindows ? "settings, Windows" : "settings";
    Player p(style);
    p.put(config::kCliPath, " " + p.in("cli") + "\n");
    p.put(config::kWatchFolders, p.in("w") + "\n");
    p.put(config::kUseBundledCli, 1);
    p.put(config::kConfirmGc, 0);
    p.put(config::kLogLevel, 9);
    p.put("tint_review", 0);
    p.open();
    CHECK_EQ(p.view.fields[PrefsPart::CliPath], p.in("cli"), "a path, trimmed");
    CHECK_EQ(p.view.fields[PrefsPart::WatchedFolders], p.in("w") + "\n", "a list, as typed");
    CHECK(p.view.on[PrefsPart::OwnCli], "the user's own CLI shows");
    CHECK(p.view.on[PrefsPart::UseBundled] && !p.view.on[PrefsPart::ConfirmGc] && p.view.on[PrefsPart::ConfirmReject] &&
              p.view.on[PrefsPart::AutoScan],
          "the switches");
    CHECK_EQ(p.view.level, std::size_t{2}, "the log level");
    CHECK(p.view.off[1] && !p.view.off[0], "no tint for one");
    CHECK(p.view.wells[1] == first(1), "which shows its default");
    p.settled();
    CHECK(p.happened().empty(), "reading writes nothing");
    p.model->save();
    p.settled();
    CHECK(p.happened().empty(), "nor does saving what was read");

    p.view.fields[PrefsPart::CliPath] = "  ";
    p.view.fields[PrefsPart::RulesFolder] = "\t" + p.in("rules") + " ";
    p.view.fields[PrefsPart::ShareLinks] = " x ";
    p.model->editingEnded(PrefsPart::RulesFolder);
    CHECK_EQ(p.view.fields[PrefsPart::RulesFolder], p.in("rules"), "the field left shows what is stored");
    CHECK_EQ(p.view.fields[PrefsPart::CliPath], std::string("  "), "the others stay");
    CHECK_EQ(p.got(config::kCliPath), std::string(), "cleared");
    CHECK_EQ(p.got(config::kRulesDir), p.in("rules"), "stored");
    CHECK_EQ(p.got(config::kShareLinks), std::string(" x "), "a list as typed");
    CHECK_EQ(p.got(config::kBunPath), std::string("(none)"), "no key for what didn't change");
    CHECK(p.happened() == Texts({"changed"}), "told once");

    p.view.fields[PrefsPart::WatchedFolders] = " y ";
    p.model->editingEnded(PrefsPart::WatchedFolders);
    CHECK_EQ(p.view.fields[PrefsPart::WatchedFolders], std::string(" y "), "a list is not trimmed");

    p.happened();
    p.model->switched(PrefsPart::ConfirmGc, true);
    p.model->switched(PrefsPart::AutoScan, false);
    p.model->picked(PrefsPart::LogLevel, 0);
    p.model->picked(PrefsPart::LogLevel, 3);
    p.model->switched(PrefsPart::LogLevel, true);
    CHECK(p.happened() == Texts({"changed", "changed", "changed"}), "at once, and only what there is");
    CHECK(p.number(config::kConfirmGc) == 1 && p.number(config::kAutoScan) == 0 && p.number(config::kLogLevel) == 0,
          "written");
    p.model->chosen(PrefsPart::BunPath, p.in("bun"));
    CHECK_EQ(p.got(config::kBunPath), p.in("bun"), "a file from the panel");
    CHECK_EQ(p.model->chooser(PrefsPart::RulesFolder).start, p.in("rules"), "a panel starts at what is typed");
}

void testNotUtf8() {
    g_context = "not UTF-8";
    Player p;
    p.put(config::kRulesDir, "/\xff");
    p.put(config::kBunPath, "\xEF\xBB\xBF/bun");
    p.open();
    CHECK_EQ(p.view.fields[PrefsPart::RulesFolder], std::string(), "shows as nothing");
    CHECK_EQ(p.view.fields[PrefsPart::BunPath], std::string("/bun"), "a byte order mark doesn't show");
    p.model->save();
    CHECK(p.happened().empty() && p.got(config::kRulesDir) == "/\xff", "and stays stored until it is changed");
}

void testDisk() {
    g_context = "disk";
    Player p;
    p.put(config::kCliPath, "/cli");
    p.open();
    CHECK_EQ(p.diskAsked, 0, "never on the main thread");
    CHECK(p.view.shown.count(PrefsPart::CliPath) == 0, "no answer yet");
    p.settled();
    CHECK_EQ(p.view.shown[PrefsPart::CliPath], std::string("Cannot run: not found."), "the answer");
    CHECK_EQ(p.view.prompts[PrefsPart::BunPath], std::string("Automatic: not found"), "bun");

    // An answer to an older question comes after the field has changed.
    p.there = {"/a", "/bundled"};
    p.view.fields[PrefsPart::CliPath] = "/a";
    p.model->save();
    p.executor->runLane(kLane);
    p.view.fields[PrefsPart::CliPath] = "/b";
    p.model->save();
    p.executor->runMain();
    CHECK_EQ(p.view.shown[PrefsPart::CliPath], std::string("Cannot run: not found."), "is dropped");
    p.settled();
    p.view.fields[PrefsPart::CliPath] = "/a";
    p.model->save();
    p.settled();
    CHECK_EQ(p.view.shown[PrefsPart::CliPath], std::string("An executable file."), "the last one shows");
    p.view.fields[PrefsPart::CliPath] = "";
    p.model->save();
    p.settled();
    p.model->switched(PrefsPart::UseBundled, true);
    p.settled();
    CHECK_EQ(p.view.shown[PrefsPart::UseBundled], std::string("Bundled CLI 0.6.0."), "the switch counts at once");

    p.view.fields[PrefsPart::ShareLinks] = "/one\ntwo";
    p.model->listEdited(PrefsPart::ShareLinks);
    p.executor->runLane(kLane);
    p.view.fields[PrefsPart::ShareLinks] = "/one";
    p.model->listEdited(PrefsPart::ShareLinks);
    p.executor->runMain();
    CHECK_EQ(p.view.marks[PrefsPart::ShareLinks], std::size_t{0}, "flags of lines that have gone are dropped");
    p.settled();
    CHECK_EQ(p.view.marks[PrefsPart::ShareLinks], std::size_t{1}, "and the new ones shown");
    p.view.fields[PrefsPart::WatchedFolders] = "x\ny";
    p.model->listEdited(PrefsPart::WatchedFolders);
    CHECK_EQ(p.view.marks[PrefsPart::WatchedFolders], std::size_t{2}, "the folders need no disk");
}

// Each function that takes a style gets the host's: these answers differ
// between the two.
void testStyle(jl::path::Style style) {
    const bool windows = style == kWindows;
    g_context = windows ? "style, Windows" : "style";
    Player p(style);
    p.environment = {"HOME=/h", "USERPROFILE=C:\\U"};
    p.there = {"/h/.bun/bin/bun", "C:\\U\\.bun\\bin\\bun.exe"};
    p.put(config::kCliPath, windows ? "D:\\t\\intake.exe" : "/t/a\\b");
    p.put(config::kWatchFolders, "/a\nD:\\a");
    p.put(config::kShareLinks, "/a\nD:\\a");
    p.open();
    p.settled();
    const auto shows = [&](PrefsPart part, const char *what) {
        return p.view.shown[part].find(what) != std::string::npos;
    };
    CHECK_EQ(p.view.prompts[PrefsPart::BunPath],
             std::string(windows ? "Automatic: C:\\U\\.bun\\bin\\bun.exe" : "Automatic: /h/.bun/bin/bun"), "bun found");
    CHECK(shows(PrefsPart::BunPath, windows ? "%USERPROFILE%" : "~/.bun/bin"), "where it was looked for");
    CHECK_EQ(p.model->chooser(PrefsPart::CliPath).start, std::string(windows ? "D:\\t" : "/t"), "beside the CLI");
    CHECK(shows(PrefsPart::WatchedFolders, windows ? "Line 1 (/a): not an abs" : "Line 2 (D:\\a): not an abs"),
          "the other system's folder");
    CHECK_EQ(p.view.marks[PrefsPart::WatchedFolders], std::size_t{1}, "and only that");
    CHECK(shows(PrefsPart::ShareLinks, windows ? "Line 1 (/a): not an abs" : "Line 2 (D:\\a): not an abs"),
          "its share link");
    CHECK(shows(PrefsPart::ShareLinks, windows ? "Line 2 (D:\\a): not a symlink" : "Line 1 (/a): not a symlink"),
          "this system's");
    CHECK(p.model->page().find(PrefsPart::AutoScan)->row.help.find(windows ? "this computer" : "this Mac") !=
              std::string::npos,
          "the page's texts");
}

void testLinksAgain() {
    g_context = "share links again";
    Player p;
    p.put(config::kShareLinks, "/l");
    p.open();
    p.model->willAppear();
    p.settled();
    const std::string before = p.view.shown[PrefsPart::ShareLinks];
    CHECK(before.ends_with("Line 1 (/l): not a symlink"), "a folder");
    p.model->didDisappear();
    p.links["/l"] = "/elsewhere";
    p.settled();
    CHECK_EQ(p.view.shown[PrefsPart::ShareLinks], before, "not while the page is hidden");
    p.model->willAppear();
    p.settled();
    CHECK(p.view.shown[PrefsPart::ShareLinks].find("/elsewhere") != std::string::npos, "a link when it shows again");
    CHECK_EQ(p.view.marks[PrefsPart::ShareLinks], std::size_t{0}, "without its mark");
}

void testLineEnds() {
    for (const auto style : {kPosix, kWindows}) {
        g_context = style == kWindows ? "line ends, Windows" : "line ends";
        Player p(style);
        const std::string stored = p.in("a") + "\n" + p.in("b") + "\r\n\r";
        const std::string control = p.in("a") + "\r\n" + p.in("b") + "\r\n\r\n";
        p.put(config::kWatchFolders, stored);
        p.open();
        p.happened();
        p.view.fields[PrefsPart::WatchedFolders] = control;
        p.model->save();
        if (style == kWindows) {
            CHECK(p.happened().empty() && p.got(config::kWatchFolders) == stored, "a control's own are no edit");
        } else {
            CHECK(p.happened() == Texts({"changed"}) && p.got(config::kWatchFolders) == control, "count as typed");
        }
        p.view.fields[PrefsPart::WatchedFolders] = control + "\r\n";
        p.model->save();
        CHECK(p.happened() == Texts({"changed"}) && p.got(config::kWatchFolders) == control + "\r\n", "another line is one");
    }
}

void testResetAll() {
    g_context = "reset";
    Player p;
    p.open();
    p.settled();
    p.happened();
    p.model->resetAll();
    CHECK(std::count(p.events.begin(), p.events.end(), "changed") == 0, "nothing stored, nothing changed");
    for (const char *key : {config::kCliPath, config::kBunPath, config::kRulesDir, config::kWatchFolders, config::kShareLinks}) {
        p.put(key, "/x");
    }
    for (const char *key : {config::kUseBundledCli, config::kConfirmGc, config::kConfirmReject, config::kLogLevel,
                            config::kAutoScan}) {
        p.put(key, 0);
    }
    for (const TintSlot slot : kTintSlots) p.put(tintKey(slot), 5);
    p.store->setInt("foo_jl_intake.other", 1);
    p.model->settingsWrittenBySetup();
    p.model->willAppear();
    p.view.wells[0] = 0x11111111;
    p.model->tintPicked(0);
    p.view.unfinished = "/typed";
    p.happened();
    p.model->resetAll();
    CHECK_EQ(p.events.front(), std::string("finish"), "the edit under way ends first");
    CHECK(std::count(p.events.begin(), p.events.end(), "changed") == 1 && p.events.back() == "changed", "told once, at the end");
    CHECK(p.store->keys("foo_jl_intake.") == Texts({"foo_jl_intake.other"}), "only the page's keys go");
    CHECK(p.view.fields[PrefsPart::RulesFolder].empty() && p.view.fields[PrefsPart::WatchedFolders].empty() &&
              !p.view.on[PrefsPart::OwnCli] && p.view.on[PrefsPart::ConfirmGc] && p.view.wells[0] == first(0),
          "the defaults show");
    p.happened();
    p.executor->advance(jl::Millis(1000));
    p.model->save();
    CHECK(p.happened().empty() && p.store->keys("foo_jl_intake.").size() == 1, "nothing is written afterwards");
}

void testTints() {
    g_context = "tints";
    Player p;
    p.put("tint_rejected", 0);
    p.open();
    p.settled();
    p.happened();
    const auto pick = [&](std::size_t slot, std::optional<IntakeRgba> colour) {
        p.view.wells[slot] = colour;
        p.model->tintPicked(slot);
    };
    pick(0, 0x11111111);
    p.executor->advance(jl::Millis(200));
    pick(0, 0x22222222);
    pick(4, 0x33333333);
    p.executor->advance(jl::Millis(249));
    CHECK(p.happened().empty(), "not while the colour changes");
    p.executor->advance(jl::Millis(1));
    CHECK(p.happened() == Texts({"changed"}), "then all at once");
    CHECK(p.number("tint_new") == 0x22222222 && p.number("tint_placed") == 0x33333333, "the last colours");

    p.executor->setTracking(true);
    pick(0, 0x44444444);
    p.executor->advance(jl::Millis(1000));
    CHECK(p.happened().empty(), "nor while the mouse is down");
    p.executor->setTracking(false);
    p.executor->advance(jl::Millis(0));
    CHECK(p.happened() == Texts({"changed"}), "but right after");

    pick(0, 0x55555555);
    p.model->save();
    CHECK(p.happened() == Texts({"changed"}) && p.number("tint_new") == 0x55555555, "or when the page goes away");
    p.executor->advance(jl::Millis(1000));
    CHECK(p.happened().empty(), "once");

    pick(0, std::nullopt);
    CHECK(p.view.wells[0] == IntakeRgba{0x55555555}, "a colour that can't be stored: the one before shows");
    pick(0, 0x66666666);
    pick(0, std::nullopt);
    CHECK(p.view.wells[0] == IntakeRgba{0x66666666}, "also one not written yet");
    pick(5, std::nullopt);
    CHECK(p.view.wells[5] == first(5), "for no tint the default");

    p.model->tintSwitchedOff(1, true);
    CHECK(p.happened() == Texts({"close 1", "changed"}) && p.view.off[1], "no tint, with what was waiting");
    CHECK(p.number("tint_review") == 0 && p.number("tint_new") == 0x66666666, "both written");
    p.model->tintSwitchedOff(1, false);
    CHECK(p.number("tint_review") == first(1) && !p.view.off[1], "its colour again");
    p.view.wells[1] = 0;
    p.model->tintSwitchedOff(1, false);
    CHECK(p.view.wells[1] == first(1), "black without opacity isn't one");
    pick(1, 0);
    p.happened();
    p.model->tintSwitchedOff(1, true);
    CHECK_EQ(p.number("tint_review"), 0, "the tick wins over a colour that was waiting");
    CHECK(p.happened() == Texts({"close 1", "changed"}), "which is not looked at any more");

    p.happened();
    pick(2, 0);
    p.executor->advance(jl::Millis(250));
    CHECK(p.view.off[2] && p.view.wells[2] == first(2), "nothing picked: shown as no tint");
    CHECK(p.happened() == Texts({"close 2", "changed"}), "and written");

    pick(3, 0x77777777);
    p.model->pressed(PrefsPart::ResetColours);
    CHECK(p.happened().back() == "changed", "reset");
    CHECK(p.number("tint_new") == -99 && p.number("tint_review") == -99, "without keys");
    CHECK(p.view.wells[3] == first(3) && !p.view.off[2], "the defaults show");
    p.executor->advance(jl::Millis(1000));
    CHECK(p.happened().empty(), "what was waiting is gone");
    p.model->pressed(PrefsPart::ResetColours);
    CHECK(p.happened().back() != "changed", "a second time changes nothing");
    p.model->tintPicked(kTintSlotCount);
    p.model->tintSwitchedOff(kTintSlotCount, true);
    CHECK(p.happened().empty(), "no such colour");
}

void testOlderCli() {
    g_context = "an older CLI";
    Player p;
    p.there = {"/bundled", "/cli"};
    p.put(config::kCliPath, "/cli");
    p.status.cliInfo.cli = "";
    p.status.cliSource = CliSource::Override;
    p.open();
    p.model->statusChanged();
    p.settled();
    CHECK_EQ(p.view.shown[PrefsPart::UseBundled], std::string("Bundled CLI 0.6.0. Not used: a CLI path is set below."), "not known yet");
    p.status.cliInfo.cli = "0.3.0";
    p.model->statusChanged();
    CHECK_EQ(p.view.shown[PrefsPart::UseBundled],
             std::string("Bundled CLI 0.6.0. Not used: a CLI path is set below, and that CLI is older (0.3.0)."), "said when it answers");
    p.status.cliSource = CliSource::Bundled;
    p.model->statusChanged();
    CHECK_EQ(p.view.shown[PrefsPart::UseBundled], std::string("Bundled CLI 0.6.0. Not used: a CLI path is set below."),
             "not of another CLI");
}

void testDoctor() {
    g_context = "doctor";
    Player p;
    p.put(config::kUseBundledCli, 1);
    p.open();
    CHECK_EQ(p.doctors.size(), std::size_t{1}, "runs when the page is made");
    CHECK(p.view.requirements == requirementsRunning(), "and shows so");
    p.model->willAppear();
    CHECK_EQ(p.doctors.size(), std::size_t{1}, "not again when it first shows");
    p.doctors[0]({{{"bun", DoctorState::Missing, "bun", "No bun."}}, "", ""});
    CHECK_EQ(p.view.requirements.details, std::string("No bun."), "what it found");
    p.model->statusChanged();
    CHECK_EQ(p.doctors.size(), std::size_t{1}, "the same CLI");
    p.status.cliInfo.cli = "0.7.0";
    p.model->statusChanged();
    CHECK_EQ(p.doctors.size(), std::size_t{2}, "another one");
    p.model->pressed(PrefsPart::Requirements);
    CHECK_EQ(p.doctors.size(), std::size_t{3}, "Check Again");
    p.doctors[1]({{}, "late", ""});
    CHECK(p.view.requirements == requirementsRunning(), "an old answer is dropped");
    p.doctors[2]({{}, "no answer", ""});
    CHECK(p.view.requirements == requirementsFailed("no answer"), "the last shows");
    p.model->didDisappear();
    p.model->willAppear();
    CHECK_EQ(p.doctors.size(), std::size_t{4}, "shown again");

    p.status.cliInfo = {};
    p.status.state = LoaderState::Loading;
    p.model->statusChanged();
    CHECK(p.view.requirements == requirementsRunning() && p.doctors.size() == 4, "a CLI that hasn't answered: wait");
    p.doctors[3]({{}, "late", ""});
    CHECK(p.view.requirements == requirementsRunning(), "the old CLI's answer is dropped");
    p.status.state = LoaderState::Failed;
    p.model->statusChanged();
    CHECK(p.view.requirements == requirementsNotRun(kDoctorNoCliText), "one that doesn't");
    p.put(config::kUseBundledCli, 0);
    p.model->statusChanged();
    CHECK_EQ(p.doctors.size(), std::size_t{5}, "without a CLI the host says why not");
    p.doctors[4]({{}, "", "why not"});
    CHECK(p.view.requirements == requirementsNotRun("why not"), "and that shows");
}

void testRulesButton(jl::path::Style style) {
    g_context = style == kWindows ? "rules button, Windows" : "rules button";
    Player p(style);
    p.there = {p.in("bundled")};
    p.open();
    p.settled();
    p.happened();
    CHECK_EQ(p.view.rules.words, std::string("Intake is not set up."), "not set up");
    const std::string folder =
        style == kWindows ? "D:\\home\\.config\\intake\\rules" : "/home/.config/intake/rules";
    p.model->pressed(PrefsPart::RulesSetup);
    CHECK(p.happened() == Texts({"finish", "open full " + folder}), "Set Up, after the edit under way");
    p.view.refusal = "busy";
    p.model->pressed(PrefsPart::RulesSetup);
    CHECK_EQ(p.happened().back(), std::string("beep"), "refused");
    p.view.unfinished = p.in("r");
    p.model->pressed(PrefsPart::RulesSetup);
    CHECK(p.happened() == Texts({"finish", "changed"}), "a new folder: saved, and nothing opens");
    CHECK(p.view.rules.button.empty(), "until the folder has been looked at");
    p.there.insert(p.in(style == kWindows ? "r\\income.yaml" : "r/income.yaml"));
    p.model->statusChanged();
    p.settled();
    CHECK_EQ(p.view.rules.words, "Rules found in " + p.in("r") + ".", "rules found");
    p.model->pressed(PrefsPart::RulesSetup);
    CHECK(p.happened().empty(), "no button, nothing to press");
    p.put(config::kRulesDir, p.in("other"));
    p.model->statusChanged();
    CHECK_EQ(p.view.rules.words, std::string("Intake is not set up."), "what was found counts for its folder alone");
    p.put(config::kRulesDir, p.in("r"));

    p.model->switched(PrefsPart::UseBundled, true);
    p.settled();
    CHECK_EQ(p.view.rules.button, std::string("Build Maps…"), "no maps yet");
    p.happened();
    p.view.refusal.clear();
    p.model->pressed(PrefsPart::RulesSetup);
    CHECK(p.happened() == Texts({"finish", "open maps "}), "Build Maps");

    CliError e;
    e.code = "E_NO_RULES";
    e.hasPath = true;
    e.path = p.in("r");
    e.noRules = NoRulesMembers{true, {"income.yaml"}};
    p.status.rulesError = e;
    p.model->statusChanged();
    CHECK_EQ(p.view.rules.button, std::string(style == kWindows ? "Show in Explorer" : "Show in Finder"), "the file");
    p.model->pressed(PrefsPart::RulesSetup);
    CHECK(p.happened() == Texts({"reveal " + p.in(style == kWindows ? "r\\income.yaml" : "r/income.yaml")}), "shown");
}

void testCliButtons() {
    g_context = "Test CLI, Reload now";
    Player p;
    p.open();
    p.settled();
    p.happened();
    p.view.unfinished = "/r";
    p.model->pressed(PrefsPart::TestCli);
    CHECK(p.happened() == Texts({"finish", "changed"}) && p.got(config::kRulesDir) == "/r", "what is typed counts");
    CHECK(p.view.testing && p.view.shown[PrefsPart::Result] == "Running intake version…", "running");
    p.tests[0](true, "CLI 0.6.0");
    CHECK(!p.view.testing && p.view.shown[PrefsPart::Result] == "Test CLI: CLI 0.6.0", "its line");
    p.model->pressed(PrefsPart::Reload);
    p.model->pressed(PrefsPart::Reload);
    p.status.roots = 5;
    p.reloads[0](p.status);
    CHECK_EQ(p.view.shown[PrefsPart::Result], std::string("Reloading…"), "an earlier click doesn't report");
    p.reloads[1](p.status);
    CHECK_EQ(p.view.shown[PrefsPart::Result], std::string("Reload finished."), "the last does");
    CHECK_EQ(p.view.shown[PrefsPart::Releases], std::string("5"), "with the new status");
    p.model->pressed(PrefsPart::Reload);
    LoaderStatus stopped;
    stopped.state = LoaderState::Stopped;
    p.reloads[2](stopped);
    CHECK_EQ(p.view.shown[PrefsPart::Result], std::string("Not running."), "when foobar2000 quits");
}

void testSetupSettings() {
    g_context = "the setup sheet's settings";
    Player p;
    p.open();
    p.put(config::kRulesDir, "/one");
    p.model->settingsWrittenBySetup();
    CHECK_EQ(p.view.fields[PrefsPart::RulesFolder], std::string(), "hidden: not yet");
    p.model->willAppear();
    CHECK_EQ(p.view.fields[PrefsPart::RulesFolder], std::string("/one"), "when it shows");
    p.view.fields[PrefsPart::RulesFolder] = "/typed";
    p.model->didDisappear();
    p.model->willAppear();
    CHECK_EQ(p.view.fields[PrefsPart::RulesFolder], std::string("/typed"), "once");
    p.put(config::kRulesDir, "/two");
    p.model->settingsWrittenBySetup();
    CHECK_EQ(p.view.fields[PrefsPart::RulesFolder], std::string("/two"), "shown: at once");
    p.model->save();
    CHECK_EQ(p.got(config::kRulesDir), std::string("/two"), "and no older text overwrites them");
}

void testGone() {
    g_context = "gone";
    Player p;
    p.open();
    p.view.wells[0] = 0x11111111;
    p.model->tintPicked(0);
    p.model->pressed(PrefsPart::TestCli);
    p.model->pressed(PrefsPart::Reload);
    p.view.wells[1] = 0x22222222;
    p.model->tintPicked(1);
    p.happened();
    p.view.shown.clear();
    p.model.reset();
    p.settled();
    p.executor->advance(jl::Millis(1000));
    for (const auto &done : p.tests) done(true, "late");
    for (const auto &done : p.reloads) done(p.status);
    for (const auto &done : p.doctors) done({});
    CHECK(p.happened().empty() && p.view.shown.empty(), "nobody is told");
}

TEST(suite) {
    for (const auto style : {kPosix, kWindows}) {
        testSettings(style);
        testRulesButton(style);
        testStyle(style);
    }
    testNotUtf8();
    testDisk();
    testLinksAgain();
    testLineEnds();
    testResetAll();
    testTints();
    testOlderCli();
    testDoctor();
    testCliButtons();
    testSetupSettings();
    testGone();
}

}  // namespace
