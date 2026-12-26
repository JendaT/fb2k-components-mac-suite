//
//  BackgroundBuildHost.cpp
//  foo_simplaylist_mac
//

#include "BackgroundBuildHost.h"

#include "LayoutDetection.h"
#include "SDKGuard.h"

JL_COMPONENT_BEGIN(simplaylist)

namespace {

class ListRead final : public BackgroundBuilder::Read {
public:
    ListRead(TrackListPtr tracks, const GroupSpec &spec) : m_detection(std::move(tracks), spec) {}
    size_t count() const override { return m_detection.count(); }
    GroupLayoutPtr run(size_t chunkTracks, const Cancelled &between) override { return m_detection.run(chunkTracks, between); }

private:
    BackgroundDetection m_detection;
};

}  // namespace

BackgroundBuilder::Listed BackgroundBuildHost::find(const PlaylistRef &ref) {
    BackgroundBuilder::Listed listed;
    listed.number = playlistIndexOf(ref);
    listed.shown = host().activePlaylist() == ref || isWatched(ref);
    if (listed.number != SIZE_MAX) listed.count = playlist_manager::get()->playlist_get_item_count(listed.number);
    return listed;
}

std::unique_ptr<BackgroundBuilder::Read> BackgroundBuildHost::read(const PlaylistRef &ref, const GroupSpec &spec) {
    return std::make_unique<ListRead>(host().snapshotAt(playlistIndexOf(ref)), spec);
}

bool BackgroundBuildHost::guarded(const char *what, const std::function<void()> &body) { return runGuarded(what, body); }

JL_COMPONENT_END
