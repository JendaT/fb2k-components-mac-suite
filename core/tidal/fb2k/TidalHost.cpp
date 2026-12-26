//
//  TidalHost.cpp
//

#include "tidal/fb2k/TidalHost.h"

#include "tidal/fb2k/TidalConfig.h"
#include "tidal/fb2k/TidalPlaylistLock.h"

JL_COMPONENT_BEGIN(tidal)

TidalComponent &component() {
    static auto *const made = new TidalComponent(tidalPlatform());
    return *made;
}

Result<std::string> pathInProfile(const char *fileName) {
    try {
        return std::string(filesystem::g_get_native_path(core_api::pathInProfile(fileName)).c_str());
    } catch (const std::exception &e) {
        return Error{ErrorKind::Failed, 0, e.what()};
    }
}

namespace {

class TidalInit : public initquit {
public:
    void on_init() override {
        // Until now nothing was logged: TidalLog.h doesn't know foobar2000.
        setLogBackend([](LogLevel level, const char *message) {
            if (level == LogLevel::Error) console::error(message);
            else console::info(message);
        });
        refreshDebugLoggingCache();
        component().start();
    }

    void on_quit() override {
        component().quit();
        forgetSyncLocks();
    }
};

FB2K_SERVICE_FACTORY(TidalInit);

}

JL_COMPONENT_END
