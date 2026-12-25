#pragma once
#include "common/Observers.h"
JL_BEGIN
// Keys are the full stored keys, prefix included, exactly as today. Any thread. A key holds a value of one type: read as another
// type it gives the fallback, and so does a store that can't be read. Bools are stored as the integers 0 and 1.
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
    virtual std::vector<std::string> keys(const std::string& prefix) = 0;   // sorted. The prefix needs a "." in it: foobar2000 lists by what is before one
    virtual void transaction(const std::function<void()>& body) = 0;   // all writes inside are saved, or none
    virtual void flush() = 0;                                      // waits until all is on disk
    enum class Presence { Present, Absent, Unreadable };           // Unreadable: do not write a default over it
    virtual Presence presence(const std::string& key) = 0;
    // Called on the writing thread, during the write, for each one that is lost. Only one at a time, set before the store is
    // shared. A store that can't fail or can't tell never calls it.
    using FailedWrite = std::function<void(const std::string& key, std::string_view why)>;
    virtual void onFailedWrite(FailedWrite) {}
};
struct SecretStore {                                               // Keychain; on Windows files that only this user on this computer can decrypt
    virtual ~SecretStore() = default;
    virtual Result<std::string> load(const std::string& name) = 0;   // NotFound: there is none. Any other error, a locked keychain for one, says nothing about that
    virtual Status save(const std::string& name, const std::string& secret) = 0;   // if it fails, the old one is still there. An empty one is none: the Keychain wouldn't replace the old one with it
    virtual Status erase(const std::string& name) = 0;             // success too if there was none
};
std::unique_ptr<SettingsStore> makeMemorySettings();               // tests

// One per component. Told at once, on the main thread, after the writes; a page ignores its own changes by the sender.
struct SettingsChange { const void* sender = nullptr; std::vector<std::string> keys; };   // no keys: anything
using SettingsChanged = ObserverList<const SettingsChange&>;

// A preferences page as data. Labels, ranges and rules are in core, controls are native.
struct SettingRow {
    enum class Kind { Heading, Note, Toggle, Choice, Slider, Integer, Text, Colour, Folder, Button } kind = Kind::Heading;
    std::string id, label, help, unit;
    std::string key; double fallback = 0; std::string textFallback;   // empty key: nothing stored
    double low = 0, high = 1, step = 0; int decimals = 0;         // step 0 is 1. With decimals the key holds a float, without them an integer
    bool wholeSteps = false;                                       // how a slider rounds: to the nearest step, or cut down to a whole one (Vectorscope)
    int column = 0;                                                // of a heading: where its section goes on a page with two columns
    bool sameLine = false;                                         // beside the row before it: light and dark colours, the two crossovers
    std::vector<std::pair<std::int64_t, std::string>> choices;     // the number is what is stored, a tag or an index as today
    // Asked again after every change. Empty: visible, enabled, no note, low <= v <= high, fixed(v, decimals) and the unit.
    std::function<bool(SettingsStore&)> visible, enabled;          // a hidden heading hides its section
    std::function<std::string(SettingsStore&)> note;               // shown in place of the value while disabled
    std::function<bool(SettingsStore&, double)> accepts;
    std::function<std::string(double)> format;
    std::function<double(SettingsStore&)> read;                    // if the control shows something else than its key (a theme found by its colours, a switch that follows an older key)
    std::function<void(SettingsStore&, double)> write;             // if one control writes more than its key (theme), or something else
    std::function<bool(SettingsStore&, std::int64_t choice)> offers;   // whether a choice can be picked. Empty: all. One that can't still shows if it is stored
    std::vector<std::int64_t> separatorsBefore;                    // the choices that a line goes above of
    std::string spokenName;                                        // for screen readers, where the label doesn't do
    std::string prompt;                                            // what a pull-down shows in place of a value: "Apply preset..."
};
// What a page does with a row of numbers, on both platforms. A colour is its ARGB as a number.
double settingValue(const SettingRow& row, SettingsStore& store);  // within the row's range, or the first choice if the stored one isn't on offer
bool offersChoice(const SettingRow& row, SettingsStore& store, std::int64_t choice);
bool changeSetting(const SettingRow& row, SettingsStore& store, double value);   // rounds and writes. False: refused, nothing written. The choice that is shown is never refused by offers
std::string settingText(const SettingRow& row, SettingsStore& store);   // the value as it is shown, or the note of a row that is disabled
double storedSetting(const SettingRow& row, SettingsStore& store);   // for a page that shows what is stored, in range or not. A switch is still 0 or 1
std::string storedSettingText(const SettingRow& row, SettingsStore& store);
JL_END
