//
//  SdkPlayerTests.cpp
//
//  What SdkPlayer asks foobar2000, against the stand-in in SdkStandIn.
//
// TEST_DEPS: ../../core/remote/fb2k/SdkPlayer.cpp

#include "common/tests/Check.h"
#include "remote/RemoteApi.h"
#include "remote/fb2k/SdkPlayer.h"
#include <SDK/foobar2000.h>

using namespace jl::remote;

namespace {

StandIn& fresh() { return StandIn::now() = StandIn(); }

} // namespace

TEST(commands) {
    const StandIn& s = fresh();
    const auto p = makeSdkPlayer();
    p->playOrPause();
    p->playOrUnpause();
    p->pause();
    p->stop();
    p->next();
    p->previous();
    p->toggleMute();
    p->volumeUp();
    p->volumeDown();
    p->setVolume(-12.5);
    p->seek(61.25);
    p->playItem(2, 7);
    const std::vector<std::string> expected = {
        "play_or_pause", "play_or_unpause", "pause on", "stop", "next", "previous", "volume_mute_toggle", "volume_up",
        "volume_down", "set_volume -12.500000", "playback_seek 61.250000", "default action 2 7",
    };
    CHECK(s.calls == expected);
}

TEST(state) {
    StandIn& s = fresh();
    const auto p = makeSdkPlayer();
    CHECK(!p->isPlaying() && !p->isPaused() && !p->canSeek() && !p->deviceControlsVolume());
    s.playing = s.paused = s.canSeek = s.customVolume = true;
    s.volume = -3.5f;
    s.length = 200.5;
    CHECK(p->isPlaying() && p->isPaused() && p->canSeek() && p->deviceControlsVolume());
    CHECK_EQ(p->volume(), -3.5);
    CHECK_EQ(p->length(), 200.5);
}

TEST(muted) {
    StandIn& s = fresh();
    const auto p = makeSdkPlayer();
    // Without device volume the device isn't asked.
    s.deviceMuted = true;
    CHECK(!p->isMuted());
    s.muted = true;
    s.deviceMuted = false;
    CHECK(p->isMuted());

    // With it, is_muted() means nothing and the device's own answer counts.
    s.customVolume = true;
    CHECK(!p->isMuted());
    s.muted = false;
    s.deviceMuted = true;
    CHECK(p->isMuted());

    // Unless there is no such answer.
    s.arbitrary = false;
    CHECK(!p->isMuted());
    s.arbitrary = true;
    s.hasVolumeInterface = false;
    CHECK(!p->isMuted());
    s.hasVolumeInterface = true;
    s.hasV4 = false;
    CHECK(!p->isMuted());
    s.muted = true;
    CHECK(p->isMuted());
}

TEST(theTrackThatPlays) {
    StandIn& s = fresh();
    s.playing = s.canSeek = true;
    s.position = 12.5;
    s.length = 180;
    const auto p = makeSdkPlayer();
    const std::string titles = " at " + std::to_string(playback_control::display_level_titles);   // With a stream's own titles
    const NowPlaying now = p->nowPlaying();
    CHECK_EQ(now.text.title, "%title%" + titles);
    CHECK_EQ(now.text.artist, "[%artist%]" + titles);
    CHECK_EQ(now.text.album, "[%album%]" + titles);
    CHECK_EQ(now.position, 12.5);
    CHECK_EQ(now.length, 180.0);
    CHECK(now.canSeek);
    p->nowPlaying();
    CHECK_EQ(s.compiled, 3);                   // Once each

    s.playing = false;
    CHECK_EQ(p->nowPlaying().text.title, "");
}

TEST(playlists) {
    StandIn& s = fresh();
    s.playlists = {{"First", {{"/Music/a.flac", 0, 100}, {"/Music/b.cue", 3, 61.5}, {}}}, {"Second", {}}};
    s.active = 1;
    const auto p = makeSdkPlayer();
    CHECK_EQ(p->playlistCount(), 2);
    CHECK_EQ(p->playlistName(1), "Second");
    CHECK_EQ(p->itemCount(0), 3);
    CHECK_EQ(p->activePlaylist(), 1);
    CHECK(p->playingItem().playlist == kNoIndex && p->playingItem().item == kNoIndex);
    s.playingAt = {0, 1};
    CHECK(p->playingItem().playlist == 0 && p->playingItem().item == 1);

    const std::string plain = " at " + std::to_string(playback_control::display_level_none);
    const PlaylistItem row = p->item(0, 1);
    CHECK_EQ(row.text.title, "0/1 %title%" + plain);
    CHECK_EQ(row.text.artist, "0/1 [%artist%]" + plain);
    CHECK_EQ(row.text.album, "0/1 [%album%]" + plain);
    CHECK_EQ(row.length, 61.5);
    CHECK(row.key == itemKey("/Music/b.cue", 3));
    CHECK(p->itemKeyAt(0, 1) == row.key);
    CHECK(p->itemKeyAt(0, 0) == itemKey("/Music/a.flac", 0));

    const PlaylistItem gone = p->item(0, 2);   // No track behind the row
    CHECK(!gone.key && gone.length == 0);
    CHECK_EQ(gone.text.title, "0/2 %title%" + plain);
    CHECK(!p->itemKeyAt(0, 2) && !p->itemKeyAt(0, 9));
}
