//
//  ShellPrefs.h
//  foo_jl_shell
//
//  Preferences > Display > JL Shell as data: its rows with their texts and
//  choices, and what each change stores. The page builds a control per row
//  and, after a change it passes on, reads the rows again. Opening the page
//  writes nothing. Main thread.
//

#pragma once

#include "shell/ShellConfig.h"
#include "shell/ShellLook.h"

JL_COMPONENT_BEGIN(shell)

struct PrefsRow {
    /// Heading, Choice, Toggle or Slider. A row's id is its key, with ".0" and so on
    /// for the drawers' tabs and ".<element>" for the visualisations. The
    /// number of a choice is its value's place in the list or enum; -1 is a
    /// drawer tab's None.
    SettingRow setting;
    bool radios = false;            // a choice as radio buttons, else a pop-up
    std::vector<bool> offered;      // of a choice: whether each can be picked. One that can't still shows if it is stored
    std::string spokenName;         // for accessibility, where the label doesn't do
    /// Below the row; "" for hidden.
    std::string help;
    /// Every text `help` may be here, for reserving the room of the longest,
    /// so that no change moves the rows below; at most `helpLines` lines.
    std::vector<std::string> helps;
    int helpLines = 0;
};

class ShellPrefs {
public:
    struct SystemFacts {
        bool reduceTransparency = false, increaseContrast = false, liquidGlass = false;
    };
    class Platform {
    public:
        virtual ~Platform() = default;
        virtual SystemFacts facts() = 0;
        virtual bool installed(const std::string& element) = 0;           // elementResolves
        virtual std::string displayName(const std::string& element) = 0;  // elementDisplayName
    };

    static constexpr std::string_view kTitle = "JL Shell";

    ShellPrefs(ShellConfig& config, Platform& platform) : config_(config), platform_(platform) { load(); }
    ShellPrefs(const ShellPrefs&) = delete;
    ShellPrefs& operator=(const ShellPrefs&) = delete;

    /// Reads the settings, what is installed and the system again: when the
    /// page appears.
    void load();

    /// In page order, always the same rows. They answer for this object and
    /// for the moment of the call.
    std::vector<PrefsRow> rows();

    /// The row's control was set to `value`: stores it, tells
    /// ShellConfig::changed. False, with nothing written, for a value the row
    /// doesn't have or doesn't offer; the one it shows is always accepted.
    bool change(const PrefsRow& row, double value);
    double shown(const PrefsRow& row) const { return settingValue(row.setting, config_.store()); }
    bool enabled(const PrefsRow& row) const { return !row.setting.enabled || row.setting.enabled(config_.store()); }

private:
    using Change = std::function<void(int)>;
    PrefsRow choiceRow(const char* key, std::string label, int value, bool enabled, Change change);
    PrefsRow toggleRow(std::string id, std::string title, bool on, bool enabled, Change change);
    PrefsRow elementRow(const char* key, std::string label, const std::vector<ElementChoice>& choices, std::string ShellSettings::*field);
    PrefsRow drawerRow(std::size_t row, std::size_t position);

    void storeText(const char* key, const std::string& value);  // and tells
    void storeFlag(const char* key, bool value);
    void pickElement(const char* key, const std::vector<ElementChoice>& choices, std::string ShellSettings::*field, int index);
    void pickDrawerTab(std::size_t row, std::size_t position, int index);
    void pickTitlebar(Titlebar titlebar);
    std::string named(const std::string& title, const std::string& element) const;

    ShellConfig& config_;
    Platform& platform_;
    ShellSettings shown_;
    std::array<DrawerRow, 2> drawers_;  // sidebar, inspector: as last loaded, for a swap within a row
    std::map<std::string, bool> installed_;
    std::string sidebarTitle_, inspectorTitle_;
    bool inspectorInstalled_ = false;
    LookNote styleNote_ = LookNote::None, glassNote_ = LookNote::None;
    bool liquidGlass_ = false, glassEnabled_ = false;
    void updateGlass();
};

JL_COMPONENT_END
