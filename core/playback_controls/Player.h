#pragma once
#include "playback_controls/Arrangement.h"

JL_COMPONENT_BEGIN(playback_controls)

// foobar2000's player as one panel needs it. Main thread. Nothing throws: what fails is on the console, and the answer
// is then nothing.
struct Player {
    struct State {
        bool playing = false, paused = false;
        bool canSeek = false, stopAfterCurrent = false;
        std::string order;                                     // the playback order's name
        bool inPlaylist = false;                               // the playing track, so that it can be shown there
    };
    struct Track {
        bool playing = false;                                  // if not, there is nothing else
        std::optional<std::string> topRow, bottomRow;          // nothing if its format couldn't be compiled, or no text could be made
        double time = 0;
        std::optional<double> length;
    };
    struct Volume {
        bool custom = false;                                   // steps of the device instead of dB, see StepVolume.h
        std::optional<float> db;                               // nothing with a custom volume
        int value = 0, lowest = 0, highest = 0;                // of the device
        std::optional<bool> muted;                             // the device; nothing if it can't tell
    };

    virtual ~Player() = default;
    virtual void setFormats(const std::string& topRow, const std::string& bottomRow) = 0;
    virtual std::optional<State> state() = 0;
    virtual std::optional<Track> track() = 0;
    virtual std::optional<Volume> volume() = 0;

    // A title format's text for the playing track. Nothing if there is none, or if no text could be made.
    virtual std::optional<std::string> text(const std::string& format) = 0;
    virtual bool checkFormat(const std::string& format) = 0;   // false: it has an error
    virtual std::vector<std::string> orders() = 0;             // the names of the playback orders
    virtual void setOrder(std::size_t index) = 0;              // of those
    // What a click on the item does, for transport buttons, jumps, random and stop after current. The others do nothing.
    virtual void run(const Item& item) = 0;

    virtual void playOrPause() = 0;
    virtual void stop() = 0;
    virtual void previous() = 0;
    virtual void next() = 0;
    virtual bool setVolume(float db) = 0;                      // false: the output has a custom volume now, and nothing was set
    virtual void stepVolume(int direction) = 0;                // one unit up (1) or down (-1)
    virtual void toggleDeviceMute() = 0;                       // with a custom volume
    virtual void showPlayingTrack() = 0;                       // in its playlist, which becomes the active one

    virtual void failed(const char* what) = 0;                 // an error on the console: "Failed to " and this
};

JL_COMPONENT_END
