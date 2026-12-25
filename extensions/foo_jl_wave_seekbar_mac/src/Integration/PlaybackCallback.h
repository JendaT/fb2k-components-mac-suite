//
//  PlaybackCallback.h
//  foo_wave_seekbar_mac
//
//  The controllers on core's playback events (PlaybackEvents.h). Main thread.
//  A controller is held weakly; it unregisters when it goes.
//

#pragma once

@class WaveformSeekbarController;

void registerForPlayback(WaveformSeekbarController *controller);
void unregisterFromPlayback(WaveformSeekbarController *controller);
