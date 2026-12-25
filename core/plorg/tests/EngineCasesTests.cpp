//
//  EngineCasesTests.cpp
//
//  Seeded sequences through LinkEngine and TraktorRemote, compared with what they did before.
//

#include "plorg/tests/FakeEngine.h"
#include "plorg/tests/Fixture.h"

TEST(asBefore) {
    checkFixture("engine.txt", engine_cases::kSeeds, [](uint32_t seed) {
        engine_cases::World world;
        return engine_cases::run(seed, world, [&] { return std::make_unique<fake_engine::Subject>(world); });
    });
}
