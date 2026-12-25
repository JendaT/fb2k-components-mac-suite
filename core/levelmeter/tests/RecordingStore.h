//
//  RecordingStore.h
//  core/levelmeter
//
//  Settings in memory that a test can look into. The component stores
//  integers only.
//

#pragma once

#include "common/Settings.h"
#include <cstdint>
#include <map>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(levelmeter)

class RecordingStore final : public SettingsStore {
public:
    std::map<std::string, std::int64_t> values;
    std::vector<std::string> reads;   // what was asked for, "key=default", in order
    bool unavailable = false;         // as foobar2000's while it starts and quits

    std::int64_t getInt(const std::string &key, std::int64_t fallback) override {
        reads.push_back(key + "=" + std::to_string(fallback));
        const auto it = values.find(key);
        return it == values.end() || unavailable ? fallback : it->second;
    }
    bool getBool(const std::string &key, bool fallback) override { return getInt(key, fallback ? 1 : 0) != 0; }
    void setInt(const std::string &key, std::int64_t v) override { if (!unavailable) values[key] = v; }
    void setBool(const std::string &key, bool v) override { setInt(key, v ? 1 : 0); }

    double getFloat(const std::string &, double fallback) override { return fallback; }
    std::string getString(const std::string &, const std::string &fallback) override { return fallback; }
    Bytes getBlob(const std::string &) override { return {}; }
    void setFloat(const std::string &, double) override {}
    void setString(const std::string &, const std::string &) override {}
    void setBlob(const std::string &, ByteView) override {}
    void erase(const std::string &key) override { values.erase(key); }
    std::vector<std::string> keys(const std::string &) override { return {}; }
    void transaction(const std::function<void()> &body) override { body(); }
    void flush() override {}
    Presence presence(const std::string &key) override {
        return unavailable ? Presence::Unreadable : values.count(key) ? Presence::Present : Presence::Absent;
    }
};

JL_COMPONENT_END
