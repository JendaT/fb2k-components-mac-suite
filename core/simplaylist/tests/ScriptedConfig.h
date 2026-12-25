//
//  ScriptedConfig.h
//  foo_simplaylist_mac
//
//  The stores' ConfigIO over a store script's stand-in for the config (StoreScript.h), with the console lines that
//  fb2k/ConfigStore.h gives for a store that throws.
//

#pragma once

#include "../ConfigIO.h"
#include "StoreScript.h"

namespace store_script {

inline void say(const std::string &line) { host().note("console: [SimPlaylist] " + line); }

// Runs body as the accessors do: false if there's no store or it throws, which the console says.
inline bool reach(const char *what, const char *key, const std::function<void()> &body) {
    if (host().gone) return false;
    try {
        body();
        return true;
    } catch (const std::exception &e) {
        say(std::string("Config ") + what + " error for key: " + key + ": " + e.what());
    }
    return false;
}

inline jl::simplaylist::simplaylist_config::ConfigIO scriptedConfig() {
    using jl::simplaylist::simplaylist_config::ConfigRead;
    jl::simplaylist::simplaylist_config::ConfigIO io;
    io.read = [](const char *key, std::string &out) {
        out.clear();
        if (!reach("read", key, [&] { out = host().readText(key); })) return ConfigRead::Unreadable;
        return out.empty() ? ConfigRead::Missing : ConfigRead::Value;
    };
    io.write = [](const char *key, const std::string &value) {
        return !value.empty() && reach("write", key, [&] { host().writeText(key, value); });
    };
    io.readInt = [](const char *key, std::int64_t fallback) {
        reach("read", key, [&] { fallback = host().readNumber(key, fallback); });
        return fallback;
    };
    io.writeIntConfirmed = [readInt = io.readInt](const char *key, std::int64_t value) {
        reach("write", key, [&] { host().writeNumber(key, value); });
        return readInt(key, value ^ 1) == value;
    };
    io.log = say;
    return io;
}

}  // namespace store_script
