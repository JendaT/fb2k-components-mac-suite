#pragma once
#include "common/Settings.h"
#include <set>

JL_COMPONENT_BEGIN(playback_controls)

// Settings in memory, some of whose keys can't be read or written. Each is a full key or the beginning of some.
class FaultySettings final : public SettingsStore {
public:
    std::set<std::string> unreadable, readOnly;
    std::vector<std::string> written;                          // every key, in the order of the writes

    std::int64_t getInt(const std::string& k, std::int64_t f) override { return has(unreadable, k) ? f : real_->getInt(k, f); }
    double getFloat(const std::string& k, double f) override { return has(unreadable, k) ? f : real_->getFloat(k, f); }
    bool getBool(const std::string& k, bool f) override { return has(unreadable, k) ? f : real_->getBool(k, f); }
    std::string getString(const std::string& k, const std::string& f) override { return has(unreadable, k) ? f : real_->getString(k, f); }
    Bytes getBlob(const std::string& k) override { return has(unreadable, k) ? Bytes() : real_->getBlob(k); }
    void setInt(const std::string& k, std::int64_t v) override { if (may(k)) real_->setInt(k, v); }
    void setFloat(const std::string& k, double v) override { if (may(k)) real_->setFloat(k, v); }
    void setBool(const std::string& k, bool v) override { if (may(k)) real_->setBool(k, v); }
    void setString(const std::string& k, const std::string& v) override { if (may(k)) real_->setString(k, v); }
    void setBlob(const std::string& k, ByteView v) override { if (may(k)) real_->setBlob(k, v); }
    void erase(const std::string& k) override { if (may(k)) real_->erase(k); }
    std::vector<std::string> keys(const std::string& prefix) override { return real_->keys(prefix); }
    void transaction(const std::function<void()>& body) override { body(); }
    void flush() override {}
    Presence presence(const std::string& k) override { return has(unreadable, k) ? Presence::Unreadable : real_->presence(k); }

private:
    static bool has(const std::set<std::string>& some, const std::string& key) {
        for (const std::string& s : some) if (key.starts_with(s)) return true;
        return false;
    }
    bool may(const std::string& key) {
        if (has(readOnly, key)) return false;
        written.push_back(key);
        return true;
    }
    std::unique_ptr<SettingsStore> real_ = makeMemorySettings();
};

JL_COMPONENT_END
