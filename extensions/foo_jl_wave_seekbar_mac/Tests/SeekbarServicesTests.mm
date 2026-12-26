//
//  SeekbarServicesTests.mm
//  foo_wave_seekbar_mac
//
//  Core's services outlive exit(): a file check, a decode or a read of the
//  cache that ends meanwhile still uses them.
//

#include "TestSupport.h"
#include "../src/Integration/SeekbarServices.mm"

#include <cstdio>
#include <cstdlib>

namespace {

bool g_destroyed = false;

// Made before the services, so exit() destroys it after them
struct AtExit {
    ~AtExit() {
        if (!g_destroyed) return;
        std::fputs("FAILED: exit() destroyed the services\n", stderr);
        std::_Exit(1);
    }
} g_atExit;

}  // namespace

std::shared_ptr<jl::Services> jl::makeServices(const ServiceOptions &) {
    return { new Services, [](Services *s) {
        g_destroyed = true;
        delete s;
    } };
}
JLDependencyManager *waveseekBpmDependency(void) { return nil; }

int main() {
    TEST_CASE("the services");
    const jl::Services *made = &jl::wave_seekbar::services();
    CHECK(made == &jl::wave_seekbar::services() && !g_destroyed, "made once");
    return testsupport::summarize("SeekbarServicesTests");
}
