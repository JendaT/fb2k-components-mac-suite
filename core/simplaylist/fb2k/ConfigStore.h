//
//  ConfigStore.h
//  foo_simplaylist_mac
//
//  The config's keys in fb2k::configStore: reads that give a default, reads that say why there's no value, writes that say
//  whether they were taken, and the suite's shared keys. A failure is said in the console and never thrown.
//

#pragma once

#include "simplaylist/ConfigIO.h"
#include "simplaylist/ConfigKeys.h"

#include <SDK/foobar2000.h>

#include <cstring>
#include <exception>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#if SIMPLAYLIST_PROBE
// The reference shots' config overlay, compiled out of normal builds. While it's on,
// reads look in memory first and writes stay there. Each answers false when it has
// nothing to say, and the real store goes on as usual. Keys are without kPrefix.
// Integration/OpenPathProbe.mm has these, and docs/OPEN_PATH_PROBE.md says why.
namespace spl_probe {
bool configOverlayReadInt(const char* key, int64_t* out);
bool configOverlayReadString(const char* key, std::string* out);
bool configOverlayWriteInt(const char* key, int64_t value);
bool configOverlayWriteString(const char* key, const char* value);
}  // namespace spl_probe
#endif

JL_COMPONENT_BEGIN(simplaylist)
namespace simplaylist_config {

inline int64_t getConfigInt(const char* key, int64_t defaultValue) {
#if SIMPLAYLIST_PROBE
    int64_t overlaid;
    if (spl_probe::configOverlayReadInt(key, &overlaid)) return overlaid;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) {
            return store->getConfigInt(getFullKey(key).c_str(), defaultValue);
        }
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key;
    }
    return defaultValue;
}

inline void setConfigInt(const char* key, int64_t value) {
#if SIMPLAYLIST_PROBE
    if (spl_probe::configOverlayWriteInt(key, value)) return;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) {
            store->setConfigInt(getFullKey(key).c_str(), value);
        }
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key;
    }
}

// setConfigInt, then the same read back, pin and overlay included in a probe build: true only if the key now reads as
// value. A read that misses gives a default other than value, so a missing key never reads as written. For the writes
// that stop at the first one that doesn't take (the welcome sheet's, p8-design L8).
inline bool setConfigIntConfirmed(const char* key, int64_t value) {
    setConfigInt(key, value);
    return getConfigInt(key, value ^ 1) == value;
}

inline bool getConfigBool(const char* key, bool defaultValue) {
    return getConfigInt(key, defaultValue ? 1 : 0) != 0;
}

inline void setConfigBool(const char* key, bool value) {
    setConfigInt(key, value ? 1 : 0);
}

// NOTE: A stored empty string is indistinguishable from a missing key — both
// return defaultValue. To take a row away, use deleteConfigString.
inline std::string getConfigString(const char* key, const char* defaultValue) {
#if SIMPLAYLIST_PROBE
    std::string overlaid;
    if (spl_probe::configOverlayReadString(key, &overlaid)) {
        return overlaid.empty() ? (defaultValue ? defaultValue : "") : overlaid;
    }
#endif
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) {
            return defaultValue ? defaultValue : "";
        }

        // Pass nullptr as default to detect if key exists
        fb2k::stringRef result = store->getConfigString(getFullKey(key).c_str(), nullptr);

        // Defensive: check validity before any access
        if (!result.is_valid() || result.get_ptr() == nullptr) {
            return defaultValue ? defaultValue : "";
        }

        // Safe access with additional null check
        const char* cstr = result->c_str();
        if (cstr != nullptr && cstr[0] != '\0') {
            return std::string(cstr);
        }
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key;
    }
    return defaultValue ? defaultValue : "";
}

inline void setConfigString(const char* key, const char* value) {
#if SIMPLAYLIST_PROBE
    if (spl_probe::configOverlayWriteString(key, value)) return;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) {
            store->setConfigString(getFullKey(key).c_str(), value);
        }
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key;
    }
}

// What getConfigString can't say: whether the key is really empty, or the store failed to
// answer. Fills out on Value only. As there, a stored empty string is Missing.
inline ConfigRead readConfigString(const char* key, std::string& out) {
    out.clear();
#if SIMPLAYLIST_PROBE
    if (spl_probe::configOverlayReadString(key, &out)) {
        return out.empty() ? ConfigRead::Missing : ConfigRead::Value;
    }
#endif
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return ConfigRead::Unreadable;

        // Pass nullptr as default to detect if key exists
        fb2k::stringRef result = store->getConfigString(getFullKey(key).c_str(), nullptr);
        if (!result.is_valid() || result.get_ptr() == nullptr) return ConfigRead::Missing;

        const char* cstr = result->c_str();
        if (cstr == nullptr || cstr[0] == '\0') return ConfigRead::Missing;
        out = cstr;
        return ConfigRead::Value;
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key;
    }
    out.clear();
    return ConfigRead::Unreadable;
}

// setConfigString, saying whether the store took it. True means the store's cache did: read
// it back, and even then a later flush can still fail unseen (SDK/configStore.h). Refuses
// an empty value, since storing one is the delete idiom.
inline bool setConfigStringChecked(const char* key, const char* value) {
    if (value == nullptr || value[0] == '\0') return false;
#if SIMPLAYLIST_PROBE
    if (spl_probe::configOverlayWriteString(key, value)) return true;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return false;
        store->setConfigString(getFullKey(key).c_str(), value);
        return true;
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key;
    }
    return false;
}

