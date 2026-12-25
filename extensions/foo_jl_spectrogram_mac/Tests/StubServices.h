#pragma once

//
// The component's services for a test: settings in the map of the stub SDK.
//

#include "common/Settings.h"
#include "foobar2000/SDK/foobar2000.h"
#include "../src/Integration/SpectrogramServices.h"

namespace stub {
struct Settings : jl::SettingsStore {
    std::map<std::string, int64_t>& values = fb2k::configStore::get()->values;
    std::int64_t getInt(const std::string& key, std::int64_t fallback) override { return fb2k::configStore::get()->getConfigInt(key.c_str(), fallback); }
    bool getBool(const std::string& key, bool fallback) override { return getInt(key, fallback ? 1 : 0) != 0; }
    void setInt(const std::string& key, std::int64_t v) override { values[key] = v; }
    void setBool(const std::string& key, bool v) override { setInt(key, v ? 1 : 0); }
    // The panel stores integers only.
    double getFloat(const std::string&, double) override { std::abort(); }
    std::string getString(const std::string&, const std::string&) override { std::abort(); }
    jl::Bytes getBlob(const std::string&) override { std::abort(); }
    void setFloat(const std::string&, double) override { std::abort(); }
    void setString(const std::string&, const std::string&) override { std::abort(); }
    void setBlob(const std::string&, jl::ByteView) override { std::abort(); }
    void erase(const std::string& key) override { values.erase(key); }
    std::vector<std::string> keys(const std::string&) override { std::abort(); }
    void transaction(const std::function<void()>& body) override { body(); }
    void flush() override {}
    Presence presence(const std::string& key) override { return values.contains(key) ? Presence::Present : Presence::Absent; }
};
}

jl::SettingsStore& spectrogramSettings() { static stub::Settings store; return store; }
jl::SettingsChanged& spectrogramSettingsChanged() { static jl::SettingsChanged changed; return changed; }
