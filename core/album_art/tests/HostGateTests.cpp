#include "album_art/HostGate.h"
#include "common/tests/Check.h"

using namespace jl::album_art;

TEST(oneGateForTheProcess) {
    jl::ShutdownGate& gate = hostShutdownGate();
    CHECK(&gate == &hostShutdownGate());
    CHECK(!hostIsShuttingDown());
    {
        const auto place = gate.enter();
        CHECK(place);
        CHECK_EQ(hostShutdownGate().waitForDrain(jl::Millis(0)), 1);
    }
    gate.beginShutdown();
    CHECK(hostIsShuttingDown());
    CHECK(!hostShutdownGate().enter());
}
