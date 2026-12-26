#pragma once
#include "playback_controls/MenuCommands.h"
#include "playback_controls/Selectors.h"
#include "playback_controls/StepVolume.h"
#include <map>

JL_COMPONENT_BEGIN(playback_controls)

constexpr const char* kNotPlaying = "Not Playing";
constexpr const char* kOpening = "Opening...";

// What the panel shows of the player.
struct ControlsState {
    bool playing = false, paused = false;                      // paused only counts while playing
    bool opening = false;                                      // a track that takes its time
    float volume = 0;
    std::string headline = kNotPlaying;                        // in the first text, in place of all of them; empty while a track shows
    std::map<std::string, std::string> texts;                  // of the track that shows, by title format
    std::uint32_t headlineItem = 0;                            // the id of that first text
    bool canSeek = false, stopAfterCurrent = false;
    double position = 0, length = 0;                           // seconds. No length: 0
    std::string order;                                         // the playback order's name
    bool inPlaylist = false;                                   // the playing track
    VolumeDisplay volumeShown;
    std::map<Uuid, SelectorState> selectors;                   // those that items show and foobar2000 has
    std::map<CommandRef, CommandState> commands;               // those that items show

    bool showsPause() const { return opening || (playing && !paused); }   // the symbol on the button; paused shows play
    bool dimsTrack() const { return !playing && !opening; }    // the texts in the secondary colour
    void clearTrack();                                         // nothing plays
    void showOpening();                                        // the track before is gone
};

// The console's line when the volume control changes between slider and steps.
class VolumeModeLog {
public:
    // Nothing if the mode is as before, or if the first one is the slider.
    std::optional<std::string> line(const VolumeDisplay& shown, int lowest, int highest);
private:
    std::optional<bool> stepped_;
};

JL_COMPONENT_END
