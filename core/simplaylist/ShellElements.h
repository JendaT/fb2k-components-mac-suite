//
//  ShellElements.h
//  foo_simplaylist_mac
//
//  Which of the suite's panels are installed, as far as JL Shell's default layout uses them.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(simplaylist)

// The suite's panels JL Shell's default layout uses, besides SimPlaylist: each true when its element resolves. The line
// no longer names them (D347); the sandbox's shell_trial still reports them (its elements= field).
struct ShellElements {
    bool albumArt = false;          // albumart_ext, a page
    bool spectrum = false;          // the visualisation pane
    bool plorg = false;             // the sidebar
    bool biography = false;         // the inspector
    bool playbackControls = false;  // the controls
    bool waveformSeekbar = false;   // the seekbar
};

JL_COMPONENT_END
