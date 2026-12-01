#include "TestHarness.h"
#include "../src/Core/RenderGateCore.h"

int main() {
    g_context = "gate";
    milk::RenderInputs on{true,false,false,false,true,true,0};
    CHECK(milk::renderState(on) == milk::RenderState::Render, "render");
    auto t = on; t.hasWindow = false; CHECK(milk::renderState(t) == milk::RenderState::Off, "no window");
    t = on; t.viewHidden = true; CHECK(milk::renderState(t) == milk::RenderState::Off, "hidden");
    t = on; t.windowMiniaturized = true; CHECK(milk::renderState(t) == milk::RenderState::Off, "mini");
    t = on; t.windowOccluded = true; CHECK(milk::renderState(t) == milk::RenderState::Off, "occluded");
    t = on; t.isActiveRenderer = false; CHECK(milk::renderState(t) == milk::RenderState::Off, "inactive");
    t = on; t.playing = false; t.secondsSincePlaybackStopped = 1.0; CHECK(milk::renderState(t) == milk::RenderState::Settle, "settle");
    t.secondsSincePlaybackStopped = 3.0; CHECK(milk::renderState(t) == milk::RenderState::Frozen, "frozen");
    TEST_MAIN_END();
}
