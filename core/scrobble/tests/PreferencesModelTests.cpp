//
//  PreferencesModelTests.cpp
//  foo_jl_scrobble_mac
//
//  fixtures/preferences_page.txt with the core alone, and what that file has no
//  words for
//

#include "PreferencesWorld.h"
#include "scrobble/PreferencesModel.h"
#include "scrobble/WidgetColour.h"

using namespace prefsworld;

namespace {

struct Dates final : LocalCalendar {
    CivilTime local(WallTime t) const override { return utcCivil(t); }
    WallTime startOfDay(Date d) const override { return fromUtc({d}); }
    std::string displayDate(WallTime t) const override { return shownDate(unixSeconds(t)); }
};

/// Not at once, as the platform's
struct Questions final : Prompts {
    std::function<bool(const Prompt&)> answer;
    std::shared_ptr<Executor> executor;
    void ask(Prompt p, std::function<void(int)> onMain) override {
        executor->postMain([this, p = std::move(p), onMain = std::move(onMain)] { onMain(answer(p) ? 0 : p.cancel); });
    }
};

class CoreRig final : public Rig {
public:
    CoreRig() {
        begin();
        questions->executor = w.executor;
        questions->answer = [this](const Prompt& p) {
            CHECK_EQ(p.buttons.at(static_cast<std::size_t>(p.cancel)), "Cancel");
            return asked(p.title, p.message, p.buttons, p.warning);
        };
    }
    ~CoreRig() override { model.reset(); told.reset(); }

    std::shared_ptr<Questions> questions = std::make_shared<Questions>();
    std::unique_ptr<PreferencesModel> model;
    std::vector<std::size_t> selected;
    // As a page has them that draws only what it is told of
    PreferencesModel::Account account;
    SharedBytes picture;
    std::string queueLine, sessionLine;
    std::vector<Track> plays;

    void settle() override { w.executor->runAll(); }
    void open() override {
        PreferencesModel::Host host;
        host.accountChanged = [this] { account = model->account(), picture = model->picture(); };
        host.linesChanged = [this] { queueLine = model->queueLine(), sessionLine = model->sessionLine(); };
        host.queueChanged = [this] { plays = model->plays(), selected.clear(); };
        model = std::make_unique<PreferencesModel>(*made, std::make_shared<Dates>(), questions, host);
        changedColour = false;
        host.accountChanged();
        host.linesChanged();
        host.queueChanged();
    }
    void close() override { model.reset(); }
    bool isOpen() const override { return model != nullptr; }

    std::vector<std::string> layout() override {
        const PreferencesPage& page = model->page();
        const auto whole = [](double v) { return std::to_string(std::llround(v)); };
        const auto at = [&](Point p) { return whole(p.x) + "," + whole(p.y) + " "; };
        std::vector<std::string> out{"page " + whole(page.size.w) + "x" + whole(page.size.h), at(page.titleAt) + "title " + page.title};
        for (const auto& [row, corner] : page.rows) {
            std::string line = row.label;
            using Kind = SettingRow::Kind;
            if (row.kind == Kind::Heading) line = "heading " + line;
            else if (row.kind == Kind::Toggle) line = "switch " + line;
            else if (row.kind == Kind::Button) line = "button " + (row.id == kAccountButtonRow ? account.button : line);
            else if (row.kind == Kind::Colour) line += " [colour] " + row.help;
            else if (row.kind == Kind::Choice) {
                std::vector<std::string> titles;
                for (const auto& [number, title] : row.choices) titles.push_back(title);
                line += " [" + joined(titles, ", ") + "]";
            }
            else if (row.id == kAccountRow) line = "account";
            else if (row.id == kQueueLineRow) line = "line " + queueLine;
            else if (row.id == kSessionLineRow) line = "line " + sessionLine;
            else if (row.id == kFooterRow) line = "hint " + line;
            else if (row.id == kQueueListRow) {
                line = whole(page.size.w - corner.x - page.right) + "x" + whole(page.queueHeight) + " table";
                // AppKit has already fitted the last one into a table that has no width yet
                for (const QueueColumn& c : page.columns)
                    line += std::string(", ") + c.title + " " + whole(&c == &page.columns.back() ? c.minWidth : c.width) + " or " + whole(c.minWidth);
            }
            out.push_back(at(corner) + line);
        }
        return out;
    }

    Values values() override {
        Values now;
        for (const auto& [row, corner] : model->page().rows) {
            if (row.key.empty()) continue;
            const double v = model->value(row.key);
            std::string& shown = now[row.label];
            if (row.kind == SettingRow::Kind::Choice) shown = std::ranges::find(row.choices, static_cast<std::int64_t>(v), [](const auto& c) { return c.first; })->second;
            else if (row.kind == SettingRow::Kind::Toggle) shown = onOff(v != 0);
            else shown = shownColour(changedColour || pickedBackground(static_cast<std::uint32_t>(v)) ? std::optional(static_cast<std::uint32_t>(v)) : std::nullopt);
            shown += unlessEnabled(model->isEnabled(row.key));
        }
        now["account"] = account.name;
        now["account status"] = account.status;
        now["account button"] = account.button + unlessEnabled(account.buttonEnabled);
        now["spinner"] = onOff(account.busy);
        now["picture"] = onOff(picture != nullptr);
        now["queue line"] = queueLine;
        now["session line"] = sessionLine;
        now["delete button"] = onOff(!selected.empty());
        std::vector<std::string> rows, chosen;
        for (std::size_t row = 0; row < plays.size(); ++row) {
            std::vector<std::string> cells;
            for (const QueueColumn& c : model->page().columns) cells.push_back(model->cell(row, c.what));
            rows.push_back(joined(cells, " / "));
        }
        for (const std::size_t row : selected) chosen.push_back(std::to_string(row));
        now["tracks"] = joined(rows, "; ");
        now["selected"] = joined(chosen, " ");
        return now;
    }

