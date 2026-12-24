//
//  SpectrogramReferenceTests.cpp
//
//  Every recorded column again with core's own loops. The columns were
//  recorded with the Mac's, so the last bits differ.
//

#include "SpectrogramReferences.h"
#include "common/tests/Check.h"
#include <algorithm>

TEST(columnsAreCloseToTheRecordedOnes) {
    const std::vector<references::Case> cases = references::cases();
    const auto recorded = references::read(JL_FIXTURES "/columns.txt");
    CHECK_EQ(recorded.size(), cases.size() + 1);   // the first line names the system
    references::SpectrogramEngine engine;
    for (const references::Case& c : cases) {
        jl::test::current = c.name.c_str();
        const auto found = recorded.find(c.name);
        CHECK(found != recorded.end());
        if (found == recorded.end()) continue;
        const std::vector<float> column = references::render(engine, c);
        CHECK_EQ(column.size(), found->second.size());
        float worst = 0.0f;
        for (std::size_t i = 0; i < std::min(column.size(), found->second.size()); ++i) {
            worst = std::max(worst, std::fabs(column[i] - found->second[i]));
        }
        CHECK_NEAR(worst, 0.0, 1e-4);
    }
    jl::test::current = "";
}
