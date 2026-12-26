//
//  PanelControllerTests.mm
//  foo_simplaylist_mac
//
//  Core's panel controller (core/simplaylist/fb2k/PanelController.h) in a window without a system, over Tests/FakeSdkHost:
//  the cases of core/simplaylist/fb2k/tests/PanelControllerCases.h, which run on foobar2000's SDK on Windows too.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: ../../core/simplaylist/fb2k/BrowserPlaylist.cpp ../../core/simplaylist/fb2k/BrowsingVerbs.cpp ../../core/simplaylist/fb2k/ColumnProviders.cpp ../../core/simplaylist/fb2k/ColumnTexts.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/ConfigAnchorStore.cpp ../../core/simplaylist/fb2k/ConfigStore.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/FindIndex.cpp ../../core/simplaylist/fb2k/LayoutDetection.cpp ../../core/simplaylist/fb2k/OpenPanels.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/PanelCallbacks.cpp ../../core/simplaylist/fb2k/PlaylistNotesService.cpp ../../core/simplaylist/fb2k/PanelSelection.cpp ../../core/simplaylist/fb2k/PanelTrackMenu.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/PanelController.cpp ../../core/simplaylist/fb2k/PanelControllerBand.cpp ../../core/simplaylist/fb2k/PanelControllerFind.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/PanelControllerLinks.cpp ../../core/simplaylist/fb2k/PanelControllerList.cpp ../../core/simplaylist/fb2k/PanelControllerMenus.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/PanelControllerNotes.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/PanelControllerStatus.cpp ../../core/simplaylist/fb2k/PanelControllerStyles.cpp ../../core/simplaylist/fb2k/PanelControllerTagEdit.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/ProfileLayouts.cpp ../../core/simplaylist/fb2k/RowDecorators.cpp ../../core/simplaylist/fb2k/RowSources.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/SdkPlaylists.cpp ../../core/simplaylist/fb2k/TagRead.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/TagWriter.cpp ../../core/simplaylist/fb2k/TitleFormatHelper.cpp ../../core/simplaylist/fb2k/TrackImport.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/TrackLinks.cpp
//

#import "HostFakes.h"
#undef CHECK
#undef CHECK_EQ
#undef CHECK_NEAR

#include "simplaylist/fb2k/ArtHostTracks.h"

#include <SDK/foobar2000.h>

// A test gives the covers themselves.
std::shared_ptr<const jl::simplaylist::art::ArtJob> jl::simplaylist::art::makeArtJob(const metadb_handle_ptr &, const QuitGate &) { return nullptr; }

// The names of PanelWorldHere.h over the Mac's fake host.
namespace world {

using Lines = std::vector<std::string>;
struct Song {
    std::string path;
    std::map<std::string, std::string> titles;
    std::map<std::string, std::vector<std::string>> tags;
    double seconds = 60;
    uint32_t subsong = 0;
};
using Playlist = fake_host::Playlist;

inline void reset() {
    fake_host::state() = {};
    fake_host::tags.clear();
    fake_host::tagWrites.clear();
    fake_host::holdersMade = 0;
}
inline metadb_handle_ptr makeTrack(const Song &song) {
    const std::string path = "file://" + song.path;
    fake_host::tags[path] = song.tags;
    return std::make_shared<metadb_handle>(fake_host::Track{path, song.subsong, song.seconds, song.titles});
}
inline std::vector<Playlist> &playlists() { return fake_host::state().playlists; }
inline size_t &active() { return fake_host::state().active; }
inline Lines &log() { return fake_host::state().log; }
inline std::function<void()> &changed() { return fake_host::state().changed; }
inline std::string pathOf(const metadb_handle_ptr &track) { return track->track.path.substr(7); }
inline int64_t holdersOf(const metadb_handle_ptr &track) { return track.use_count(); }
inline void setTitle(const metadb_handle_ptr &track, const std::string &pattern, const std::string &title) {
    const_cast<fake_host::Track &>(track->track).texts[pattern] = title;
}
inline void setPlaying(size_t playlist, size_t item) {
    fake_host::state().playingPlaylist = playlist;
    fake_host::state().playingItem = item;
    fake_host::state().playing = playlist != SIZE_MAX;
}
inline std::vector<t_playback_queue_item> &queue() { return fake_host::state().queue; }
inline bool &refusesProperties() { return fake_host::state().refusesProperties; }
inline uint32_t &subsongs() { return fake_host::state().subsongs; }
inline size_t writes() { return fake_host::tagWrites.size(); }
inline std::vector<std::string> written(const std::string &field) {
    const fake_host::TagWrite &write = fake_host::tagWrites.back();
    file_info fields{write.track->track.length, fake_host::tags[write.track->track.path]};
    std::static_pointer_cast<file_info_filter>(write.filter)->apply_filter(write.track, {}, fields);
    return fields.tags[field];
}
template <class F>
void eachSingle(unsigned flag, F call) { fake_host::tell<playlist_callback_single>(flag, call); }
template <class F>
void eachPlaylist(unsigned flag, F call) { fake_host::tell<playlist_callback>(flag, call); }
template <class F>
void eachTags(F call) { fake_host::tell<metadb_io_callback_dynamic>(~0u, call); }

}  // namespace world

#include "simplaylist/fb2k/tests/PanelControllerCases.h"
