#pragma once
// What core/intake/fb2k/IntakeSession.cpp needs of foobar2000's SDK, for IntakeSessionTests.mm.

#include <cstdint>

struct GUID {
    std::uint32_t Data1;
    std::uint16_t Data2, Data3;
    std::uint8_t Data4[8];
};

namespace pfc {
class string_base;
}

struct initquit {
    virtual ~initquit() = default;
    virtual void on_init() = 0;
    virtual void on_quit() = 0;
};

// The one the component registers.
inline initquit *g_initquit = nullptr;
template <typename T>
struct FakeFactory {
    T one;
    FakeFactory() { g_initquit = &one; }
};
#define FB2K_SERVICE_FACTORY(type) static FakeFactory<type> g_factory_##type

// Defined by the test.
namespace console {
void info(const char *message);
void error(const char *message);
} // namespace console