// Takes the row away, rather than writing the empty string that used to stand in for that.
inline bool deleteConfigString(const char* key) {
#if SIMPLAYLIST_PROBE
    if (spl_probe::configOverlayWriteString(key, "")) return true;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return false;
        store->deleteConfigString(getFullKey(key).c_str());
        return true;
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config delete error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config delete error for key: " << key;
    }
    return false;
}

// The keys under a domain, without kPrefix, as the accessors above take them. nullopt if the store
// can't answer: no store, or a throw. A list the host doesn't give is taken as empty, as the SDK
// doesn't say it means a failure. The SDK says the list holds the full names, and anything else is
// left out.
inline std::optional<std::vector<std::string>> listConfigKeysChecked(const char* domain) {
    std::vector<std::string> keys;
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return std::nullopt;
        fb2k::arrayRef listed = store->listDomainValues(getFullKey(domain).c_str(), true);
        if (!listed.is_valid()) return keys;
        const size_t prefixLength = std::strlen(kPrefix);
        for (size_t i = 0; i < listed->count(); i++) {
            fb2k::stringRef name;
            if (!(name &= listed->itemAt(i))) continue;
            const char* text = name->c_str();
            if (text == nullptr || std::strncmp(text, kPrefix, prefixLength) != 0) continue;
            keys.emplace_back(text + prefixLength);
        }
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config list error for domain: " << domain << ": " << e.what();
        return std::nullopt;
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config list error for domain: " << domain;
        return std::nullopt;
    }
    return keys;
}

// listConfigKeysChecked, empty if the store can't answer.
inline std::vector<std::string> listConfigKeys(const char* domain) {
    std::optional<std::vector<std::string>> keys = listConfigKeysChecked(domain);
    return keys ? std::move(*keys) : std::vector<std::string>();
}

// Suite keys every JL component shares (p7-design D210, 3.7: jl.browsing.enabled and the play router's owner record), under
// their full configStore name, with no kPrefix. In probe builds they go through the config overlay and its pin as
// SimPlaylist's own keys do, by that full name: the overlay holds SimPlaylist's keys without kPrefix, and none of those
// begins with "jl.", so the two can't meet. As getConfigString, a stored empty string reads as missing.
inline int64_t getSharedConfigInt(const char* key, int64_t defaultValue) {
#if SIMPLAYLIST_PROBE
    int64_t overlaid;
    if (spl_probe::configOverlayReadInt(key, &overlaid)) return overlaid;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) return store->getConfigInt(key, defaultValue);
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key;
    }
    return defaultValue;
}

// storeBrowsingMode (Integration/PlayRouterService.h: Preferences' "Browsing and Search" card and jl_search's prompt, U2-2)
// writes jl.browsing.enabled through this; nothing else writes a suite key.
inline void setSharedConfigInt(const char* key, int64_t value) {
#if SIMPLAYLIST_PROBE
    if (spl_probe::configOverlayWriteInt(key, value)) return;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) store->setConfigInt(key, value);
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key;
    }
}

// setSharedConfigInt and its read back, as setConfigIntConfirmed: true only if the key now reads as value.
inline bool setSharedConfigIntConfirmed(const char* key, int64_t value) {
    setSharedConfigInt(key, value);
    return getSharedConfigInt(key, value ^ 1) == value;
}

inline std::string getSharedConfigString(const char* key, const char* defaultValue) {
    const std::string fallback = defaultValue ? defaultValue : "";
#if SIMPLAYLIST_PROBE
    std::string overlaid;
    if (spl_probe::configOverlayReadString(key, &overlaid)) return overlaid.empty() ? fallback : overlaid;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return fallback;
        fb2k::stringRef result = store->getConfigString(key, nullptr);
        if (!result.is_valid() || result.get_ptr() == nullptr) return fallback;
        const char* cstr = result->c_str();
        if (cstr != nullptr && cstr[0] != '\0') return std::string(cstr);
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key;
    }
    return fallback;
}

inline void setSharedConfigString(const char* key, const char* value) {
#if SIMPLAYLIST_PROBE
    if (spl_probe::configOverlayWriteString(key, value)) return;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) store->setConfigString(key, value ? value : "");
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key;
    }
}

// A GUID as configStore's getConfigGUID and setConfigGUID keep one, as text: 8-4-4-4-12 hex digits, no braces. Missing,
// or text that isn't one GUID, reads as none; so does the null GUID, which is what getConfigGUID answers for either.
inline std::optional<GUID> getSharedConfigGuid(const char* key) {
    const std::string text = getSharedConfigString(key, "");
    if (text.size() != 36) return std::nullopt;
    const GUID guid = pfc::GUID_from_text(text.c_str());
    if (guid == pfc::guid_null) return std::nullopt;
    return guid;
}

inline void setSharedConfigGuid(const char* key, const GUID& value) {
    setSharedConfigString(key, pfc::print_guid(value).c_str());
}

// What the stores of columns and presets take.
ConfigIO configIO();

}  // namespace simplaylist_config
JL_COMPONENT_END