    void toggle(const std::string& label) override {
        const SettingRow& row = labelled(label);
        model->change(row.key, model->value(row.key) == 0);
    }
    void pick(const std::string& label, const std::string& title) override {
        const SettingRow& row = labelled(label);
        model->change(row.key, static_cast<double>(std::ranges::find(row.choices, title, [](const auto& c) { return c.second; })->first));
    }
    void pickColour(std::uint32_t argb) override {
        changedColour = true;
        model->change(Settings::kBackgroundColor.key, argb);
    }
    void pressAccountButton() override { model->pressAccountButton(); }
    void select(const std::vector<std::size_t>& rows) override { selected = rows; }
    void pressDelete() override { model->deletePlays(selected); }

private:
    bool changedColour = false;                     // the control keeps what was picked, seen or not
    const SettingRow& labelled(const std::string& label) const {
        return std::ranges::find(model->page().rows, label, [](const PlacedRow& p) { return p.row.label; })->row;
    }
};

} // namespace

TEST(scenarios) {
    prefsworld::runAll([] { return std::make_unique<CoreRig>(); }, run);
}

TEST(date_column) { CHECK_EQ(preferencesPage().columns.back().width, 110.0); }

// For a page that is drawn from the rows alone: their fallbacks are what a new profile shows
TEST(rows_put_back) {
    const std::unique_ptr<SettingsStore> untouched = makeMemorySettings(), store = makeMemorySettings();
    int settings = 0;
    for (const auto& [row, corner] : preferencesPage().rows) {
        if (row.key.empty()) continue;
        ++settings;
        const double fresh = storedSetting(row, *untouched);
        const double other = row.kind == SettingRow::Kind::Choice ? static_cast<double>((fresh == row.choices.back().first ? row.choices.front() : row.choices.back()).first)
                                                                  : fresh == 0 ? 1 : 0;
        CHECK(changeSetting(row, *store, other));
        CHECK_EQ(storedSetting(row, *store), other);
        CHECK(changeSetting(row, *store, row.fallback));
        CHECK_EQ(storedSetting(row, *store), fresh);
    }
    CHECK_EQ(settings, 9);
    const ScrobbleSettings now{std::shared_ptr<SettingsStore>(makeMemorySettings())};
    CHECK_EQ(store->getInt(Settings::kCacheDuration.key, -1), now.get(Settings::kCacheDuration));
    CHECK_EQ(store->getString(Settings::kDisplayStyle.key, "-"), now.get(Settings::kDisplayStyle));
}

TEST(rows_that_can_be_used) {
    CoreRig rig;
    rig.open();
    for (const bool glass : {false, true, false}) {
        rig.model->change(Settings::kGlassBackground.key, glass);
        for (const auto& [row, corner] : rig.model->page().rows) {
            const bool usable = !row.enabled || row.enabled(rig.made->settings.store());
            CHECK_EQ(usable, !(glass && row.key == Settings::kBackgroundColor.key));
            if (!row.key.empty()) CHECK_EQ(rig.model->isEnabled(row.key), usable);
        }
    }
    // Changed elsewhere: the page goes by what it shows
    rig.w.settings->setBool(Settings::kGlassBackground.key, true);
    CHECK(rig.model->isEnabled(Settings::kBackgroundColor.key));
}

TEST(settings_stored_by_another_page) {
    CoreRig rig;
    for (const auto& [row, corner] : preferencesPage().rows) if (!row.key.empty()) rig.made->settingStored(row.key);
    CHECK(rig.notes == (std::vector<std::string>{"widgets told of foo_scrobble.widget_display_style", "widgets told of foo_scrobble.streak_display_enabled",
                                                 "widgets told of foo_scrobble.widget_glass_bg", "widgets told of foo_scrobble.widget_bg_color"}));
}

// The page is closed while it asks
TEST(an_answer_that_comes_too_late) {
    CoreRig rig;
    rig.made->submitter.start();
    rig.made->submitter.submit(fake::track({"Vela Norn", "One", 200, 100}, rig.w.clock->wall()));
    rig.settle();
    rig.open();
    rig.questions->answer = [&](const Prompt&) { rig.close(); return true; };
    rig.select({0});
    rig.pressDelete();
    rig.settle();
    CHECK(!rig.isOpen());
    CHECK_EQ(rig.made->queue.pendingCount(), 1);
}

TEST(rows_that_are_not_there) {
    CoreRig rig;
    rig.open();
    rig.model->deletePlays({3});
    rig.settle();
    CHECK(rig.notes.empty());
    CHECK_EQ(rig.model->cell(0, QueueColumn::What::Artist), "");
    rig.model->change("foo_scrobble.widget_view_mode", 1);
    rig.model->change(Settings::kCacheDuration.key, 77);                // isn't on offer
    CHECK(rig.settingsNow().empty());
    CHECK_EQ(rig.model->value(Settings::kCacheDuration.key), 300.0);
}

TEST(closed_before_the_news) {
    CoreRig rig;
    rig.open();
    rig.made->auth.start(nullptr);
    rig.close();
    rig.settle();
    CHECK(!rig.isOpen());
}
