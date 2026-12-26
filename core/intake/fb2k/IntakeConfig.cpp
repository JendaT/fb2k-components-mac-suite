//
//  IntakeConfig.cpp
//  foo_jl_intake
//

#include "intake/fb2k/IntakeConfig.h"

#include "fb2k/SdkServices.h"
#include "intake/IntakeLog.h"

JL_COMPONENT_BEGIN(intake)
namespace config {

namespace {

const char *g_change = "save";  // what a write under way does, for the log

// Leaked on purpose: a setting may be read while static destructors run.
SettingsStore &store() {
    static const auto *instance = [] {
        auto s = fb2kx::makeSettingsStore();
        s->onFailedWrite([](const std::string &key, std::string_view) {
            logError(std::string("could not ") + g_change + " the setting " +
                     key.substr(std::string_view(kPrefix).size()));
        });
        return new auto(std::move(s));
    }();
    return **instance;
}

} // anonymous namespace

int64_t getInt(const char *key, int64_t defaultValue) {
    return store().getInt(storedKey(key), defaultValue);
}

std::string getString(const char *key, const char *defaultValue) {
    return store().getString(storedKey(key), defaultValue);
}

void setInt(const char *key, int64_t value) {
    store().setInt(storedKey(key), value);
}

void setString(const char *key, const std::string &value) {
    store().setString(storedKey(key), value);
}

void deleteInt(const char *key) {
    g_change = "reset";
    store().erase(storedKey(key));
    g_change = "save";
}

int defaultLogLevel() {
#ifdef DEBUG
    return static_cast<int>(LogLevel::Debug);
#else
    return static_cast<int>(LogLevel::Info);
#endif
}

IntakeSettings load() {
    return load(store(), defaultLogLevel());
}

IntakePalette loadPalette() {
    return loadPalette(store());
}

} // namespace config
JL_COMPONENT_END
