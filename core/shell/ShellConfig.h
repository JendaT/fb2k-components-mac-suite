//
//  ShellConfig.h
//  foo_jl_shell
//
//  The shell's settings and state in the component's store, under
//  "foo_jl_shell.". Key names and how values read back live in
//  ShellSettings.h; this class only moves them in and out of the store. A
//  store that can't be read gives the defaults, and a write it refuses is
//  dropped. The one instance for foobar2000's store is config()
//  (fb2k/ShellContext.h).
//

#pragma once

#include "common/Settings.h"
#include "shell/ShellSettings.h"

JL_COMPONENT_BEGIN(shell)

class ShellConfig {
public:
    static constexpr std::string_view kPrefix = "foo_jl_shell.";

    explicit ShellConfig(std::shared_ptr<SettingsStore> store) : store_(std::move(store)) {}

    /// Every settings key that is stored, as text (ints as decimal). A key
    /// that was never written is not in the map.
    std::map<std::string, std::string> loadStored() const;
    /// loadStored() read through parseSettings.
    ShellSettings loadSettings() const;

    /// Keys without the prefix. Saving tells nobody: a page that has written
    /// a setting calls postChanged(), shell state (widths, folds) stays quiet.
    void saveString(std::string_view key, const std::string& value);
    void saveBool(std::string_view key, bool value);
    void saveInt(std::string_view key, std::int64_t value);
    /// `fallback` when never written or unreadable.
    std::int64_t loadInt(std::string_view key, std::int64_t fallback) const;
    std::string loadString(std::string_view key, const std::string& fallback) const;

    /// A suite key that another component writes (ShellPages.h, S5), by its
    /// full name. Read only; the shell never writes one.
    std::int64_t loadSuiteInt(const std::string& fullKey, std::int64_t fallback) const { return store_->getInt(fullKey, fallback); }
    /// The same as text: "" when never written or unreadable.
    std::string loadSuiteString(const std::string& fullKey) const { return store_->getString(fullKey, {}); }

    /// Told on the main thread after a setting was written: open shells
    /// re-read the settings and apply what changed.
    SettingsChanged changed;
    void postChanged() { changed.notify({}); }
    /// Compact was chosen in Preferences while it is already the stored
    /// titlebar (nothing is written): a shell whose window's Compact yielded
    /// to foobar2000's toolbar asks for Compact again.
    ObserverList<> compactChosenAgain;

    SettingsStore& store() const { return *store_; }
    static std::string fullKey(std::string_view key) { return std::string(kPrefix).append(key); }

private:
    std::shared_ptr<SettingsStore> store_;
};

JL_COMPONENT_END
