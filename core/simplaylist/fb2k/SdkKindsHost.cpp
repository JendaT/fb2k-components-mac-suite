//
//  SdkKindsHost.cpp
//  foo_simplaylist_mac
//

#include "SdkKindsHost.h"

#include "ConfigStore.h"
#include "common/PlaylistKinds.h"
#include "simplaylist/SettingsReader.h"

JL_COMPONENT_BEGIN(simplaylist)

void SdkKindsHost::watch(std::function<void()> changed) {
    FB2K_console_formatter() << "[SimPlaylist] " << m_versionLine.c_str();
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) m_notify = store->addNotify(kinds::kKindsKey, std::move(changed));
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[SimPlaylist] Playlist kinds: no change notify: " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Playlist kinds: no change notify";
    }
}

std::string SdkKindsHost::readMarks() { return simplaylist_config::getSharedConfigString(kinds::kKindsKey, ""); }

void SdkKindsHost::writeMarks(const std::string &marks) {
    simplaylist_config::setSharedConfigString(kinds::kKindsKey, marks.c_str());
}

int64_t SdkKindsHost::kindStyle(PlaylistKind kind) { return readKindStyle(m_settings, kind); }

JL_COMPONENT_END
