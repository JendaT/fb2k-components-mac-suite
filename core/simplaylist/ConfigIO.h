//
//  ConfigIO.h
//  foo_simplaylist_mac
//
//  The config as the stores of columns and presets need it, which SettingsStore can't say: a failed read apart from a
//  missing value, whether a write was taken, and a console line for either failure. Keys as ConfigKeys.h has them, without
//  their prefix. fb2k/ConfigStore.h makes one over foobar2000's config store.
//

#pragma once

#include "ConfigRead.h"

#include <functional>
#include <string>

JL_COMPONENT_BEGIN(simplaylist)
namespace simplaylist_config {

struct ConfigIO {
    // Fills out on Value only. A stored empty string is Missing.
    std::function<ConfigRead(const char *key, std::string &out)> read;
    // Whether the store took it: read it back to know that it holds it. Refuses an empty value, the store's delete idiom.
    std::function<bool(const char *key, const std::string &value)> write;
    std::function<std::int64_t(const char *key, std::int64_t fallback)> readInt;
    std::function<bool(const char *key, std::int64_t value)> writeIntConfirmed;  // true once it reads back
    std::function<void(const std::string &line)> log;                            // the console, without a prefix
};

}  // namespace simplaylist_config
JL_COMPONENT_END
