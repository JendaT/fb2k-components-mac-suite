//
//  ShellConfig.cpp
//  foo_jl_shell
//

#include "shell/ShellConfig.h"

JL_COMPONENT_BEGIN(shell)

std::map<std::string, std::string> ShellConfig::loadStored() const {
    // The store has no "absent" answer: ask with values nobody can have
    // stored. Text in the store ends at its first zero byte.
    constexpr std::int64_t kNoInt = INT64_MIN;
    static const std::string kNoText(1, '\0');

    std::map<std::string, std::string> stored;
    for (const SettingKey& key : settingKeys()) {
        if (key.isInt) {
            const std::int64_t value = store_->getInt(fullKey(key.name), kNoInt);
            if (value != kNoInt) stored[key.name] = std::to_string(value);
        } else {
            std::string value = store_->getString(fullKey(key.name), kNoText);
            if (value != kNoText) stored[key.name] = std::move(value);
        }
    }
    return stored;
}

ShellSettings ShellConfig::loadSettings() const { return parseSettings(loadStored()); }

void ShellConfig::saveString(std::string_view key, const std::string& value) { store_->setString(fullKey(key), value); }
void ShellConfig::saveBool(std::string_view key, bool value) { store_->setBool(fullKey(key), value); }
void ShellConfig::saveInt(std::string_view key, std::int64_t value) { store_->setInt(fullKey(key), value); }

std::int64_t ShellConfig::loadInt(std::string_view key, std::int64_t fallback) const { return store_->getInt(fullKey(key), fallback); }
std::string ShellConfig::loadString(std::string_view key, const std::string& fallback) const { return store_->getString(fullKey(key), fallback); }

JL_COMPONENT_END
