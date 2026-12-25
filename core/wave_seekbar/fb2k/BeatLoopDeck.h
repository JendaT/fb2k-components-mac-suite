//
//  BeatLoopDeck.h
//  foo_wave_seekbar_mac
//
//  The "Beat loop" DSP (BeatLoop.h) as the mixer's deck.
//

#pragma once

#include "wave_seekbar/MixerController.h"
#include "wave_seekbar/fb2k/BeatLoop.h"

JL_COMPONENT_BEGIN(wave_seekbar)

struct BeatLoopDeck final : MixerDeck {
    bool running() override { return beatloop::running(); }
    uint64_t armSeek(double target, const LoopAction *then, double playFrom) override { return beatloop::armSeek(target, then, playFrom); }
    uint64_t act(const LoopAction &action) override { return beatloop::act(action); }
    void sync(uint64_t epoch, double t0) override { beatloop::sync(epoch, t0); }
    LoopStatus status() override { return beatloop::status(); }
    double playedSinceSeek() override { return beatloop::playedSinceSeek(); }
    void releaseClock() override { beatloop::releaseClock(); }
    void setLowLatency(const void *owner, bool on) override { beatloop::setLowLatency(owner, on); }
    void setReserve(const void *owner, double seconds, double aheadCap) override { beatloop::setReserve(owner, seconds, aheadCap); }
    void clearReserve(const void *owner) override { beatloop::clearReserve(owner); }
    int outputBufferMs() override { return beatloop::outputBufferMs(); }
};

JL_COMPONENT_END
