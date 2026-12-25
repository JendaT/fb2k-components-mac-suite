//
//  BackgroundBuildHost.h
//  foo_simplaylist_mac
//
//  The host's part of the background builder (BackgroundBuilder.h): its playlists, their tracks read through
//  BackgroundDetection, and the process's layout cache. The panels are left to who derives from it.
//

#pragma once

#include "ProfileLayouts.h"
#include "SdkPlaylists.h"
#include "simplaylist/BackgroundBuilder.h"

JL_COMPONENT_BEGIN(simplaylist)

class BackgroundBuildHost : public BackgroundBuilder::Host {
public:
    // files is any thread's.
    BackgroundBuildHost(ProfileLayouts &layouts, Files &files) : m_layouts(layouts), m_files(files) {}

    std::vector<PlaylistRef> playlists() override { return playlistRefs(); }
    BackgroundBuilder::Listed find(const PlaylistRef &ref) override;
    std::unique_ptr<BackgroundBuilder::Read> read(const PlaylistRef &ref, const GroupSpec &spec) override;
    CachedLayouts &layouts() override { return m_layouts.store(); }
    size_t layoutBytes(const std::string &directory) override { return CachedLayouts::layoutBytes(m_files, directory); }
    bool guarded(const char *what, const std::function<void()> &body) override;

protected:
    virtual SdkPlaylists &host() = 0;
    virtual bool isWatched(const PlaylistRef &ref) = 0;   // a bound panel shows it (p7-design 3.3)

private:
    ProfileLayouts &m_layouts;
    Files &m_files;
};

JL_COMPONENT_END
