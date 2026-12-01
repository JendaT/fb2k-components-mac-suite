//
//  RenderGateCore.h
//  foo_jl_milkvanced_mac
//
//  Decides whether the visualizer should draw frames (no SDK, no AppKit).
//

#pragma once

namespace milk {

enum class RenderState { Off, Render, Settle, Frozen };

struct RenderInputs {
    bool hasWindow, viewHidden, windowMiniaturized, windowOccluded, isActiveRenderer, playing;
    double secondsSincePlaybackStopped;
};

inline RenderState renderState(const RenderInputs &in, double settleSeconds = 3.0) {
    if (!in.hasWindow || in.viewHidden || in.windowMiniaturized || in.windowOccluded || !in.isActiveRenderer)
        return RenderState::Off;
    if (in.playing) return RenderState::Render;
    return in.secondsSincePlaybackStopped < settleSeconds ? RenderState::Settle : RenderState::Frozen;
}

} // namespace milk
