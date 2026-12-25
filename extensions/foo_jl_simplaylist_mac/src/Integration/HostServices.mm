//
//  HostServices.mm
//  foo_simplaylist_mac
//

#include "HostServices.h"

#include "../Core/ConfigHelper.h"
#include "Services.h"
#include "fb2k/SdkServices.h"

#include <cstring>

namespace simplaylist {

namespace {

// The console gets an NSException's reason, as it does a C++ exception's what().
bool catchNSException(void (*body)(void *), void *context, std::string &what) {
    @try {
        body(context);
        return true;
    } @catch (NSException *exception) {
        what = exception.reason.UTF8String ?: "unknown";
        return false;
    }
}

// Before main, so that no guard runs without it.
[[maybe_unused]] const bool g_foreignCatchSet = (jl::fb2kx::setForeignCatch(catchNSException), true);

class ConfigSettings final : public jl::SettingsStore {
public:
    std::int64_t getInt(const std::string &key, std::int64_t fallback) override {
        const char *own = ownKey(key);
        return own ? simplaylist_config::getConfigInt(own, fallback)
                   : simplaylist_config::getSharedConfigInt(key.c_str(), fallback);
    }
    bool getBool(const std::string &key, bool fallback) override { return getInt(key, fallback ? 1 : 0) != 0; }
    std::string getString(const std::string &key, const std::string &fallback) override {
        const char *own = ownKey(key);
        return own ? simplaylist_config::getConfigString(own, fallback.c_str())
                   : simplaylist_config::getSharedConfigString(key.c_str(), fallback.c_str());
    }
    void setInt(const std::string &key, std::int64_t value) override {
        if (const char *own = ownKey(key)) {
            simplaylist_config::setConfigInt(own, value);
        } else {
            simplaylist_config::setSharedConfigInt(key.c_str(), value);
        }
    }
    void setBool(const std::string &key, bool value) override { setInt(key, value ? 1 : 0); }
    void setString(const std::string &key, const std::string &value) override {
        if (const char *own = ownKey(key)) {
            simplaylist_config::setConfigString(own, value.c_str());
        } else {
            simplaylist_config::setSharedConfigString(key.c_str(), value.c_str());
        }
    }

    // The component stores whole numbers and text alone, and the overlay has nothing for the rest.
    double getFloat(const std::string &key, double fallback) override { return _store->getFloat(key, fallback); }
    jl::Bytes getBlob(const std::string &key) override { return _store->getBlob(key); }
    void setFloat(const std::string &key, double value) override { _store->setFloat(key, value); }
    void setBlob(const std::string &key, jl::ByteView value) override { _store->setBlob(key, value); }
    std::vector<std::string> keys(const std::string &prefix) override { return _store->keys(prefix); }
    void transaction(const std::function<void()> &body) override { _store->transaction(body); }
    void flush() override { _store->flush(); }

    void erase(const std::string &key) override {
#if SIMPLAYLIST_PROBE
        // An empty text is the overlay's "no value".
        if (spl_probe::configOverlayWriteString(overlayKey(key), "")) return;
#endif
        _store->erase(key);
    }
    Presence presence(const std::string &key) override {
#if SIMPLAYLIST_PROBE
        std::string text;
        const bool hasText = spl_probe::configOverlayReadString(overlayKey(key), &text);
        int64_t number;
        if (!text.empty() || spl_probe::configOverlayReadInt(overlayKey(key), &number)) return Presence::Present;
        if (hasText) return Presence::Absent;
#endif
        return _store->presence(key);
    }

private:
    // The key as ConfigHelper.h takes it, or null for one the whole suite shares.
    static const char *ownKey(const std::string &key) {
        const size_t length = std::strlen(simplaylist_config::kPrefix);
        return key.compare(0, length, simplaylist_config::kPrefix) == 0 ? key.c_str() + length : nullptr;
    }
#if SIMPLAYLIST_PROBE
    static const char *overlayKey(const std::string &key) {
        const char *own = ownKey(key);
        return own ? own : key.c_str();
    }
#endif

    const std::shared_ptr<jl::SettingsStore> _store = jl::fb2kx::makeSettingsStore();
};

}  // namespace

jl::Executor &hostExecutor() {
    static const auto *executor = new std::shared_ptr<jl::Executor>(jl::makeExecutor());
    return **executor;
}

jl::SettingsStore &hostSettings() {
    static auto *settings = new ConfigSettings();
    return *settings;
}

}  // namespace simplaylist
