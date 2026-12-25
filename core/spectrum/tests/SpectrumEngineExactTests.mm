#include "spectrum/tests/EngineRecord.h"

// Elsewhere than on arm64, and without optimization, the last bits differ: multiply and add are not fused, and pow() is
// another function.
#if defined(__aarch64__) && defined(__OPTIMIZE__)
constexpr bool kExact = true;
#else
constexpr bool kExact = false;
#endif

TEST(asRecordedToTheLastBit) { record::compare(kExact); }
