//
// ShellConfig.mm
// foo_jl_shell
//

#include "../fb2k_sdk.h"
#import "ShellConfig.h"

#include <climits>

namespace jlshell_config {

namespace {

// getConfigInt has no "absent" answer, so ask with a value nobody stores.
constexpr int64_t kAbsent = INT64_MIN;

std::string fullKey(const char* key) {
    return std::string(kPrefix) + key;
}

}  // namespace

std::map<std::string, std::string> loadStored() {
    std::map<std::string, std::string> stored;
    for (const jl::shell::SettingKey& key : jl::shell::settingKeys()) {
        try {
            auto store = fb2k::configStore::get();
            const std::string name = fullKey(key.name);
            if (key.isInt) {
                const int64_t value = store->getConfigInt(name.c_str(), kAbsent);
                if (value != kAbsent) stored[key.name] = std::to_string(value);
            } else {
                fb2k::stringRef value = store->getConfigString(name.c_str(), nullptr);
                if (value.is_valid() && value->c_str()) stored[key.name] = value->c_str();
            }
        } catch (...) {
        }
    }
    return stored;
}

jl::shell::ShellSettings loadSettings() {
    return jl::shell::parseSettings(loadStored());
}

void saveString(const char* key, const char* value) {
    try {
        fb2k::configStore::get()->setConfigString(fullKey(key).c_str(), value ? value : "");
    } catch (...) {
    }
}

void saveBool(const char* key, bool value) {
    try {
        fb2k::configStore::get()->setConfigInt(fullKey(key).c_str(), value ? 1 : 0);
    } catch (...) {
    }
}

int64_t loadInt(const char* key, int64_t fallback) {
    try {
        return fb2k::configStore::get()->getConfigInt(fullKey(key).c_str(), fallback);
    } catch (...) {
    }
    return fallback;
}

std::string loadString(const char* key, const char* fallback) {
    try {
        fb2k::stringRef value = fb2k::configStore::get()->getConfigString(fullKey(key).c_str(), nullptr);
        if (value.is_valid() && value->c_str()) return value->c_str();
    } catch (...) {
    }
    return fallback ? fallback : "";
}

void saveInt(const char* key, int64_t value) {
    try {
        fb2k::configStore::get()->setConfigInt(fullKey(key).c_str(), value);
    } catch (...) {
    }
}

int64_t loadSuiteInt(const char* fullKey, int64_t fallback) {
    if (!fullKey) return fallback;
    try {
        return fb2k::configStore::get()->getConfigInt(fullKey, fallback);
    } catch (...) {
    }
    return fallback;
}

std::string loadSuiteString(const char* fullKey) {
    if (!fullKey) return "";
    try {
        fb2k::stringRef value = fb2k::configStore::get()->getConfigString(fullKey, nullptr);
        if (value.is_valid() && value->c_str()) return value->c_str();
    } catch (...) {
    }
    return "";
}

void postSettingsChanged() {
    [NSNotificationCenter.defaultCenter postNotificationName:JLShellSettingsChangedNotification object:nil];
}

}  // namespace jlshell_config
