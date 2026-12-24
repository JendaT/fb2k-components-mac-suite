#pragma once
#include "common/Observers.h"
JL_BEGIN
// Keys are the full stored keys, prefix included, exactly as today.
struct SettingsStore {
    virtual ~SettingsStore() = default;
    virtual std::int64_t getInt(const std::string& key, std::int64_t fallback) = 0;
    virtual double getFloat(const std::string& key, double fallback) = 0;
    virtual bool getBool(const std::string& key, bool fallback) = 0;
    virtual std::string getString(const std::string& key, const std::string& fallback) = 0;
    virtual Bytes getBlob(const std::string& key) = 0;
    virtual void setInt(const std::string& key, std::int64_t v) = 0;
    virtual void setFloat(const std::string& key, double v) = 0;
    virtual void setBool(const std::string& key, bool v) = 0;
    virtual void setString(const std::string& key, const std::string& v) = 0;
    virtual void setBlob(const std::string& key, ByteView v) = 0;
    virtual void erase(const std::string& key) = 0;
    virtual std::vector<std::string> keys(const std::string& prefix) = 0;
    virtual void transaction(const std::function<void()>& body) = 0;
    virtual void flush() = 0;
    enum class Presence { Present, Absent, Unreadable };           // Unreadable: do not write a default over it
    virtual Presence presence(const std::string& key) = 0;
};
struct SecretStore { virtual ~SecretStore() = default; virtual Result<std::string> load(const std::string& name) = 0; virtual Status save(const std::string& name, const std::string& secret) = 0; virtual Status erase(const std::string& name) = 0; };
std::unique_ptr<SettingsStore> makeMemorySettings();               // tests

// One per component. Told at once, on the main thread, after the writes; a page ignores its own changes by the sender.
struct SettingsChange { const void* sender = nullptr; std::vector<std::string> keys; };   // no keys: anything
using SettingsChanged = ObserverList<const SettingsChange&>;

// A preferences page as data. Labels, ranges and rules are in core, controls are native.
struct SettingRow {
    enum class Kind { Heading, Note, Toggle, Choice, Slider, Integer, Text, Colour, Folder, Button } kind = Kind::Heading;
    std::string id, label, help, unit;
    std::string key; double fallback = 0; std::string textFallback;   // empty key: nothing stored
    double low = 0, high = 1, step = 0; int decimals = 0;
    bool wholeSteps = false;                                       // how a slider rounds: to the nearest step, or cut (Vectorscope)
    std::vector<std::pair<std::int64_t, std::string>> choices;     // the number is what is stored, a tag or an index as today
    // Asked again after every change. Empty: visible, enabled, no note, low <= v <= high, fixed(v, decimals) and the unit.
    std::function<bool(SettingsStore&)> visible, enabled;
    std::function<std::string(SettingsStore&)> note;               // shown in place of the value while disabled
    std::function<bool(SettingsStore&, double)> accepts;
    std::function<std::string(double)> format;
    std::function<void(SettingsStore&, double)> write;             // if one control writes more than its key (crossovers, theme)
};
JL_END
