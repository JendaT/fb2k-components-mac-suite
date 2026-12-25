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

class CoreRig final : public Rig {
public:
    CoreRig() {
        begin();
        w.questions->answer = [this](const Prompt& p) {
            CHECK_EQ(p.buttons.at(static_cast<std::size_t>(p.cancel)), "Cancel");
            return static_cast<int>(asked({p.title, p.message, p.buttons, p.warning, {}, ""}).button);
        };
    }
    ~CoreRig() override { model.reset(); told.reset(); }

    std::unique_ptr<PreferencesModel> model;
    std::vector<std::size_t> selected;
    // As a page has them that draws only what it is told of
    std::vector<PreferencesModel::Service> services;
    std::vector<std::vector<std::string>> cells;

    void settle() override { w.executor->advance(Millis(0)); w.executor->runAll(); }
    void open() override {
        PreferencesModel::Host host;
        host.servicesChanged = [this] {
            services.clear();
            for (std::size_t i = 0; i < std::size(kServices); ++i) services.push_back(model->service(i));
        };
        host.queueChanged = [this] {
            selected = model->reloadPlays(selected);
            showQueue();
        };
        host.askConnect = [this](const ConnectForm& form, std::function<void(const ConnectAnswer&)> answered) {
            w.executor->postMain([this, form, answered = std::move(answered)] { answer(form, answered); });
        };
        model = std::make_unique<PreferencesModel>(*made, std::make_shared<Dates>(), w.questions, host);
        changedColour = false;
        selected.clear();
        host.servicesChanged();
        showQueue();
    }
    void close() override { model.reset(); }
    bool isOpen() const override { return model != nullptr; }

    std::vector<std::string> layout() override {
        const PreferencesPage& page = model->page();
        const auto whole = [](double v) { return std::to_string(std::llround(v)); };
        const auto at = [&](Point p) { return whole(p.x) + "," + whole(p.y) + " "; };
        std::vector<std::string> out{"page " + whole(page.size.w) + "x" + whole(page.size.h) + ", all of it " + whole(page.height), at(page.titleAt) + "title " + page.title};
        for (const auto& [row, corner] : page.rows) {
            std::string line = row.label;
            using Kind = SettingRow::Kind;
            if (row.kind == Kind::Heading) line = "heading " + line;
            else if (row.kind == Kind::Toggle) line = "switch " + line;
            else if (row.kind == Kind::Button) line = "button " + line;
            else if (row.kind == Kind::Colour) line += " [colour] " + row.help;
            else if (row.kind == Kind::Choice) {
                std::vector<std::string> titles;
                for (const auto& [number, title] : row.choices) titles.push_back(title);
                line += " [" + joined(titles, ", ") + "]";
            }
            else if (row.id.starts_with(kServiceRow)) {
                const double button = page.checkboxWidth + page.serviceSpacing;
                line = "service " + line + ", parts 0+" + whole(page.checkboxWidth) + " " + whole(button) + "+" + whole(page.buttonWidth) + " " +
                       whole(button + page.buttonWidth + page.serviceSpacing);
            }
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
        for (std::size_t i = 0; i < services.size(); ++i) {
            const PreferencesModel::Service& one = services[i];
            now[kServices[i].name] = shownService(one.checked, one.canCheck, one.button, one.status, one.picture != nullptr);
            CHECK_EQ(one.spokenButton, one.button + " " + kServices[i].name);
        }
        now["delete button"] = onOff(!selected.empty());
        std::vector<std::string> rows, chosen;
        for (const auto& row : cells) rows.push_back(joined(row, " / "));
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
    void pressService(std::size_t number) override { model->pressServiceButton(number); }
    void switchService(std::size_t number) override { model->switchService(number, !services[number].checked); }
    void select(const std::vector<std::size_t>& rows) override { selected = rows; }
    void pressDelete() override { model->deletePlays(selected); }

private:
    void showQueue() {
        cells.clear();
        for (std::size_t row = 0; row < model->plays().size(); ++row) {
            cells.emplace_back();
            for (const QueueColumn& c : model->page().columns) cells.back().push_back(model->cell(row, c.what));
        }
    }
    void answer(const ConnectForm& form, const std::function<void(const ConnectAnswer&)>& answered) {
        CHECK_EQ(form.helpTitle.empty(), form.helpUrl.empty());
        if (!form.helpUrl.empty()) w.opened(form.helpUrl);
        Dialog shown{form.title, form.message, form.buttons, true, {}, form.helpTitle};      // the Mac makes no difference between the first try and an error
        for (const ConnectForm::Field& f : form.fields) shown.fields.push_back({f.label, f.placeholder, f.value, f.hidden});
        const Reply reply = asked(shown);
        ConnectAnswer given{static_cast<int>(reply.button), {}};
        for (std::size_t i = 0; i < form.fields.size(); ++i) given.values.push_back(i < reply.values.size() ? reply.values[i] : form.fields[i].value);
        answered(given);
    }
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

// The page is closed while it asks. The plays go all the same.
TEST(an_answer_that_comes_too_late) {
    CoreRig rig;
    rig.w.settings->setInt("foo_scrobble.service_lastfm_connection", 1);
    rig.made->accounts.start();
    rig.made->accounts.submit(fake::track({"Vela Norn", "One", 200, 100}, rig.w.clock->wall()));
    rig.settle();
    rig.open();
    CHECK_EQ(rig.model->plays().size(), 1);
    rig.w.questions->answer = [&](const Prompt&) { rig.close(); return 0; };
    rig.select({0});
    rig.pressDelete();
    rig.settle();
    CHECK(!rig.isOpen());
    CHECK_EQ(rig.made->accounts.lastFm().queue.pendingCount(), 0);
}

// A dialog that is answered after the page has gone still connects
TEST(connected_after_the_page_has_gone) {
    CoreRig rig;
    rig.made->accounts.start();
    rig.settle();
    rig.open();
    rig.replies.push_back({"Connect", "tok"});
    rig.pressService(numberOf("listenbrainz"));
    rig.close();
    rig.settle();
    CHECK_EQ(rig.w.network->sent.size(), 1);
    CHECK(rig.w.network->finish(0, FakeHttp::text(200, R"({"code":200,"valid":true,"user_name":"quietfox"})")));
    rig.settle();
    CHECK(fake::named(*rig.made, "listenbrainz").isConnected());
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
