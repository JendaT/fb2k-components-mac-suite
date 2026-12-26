#pragma once
#include "common/Settings.h"
#include "playback_controls/BuiltIns.h"
#include <set>

JL_COMPONENT_BEGIN(playback_controls)

// What tells panels apart: "shell.<slot>" in JL Shell, else "id.<instance_id>" from the layout, else "main", which all
// other panels share.
struct PanelKey {
    std::string text;
    static PanelKey of(const HostParameters& parameters);
    HostSlot slot() const;
    std::optional<std::string> instance() const;
    std::string title() const;                                 // for the preferences
    auto operator<=>(const PanelKey&) const = default;
};
struct ArrangementInfo {
    std::string id, name;
    bool builtIn = false;
    bool readable = true;                                      // false: it is kept, but can't be shown or changed
};

// The named arrangements and which panel uses which. A panel without a choice gets one from the settings of the old
// versions, once. Main thread.
class ArrangementStore {
public:
    ArrangementStore(std::shared_ptr<SettingsStore> store, std::function<std::string()> newId);

    std::vector<ArrangementInfo> list() const;                 // the built-in ones first, then by name
    std::optional<Arrangement> find(const std::string& id) const;   // nothing if there is none that can be read
    Arrangement forPanel(const PanelKey& panel);               // the slot's default if the chosen one can't be shown
    std::string choice(const PanelKey& panel);                 // as stored, also if that one is gone or can't be read
    bool shown(const PanelKey& panel) const { return seen_.contains(panel); }   // since the start, by forPanel
    Status choose(const PanelKey& panel, const std::string& id);
    // Adds one or replaces the one with that id. Never a built-in, and never one that can't be read. Success means that it
    // was read back.
    Status save(const Arrangement& a);
    Result<std::string> duplicate(const std::string& id, const std::string& name);   // the new id. "Name 2" if taken
    Status rename(const std::string& id, const std::string& name);   // Exists if another one has the name
    Status remove(const std::string& id);                      // its panels go back to their defaults, for good
    std::string freeName(const std::string& name) const;       // with a number if it is taken
    std::vector<PanelKey> panels() const;                      // with a stored choice, or shown since the start
    // Told the id that was changed, removed or chosen. A panel asks forPanel() again at each: the choice may be its own.
    ObserverList<const std::string&>& changed() { return changed_; }

private:
    std::string import(const PanelKey& panel);
    std::string unusedId() const;                              // empty: none
    Status write(const Arrangement& a);
    bool writeText(const std::string& key, const std::string& text);   // true if it is stored then

    std::shared_ptr<SettingsStore> store_;
    std::function<std::string()> newId_;
    ObserverList<const std::string&> changed_;
    std::set<PanelKey> seen_;
    std::set<PanelKey> failed_;                                // the import couldn't read or write: the default until the next start
};

JL_COMPONENT_END
