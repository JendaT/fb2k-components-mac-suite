#include "playback_controls/ArrangementStore.h"
#include "common/Text.h"
#include "playback_controls/OldSettings.h"
#include <algorithm>

JL_COMPONENT_BEGIN(playback_controls)

namespace {
using Presence = SettingsStore::Presence;

const std::string kArrangements = "foo_jl_playback_controls.arrangement.";
const std::string kPanels = "foo_jl_playback_controls.panel.";
const std::string kImported = "foo_jl_playback_controls.imported.";
constexpr std::string_view kShell = "shell.", kInstance = "id.";

constexpr std::pair<HostSlot, const char*> kSlots[] = {
    {HostSlot::Bar, "bar"}, {HostSlot::Top, "top"}, {HostSlot::Pane, "pane"}, {HostSlot::Page, "page"},
    {HostSlot::Sidebar, "sidebar"}, {HostSlot::Inspector, "inspector"}, {HostSlot::Drawer, "drawer"}, {HostSlot::Other, "other"}};

bool inBar(HostSlot slot) { return slot == HostSlot::Bar || slot == HostSlot::Top; }

// Of an arrangement that can't be read. One from a newer version still says its name.
std::string nameIn(const std::string& text, const std::string& fallback) {
    const Result<Json> json = parseJson(text);
    const std::string name = json ? json.value().stringOr("name") : std::string();
    return name.empty() ? fallback : name;
}

Error error(ErrorKind kind, const char* message) { return {.kind = kind, .message = message}; }
Error noSuch() { return error(ErrorKind::NotFound, "no such arrangement"); }
Error notStored() { return error(ErrorKind::Failed, "it wasn't stored"); }
}

PanelKey PanelKey::of(const HostParameters& parameters) {
    const HostSlot slot = hostSlot(parameters);
    for (const auto& [s, name] : kSlots) {
        if (s == slot) return {std::string(kShell) + name};
    }
    const auto instance = parameters.find("instance_id");
    if (instance == parameters.end() || instance->second.empty()) return {"main"};
    return {std::string(kInstance) + instance->second};
}

HostSlot PanelKey::slot() const {
    if (!text.starts_with(kShell)) return HostSlot::Classic;
    for (const auto& [slot, name] : kSlots) {
        if (text.substr(kShell.size()) == name) return slot;
    }
    return HostSlot::Other;
}

std::optional<std::string> PanelKey::instance() const {
    if (!text.starts_with(kInstance)) return std::nullopt;
    return text.substr(kInstance.size());
}

std::string PanelKey::title() const {
    if (const auto id = instance()) return "Layout panel \"" + *id + "\"";
    switch (slot()) {
        case HostSlot::Classic: return "Layout panels";
        case HostSlot::Bar: return "JL Shell: player bar";
        case HostSlot::Top: return "JL Shell: top band";
        default: return "JL Shell: " + text.substr(kShell.size());
    }
}

ArrangementStore::ArrangementStore(std::shared_ptr<SettingsStore> store, std::function<std::string()> newId)
    : store_(std::move(store)), newId_(std::move(newId)) {}

std::vector<ArrangementInfo> ArrangementStore::list() const {
    std::vector<ArrangementInfo> own;
    for (const std::string& key : store_->keys(kArrangements)) {
        ArrangementInfo info{.id = key.substr(kArrangements.size())};
        const std::string text = store_->getString(key, "");
        const Result<Arrangement> a = readArrangement(text);
        info.readable = static_cast<bool>(a);
        info.name = a && !a.value().name.empty() ? a.value().name : nameIn(text, info.id);
        own.push_back(std::move(info));
    }
    std::stable_sort(own.begin(), own.end(), [](const ArrangementInfo& a, const ArrangementInfo& b) {
        return text::compareNumeric(a.name, b.name, text::FoldCase | text::FoldDiacritics) < 0;
    });
    std::vector<ArrangementInfo> all;
    for (const Arrangement& a : builtIns()) all.push_back({.id = a.id, .name = a.name, .builtIn = true});
    all.insert(all.end(), own.begin(), own.end());
    return all;
}

std::optional<Arrangement> ArrangementStore::find(const std::string& id) const {
    if (const Arrangement* a = builtIn(id)) return *a;
    Result<Arrangement> a = readArrangement(store_->getString(kArrangements + id, ""));
    if (!a) return std::nullopt;
    a.value().id = id;
    return std::move(a.value());
}

Arrangement ArrangementStore::forPanel(const PanelKey& panel) {
    const std::optional<Arrangement> chosen = find(choice(panel));
    return chosen ? *chosen : defaultFor(panel.slot());
}

std::string ArrangementStore::choice(const PanelKey& panel) {
    seen_.insert(panel);
    if (!failed_.contains(panel)) {
        switch (store_->presence(kPanels + panel.text)) {
            case Presence::Present: return store_->getString(kPanels + panel.text, "");
            case Presence::Absent:
                if (std::string id = import(panel); !id.empty()) return id;
                break;
            case Presence::Unreadable: break;
        }
        failed_.insert(panel);
    }
    return defaultFor(panel.slot()).id;
}

