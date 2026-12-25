//
//  SdkKindsHost.h
//  foo_simplaylist_mac
//
//  What the reader of the playlists' kinds asks of foobar2000: the key with its notify, and through the browsing verbs the
//  router's playlists. Who hears of a change is the platform's.
//

#pragma once

#include "BrowsingVerbs.h"
#include "common/Settings.h"
#include "simplaylist/PlaylistKindsReader.h"

#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(simplaylist)

class SdkKindsHost : public PlaylistKindsHost {
public:
    // versionLine is said in the console once, when the watch begins: jl_kinds::versionName() of shared/jl_playlist_kinds.h.
    // The other two outlive this.
    SdkKindsHost(BrowsingVerbs &verbs, SettingsStore &settings, std::string versionLine)
        : m_verbs(verbs), m_settings(settings), m_versionLine(std::move(versionLine)) {}

    void watch(std::function<void()> changed) override;
    void unwatch() override { m_notify.release(); }
    std::string readMarks() override;
    void writeMarks(const std::string &marks) override;
    bool browsingOn() override { return m_verbs.browsingOn(); }
    bool browsingOnNow() override { return m_verbs.browsingOnNow(); }
    std::optional<PlaylistRef> owner(PanelRole role) override { return m_verbs.owner(role); }
    bool browserHoldsRadio() override { return m_verbs.browserHoldsRadio(); }
    int64_t kindStyle(PlaylistKind kind) override;
    void noteRead(size_t) override {}

private:
    BrowsingVerbs &m_verbs;
    SettingsStore &m_settings;
    const std::string m_versionLine;
    fb2k::objRef m_notify;
};

JL_COMPONENT_END
