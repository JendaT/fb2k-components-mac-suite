//
//  PreferencesWorld.h
//  foo_jl_scrobble_mac
//
//  Runs fixtures/preferences_page.txt: how the preferences page is laid out, what
//  it shows, what its controls store and what it asks. The format is that of
//  scenarios.txt. Of the page's values only those that changed are written, and
//  of the stored settings, too. A dialog's help button is pressed each time.
//  The file was recorded once from the running code. It is never changed to
//  make a test pass.
//

#pragma once

#include <deque>

#include "WorldCommands.h"
#include "scrobble/ServiceInfo.h"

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

/// A service's line. Its button is spoken with the service's name, and the status is the tooltip, too.
inline std::string shownService(bool checked, bool canCheck, const std::string& button, const std::string& status, bool picture) {
    return onOff(checked) + unlessEnabled(canCheck) + " [" + button + "] " + status + (picture ? ", picture" : "");
}
inline std::size_t numberOf(const std::string& service) {
    return static_cast<std::size_t>(std::ranges::find(kServices, service, [](const ServiceInfo& i) { return std::string(i.id); }) - std::begin(kServices));
}

/// One dialog, a question or one with fields
struct Dialog {
    struct Field { std::string label, placeholder, value; bool hidden = false; };
    std::string title, message;
    std::vector<std::string> buttons;
    bool warning = false;
    std::vector<Field> fields;
    std::string help;                               // the title of that button
};
struct Reply {
    std::size_t button = 0;
    std::vector<std::string> values;                // of the fields: as many as were given
};

struct Rig {
    std::vector<std::string> notes;
    void note(std::string line) { notes.push_back(std::move(line)); }

    fake::World w;
    std::unique_ptr<Scrobbler> made;
    ObserverList<std::string_view>::Token told;
    Values shown, stored;
    std::optional<Arguments> meanwhile;             // a command for while the page asks
    std::deque<Arguments> replies;                  // to the next dialogs: the button's title, then values

    virtual ~Rig() = default;
    /// False: it is none of those of WorldCommands.h
    virtual bool world(const std::string& command, const Arguments& a) {
        return fake::run(w, *made, [this](std::string line) { note(std::move(line)); }, [this] { settle(); }, command, a);
    }
    virtual void saved(const std::string& service, const Track& play) {         // of the last run
        auto& held = w.files.at(kServices[numberOf(service)].queueName())->held;
        if (!held) held.emplace();
        held->push_back(play);
    }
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
    virtual void pressService(std::size_t number) = 0;
    virtual void switchService(std::size_t number) = 0;
    virtual void select(const std::vector<std::size_t>& rows) = 0;
    virtual void pressDelete() = 0;

    /// The page asks. Without a reply it is cancelled.
    Reply asked(const Dialog& dialog);

    virtual Values settingsNow() {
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
    if (rig.world(command, a)) {}
    else if (command == "saved") {
        Track t = fake::track({a.at(0), a.at(1), 200, 0}, rig.w.clock->wall());
        if (a.at(2) != "-") t.album = a.at(2);
        t.timestamp = num::parseInt(a.at(3)).value();
        t.submissionId = a.at(0) + a.at(1);
        rig.saved(a.size() > 4 ? a[4] : "lastfm", t);
    }
    else if (command == "open") rig.open();
    else if (command == "close") rig.close();
    else if (command == "layout") for (std::string& line : rig.layout()) rig.note(std::move(line));
    else if (command == "switch") rig.toggle(a.at(0));
    else if (command == "pick") rig.pick(a.at(0), a.at(1));
    else if (command == "colour") rig.pickColour(static_cast<std::uint32_t>(std::stoul(a.at(0), nullptr, 16)));
    else if (command == "service-button") rig.pressService(numberOf(a.at(0)));
    else if (command == "service-switch") rig.switchService(numberOf(a.at(0)));
    else if (command == "reply") rig.replies.push_back(a);
    else if (command == "select") {
        std::vector<std::size_t> rows;
        for (const std::string_view one : text::split(a.at(0), " ")) if (!one.empty()) rows.push_back(static_cast<std::size_t>(num::parseInt(one).value()));
        rig.select(rows);
    }
    else if (command == "meanwhile") rig.meanwhile = a;
    else if (command == "delete") {
        if (a.at(0) == "yes") rig.replies.push_back({"Delete"});
        rig.pressDelete();
    }
    else rig.note("unknown command " + command);
    rig.settle();
    rig.look();
}

inline Reply Rig::asked(const Dialog& d) {
    note(std::string(d.warning ? "warns: " : "asks: ") + d.title + " / " + d.message + " [" + joined(d.buttons, "] [") + "]");
    for (const Dialog::Field& f : d.fields) note("  " + f.label + (f.hidden ? " (hidden)" : "") + ": " + f.value + (f.placeholder.empty() ? "" : " (" + f.placeholder + ")"));
    if (!d.help.empty()) note("  help " + d.help);
    if (const auto command = std::exchange(meanwhile, std::nullopt)) run(*this, command->at(0), Arguments(command->begin() + 1, command->end()));

    Arguments given{"Cancel"};
    if (!replies.empty()) {
        given = replies.front();
        replies.pop_front();
    }
    const auto button = std::ranges::find(d.buttons, given.front());
    if (button == d.buttons.end()) note("no button " + given.front());
    return {static_cast<std::size_t>(button - d.buttons.begin()), Arguments(given.begin() + 1, given.end())};
}

template <class MakeRig, class Run> void runAll(MakeRig makeRig, Run run) { scenarios::runFile("preferences_page.txt", makeRig, run); }

} // namespace prefsworld
