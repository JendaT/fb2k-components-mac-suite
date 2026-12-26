//
//  RowSourcesTests.cpp
//  foo_simplaylist_mac
//

#include "FakePlaylists.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "simplaylist/fb2k/RowSources.h"
#include "simplaylist/fb2k/SdkPlaylists.h"

using namespace jl;
using namespace jl::simplaylist;

namespace {

struct Lists final : SdkPlaylists {
    using SdkPlaylists::SdkPlaylists;
    bool browsingOn() override { return false; }
    PlaylistRole roleAt(t_size) override { return PlaylistRole::None; }
    bool playFromBrowserAt(t_size, size_t) override { return false; }
    void queueTracksAt(t_size, const std::vector<size_t> &) override {}
    bool showAt(t_size, const std::vector<size_t> &) override { return false; }
};

}  // namespace

TEST(theTrackOfACover) {
    hostWithPlaylist(3);
    ShutdownGate closing;
    QuitGateOf<ShutdownGate> gate{closing};
    const auto track = coverTrackAt(0, 2, gate);
    CHECK(track && track->path == "file://C:\\music\\t2" && track->subsong == 0 && track->job);
    CHECK(!coverTrackAt(0, 3, gate) && !coverTrackAt(1, 0, gate));
}

TEST(theTracksAtPlaces) {
    hostWithPlaylist(5);
    const PlaylistRef ref = PlaylistRef::fromGuid(FakePlaylists::lists[0].guid);
    ManualExecutor executor;
    ShutdownGate closing;
    QuitGateOf<ShutdownGate> gate{closing};
    SortJobs sorts(executor, gate, [](const char *, const std::function<void()> &body) { return body(), true; });
    const SdkPlaylists::Services services{gate, sorts, [] { return false; }, {}, {}};
    Lists lists(services);
    const TrackListPtr tracks = lists.snapshot(ref);
    const std::vector<metadb_handle_ptr> &all = FakePlaylists::lists[0].items;
    const metadb_handle_list found = handlesAt(*tracks, {{0, 1}, {3, 5}});
    CHECK(found.get_count() == 3 && found[0] == all[0] && found[1] == all[3] && found[2] == all[4]);
    CHECK_EQ(handlesAt(*tracks, {}).get_count(), 0);
}
