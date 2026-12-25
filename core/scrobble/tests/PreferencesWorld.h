//
//  PreferencesWorld.h
//  foo_jl_scrobble_mac
//
//  Runs fixtures/preferences_page.txt: how the preferences page is laid out, what
//  it shows, what its controls store and what it asks. The format is that of
//  scenarios.txt. Of the page's values only those that changed are written, and
//  of the stored settings, too.
//  The file was recorded once from the running code. It is never changed to
//  make a test pass.
//

#pragma once

#include "WorldCommands.h"

namespace prefsworld {

using namespace jl;
using namespace jl::scrobble;
using scenarios::Arguments;
using Values = std::map<std::string, std::string>;

inline std::string onOff(bool on) { return on ? "on" : "off"; }
inline std::string unlessEnabled(bool enabled) { return enabled ? "" : " (disabled)"; }
inline std::string shownColour(std::optional<std::uint32_t> argb) {      // none: the system's window background
    if (!argb) return "window";
    std::string digits;
    for (int shift = 28; shift >= 0; shift -= 4) digits += "0123456789ABCDEF"[*argb >> shift & 0xF];
    return digits;
}
inline std::string shownDate(double unixTime) { return "short date, short time " + std::to_string(std::llround(unixTime) - scenarios::kStart); }

struct Rig {
    std::vector<std::string> notes;
    void note(std::string line) { notes.push_back(std::move(line)); }

    fake::World w;
    std::unique_ptr<Scrobbler> made;
    ObserverList<std::string_view>::Token told;
    Values shown, stored;
    std::optional<Arguments> meanwhile;             // a command for while the page asks
    bool answersYes = false;

    virtual ~Rig() = default;
    void begin() {
        w.network->told = [this](const HttpRequest& r) {
            const std::string line = scenarios::shortRequest(r.method, url::cleanLikeNSURL(r.url).value_or(r.url), std::string(r.body.begin(), r.body.end()));
            note(std::to_string(w.network->sent.size()) + " " + line);
        };
        w.opened = [this](const std::string& url) { note("browser " + url); };
        made = w.scrobbler();
        told = made->settingChanged.add([this](std::string_view key) { note("widgets told of " + std::string(key)); });
    }
    virtual void settle() = 0;

    virtual void open() = 0;
    virtual void close() = 0;
    virtual bool isOpen() const = 0;
    virtual std::vector<std::string> layout() = 0;                  // from top to bottom
    virtual Values values() = 0;
    // The user
    virtual void toggle(const std::string& label) = 0;
    virtual void pick(const std::string& label, const std::string& title) = 0;
    virtual void pickColour(std::uint32_t argb) = 0;
    virtual void pressAccountButton() = 0;                          // even if it is disabled
    virtual void select(const std::vector<std::size_t>& rows) = 0;
    virtual void pressDelete() = 0;

    /// The page asks. True: the first button.
    bool asked(const std::string& title, const std::string& message, const std::vector<std::string>& buttons, bool warning);

    Values settingsNow() {
        Values all;
        for (const std::string& key : w.settings->keys("foo_scrobble.")) {
            const std::string words = w.settings->getString(key, "-");
            all[key] = words != "-" ? words : std::to_string(w.settings->getInt(key, -7));
        }
        return all;
    }
    void look() {
        const auto compare = [this](const Values& now, Values& before, const std::string& prefix) {
            for (const auto& [key, value] : now)
                if (!before.contains(key) || before[key] != value) note(prefix + key + (key.ends_with(":") ? " " : ": ") + value);
            before = now;
        };
        compare(settingsNow(), stored, "stored ");
        if (isOpen()) compare(values(), shown, "");
    }
};

inline void run(Rig& rig, const std::string& command, const Arguments& a) {
    if (fake::run(rig.w, *rig.made, [&](std::string line) { rig.note(std::move(line)); }, [&] { rig.settle(); }, command, a)) {}
    else if (command == "saved") {                                  // a play of the last run
        Track t = fake::track({a.at(0), a.at(1), 200, 0}, rig.w.clock->wall());
        if (a.at(2) != "-") t.album = a.at(2);
        t.timestamp = num::parseInt(a.at(3)).value();
        t.submissionId = a.at(0) + a.at(1);
        if (!rig.w.file->held) rig.w.file->held.emplace();
        rig.w.file->held->push_back(t);
    }
    else if (command == "open") rig.open();
    else if (command == "close") rig.close();
    else if (command == "layout") for (std::string& line : rig.layout()) rig.note(std::move(line));
    else if (command == "switch") rig.toggle(a.at(0));
    else if (command == "pick") rig.pick(a.at(0), a.at(1));
    else if (command == "colour") rig.pickColour(static_cast<std::uint32_t>(std::stoul(a.at(0), nullptr, 16)));
    else if (command == "account-button") rig.pressAccountButton();
    else if (command == "select") {
        std::vector<std::size_t> rows;
        for (const std::string_view one : text::split(a.at(0), " ")) if (!one.empty()) rows.push_back(static_cast<std::size_t>(num::parseInt(one).value()));
        rig.select(rows);
    }
    else if (command == "meanwhile") rig.meanwhile = a;
    else if (command == "delete") { rig.answersYes = a.at(0) == "yes"; rig.pressDelete(); }
    else rig.note("unknown command " + command);
    rig.settle();
    rig.look();
}

inline bool Rig::asked(const std::string& title, const std::string& message, const std::vector<std::string>& buttons, bool warning) {
    note(std::string(warning ? "warns: " : "asks: ") + title + " / " + message + " [" + joined(buttons, "] [") + "]");
    if (const auto command = std::exchange(meanwhile, std::nullopt)) run(*this, command->at(0), Arguments(command->begin() + 1, command->end()));
    return answersYes;
}

template <class MakeRig, class Run> void runAll(MakeRig makeRig, Run run) { scenarios::runFile("preferences_page.txt", makeRig, run); }

} // namespace prefsworld