// The id of what the panel shows from now on, or nothing if that can't be found out or kept. What panels shared in the old
// versions they go on sharing, also if it was edited or deleted since: `imported` says so.
std::string ArrangementStore::import(const PanelKey& panel) {
    const HostSlot slot = panel.slot();
    const std::optional<std::string> instance = panel.instance();
    const std::string imported = kImported + (inBar(slot) ? "player-bar" : "classic");
    const std::string panelKey = kPanels + panel.text;
    if (!instance) {
        const Presence before = store_->presence(imported);
        if (before == Presence::Unreadable) return {};
        if (before == Presence::Present) {
            std::string id = store_->getString(imported, "");
            if (!builtIn(id)) {
                const Presence there = store_->presence(kArrangements + id);
                if (there == Presence::Unreadable) return {};
                if (there == Presence::Absent) id = defaultFor(slot).id;
            }
            return writeText(panelKey, id) ? id : std::string();
        }
    }

    const std::optional<OldSettings> old = readOldSettings(*store_, instance);
    if (!old) return {};
    Arrangement a = importedFrom(*old, slot);
    for (const Arrangement& b : builtIns()) {
        if (sameContent(a, b)) a.id = b.id;
    }
    const bool own = a.id.empty();
    if (own) {
        a.id = unusedId();
        a.name = freeName(instance ? "My Controls (" + *instance + ")" : inBar(slot) ? "My Player Bar" : "My Controls");
        if (a.id.empty() || !write(a)) return {};
    }
    const bool recorded = instance || writeText(imported, a.id);
    if (recorded && writeText(panelKey, a.id)) return a.id;
    // Not recorded, the next start would import once more and leave this one without a panel.
    if (own && (instance || !recorded)) store_->erase(kArrangements + a.id);
    return {};
}

Status ArrangementStore::choose(const PanelKey& panel, const std::string& id) {
    if (!builtIn(id) && (id.empty() || store_->presence(kArrangements + id) != Presence::Present)) return noSuch();
    if (!writeText(kPanels + panel.text, id)) return notStored();
    failed_.erase(panel);
    changed_.notify(id);
    return Status(std::monostate{});
}

Status ArrangementStore::save(const Arrangement& a) {
    if (a.id.empty() || builtIn(a.id)) return error(ErrorKind::Denied, "a built-in arrangement can't be changed");
    const Status done = write(a);
    if (done) changed_.notify(a.id);
    return done;
}

Result<std::string> ArrangementStore::duplicate(const std::string& id, const std::string& name) {
    std::optional<Arrangement> a = find(id);
    if (!a) return noSuch();
    a->id = unusedId();
    if (a->id.empty()) return notStored();
    a->name = freeName(name);
    if (const Status done = save(*a); !done) return done.error();
    return a->id;
}

Status ArrangementStore::rename(const std::string& id, const std::string& name) {
    const std::string trimmed(text::trim(name));
    if (trimmed.empty()) return error(ErrorKind::Malformed, "no name");
    std::optional<Arrangement> a = find(id);
    if (!a) return noSuch();
    for (const ArrangementInfo& other : list()) {
        if (other.id != id && text::equalFolded(other.name, trimmed, text::FoldCase)) return error(ErrorKind::Exists, "the name is taken");
    }
    a->name = trimmed;
    return save(*a);
}

Status ArrangementStore::remove(const std::string& id) {
    if (builtIn(id)) return error(ErrorKind::Denied, "a built-in arrangement can't be deleted");
    const std::string key = kArrangements + id;
    if (id.empty() || store_->presence(key) != Presence::Present) return noSuch();
    for (const std::string& panelKey : store_->keys(kPanels)) {
        if (store_->getString(panelKey, "") != id) continue;
        if (writeText(panelKey, defaultFor(PanelKey{panelKey.substr(kPanels.size())}.slot()).id)) continue;
        changed_.notify(id);                                   // those before it have changed
        return notStored();
    }
    store_->erase(key);
    const bool gone = store_->presence(key) == Presence::Absent;
    changed_.notify(id);                                       // the panels have changed in any case
    if (!gone) return error(ErrorKind::Failed, "it wasn't deleted");
    return Status(std::monostate{});
}

std::vector<PanelKey> ArrangementStore::panels() const {
    std::set<PanelKey> all = seen_;
    for (const std::string& key : store_->keys(kPanels)) all.insert({key.substr(kPanels.size())});
    return {all.begin(), all.end()};
}

std::string ArrangementStore::freeName(const std::string& name) const {
    const std::vector<ArrangementInfo> all = list();
    const auto taken = [&](const std::string& s) {
        return std::any_of(all.begin(), all.end(), [&](const ArrangementInfo& i) { return text::equalFolded(i.name, s, text::FoldCase); });
    };
    std::string candidate = name;
    for (int n = 2; taken(candidate); n++) candidate = name + " " + std::to_string(n);
    return candidate;
}

std::string ArrangementStore::unusedId() const {
    std::string id = newId_();
    return !builtIn(id) && store_->presence(kArrangements + id) == Presence::Absent ? id : std::string();
}

Status ArrangementStore::write(const Arrangement& a) {
    const std::string key = kArrangements + a.id, json = writeArrangement(a);
    if (const Result<Arrangement> back = readArrangement(json); !back) return back.error();   // too many items, for one
    const Presence before = store_->presence(key);
    if (before == Presence::Unreadable) return notStored();
    if (before == Presence::Present && !readArrangement(store_->getString(key, ""))) {
        return error(ErrorKind::Denied, "the stored one can't be read and is kept");
    }
    if (!writeText(key, json)) return notStored();
    return Status(std::monostate{});
}

bool ArrangementStore::writeText(const std::string& key, const std::string& text) {
    store_->setString(key, text);
    return store_->presence(key) == Presence::Present && store_->getString(key, "") == text;
}

JL_COMPONENT_END
