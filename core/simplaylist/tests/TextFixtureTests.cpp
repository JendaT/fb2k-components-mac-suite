//
//  TextFixtureTests.cpp
//  foo_simplaylist_mac
//
//  Folding, NFC and what isn't UTF-8, over core/simplaylist/tests/fixtures/text-forms.tsv: SearchFold's two keys, a track's
//  path key and a subgroup's header, as they were recorded. SearchFoldTests.cpp and TrackPathKeyTests.cpp say what the keys
//  are for; this says that none of them moved.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "simplaylist/SearchFold.h"
#include "simplaylist/SubgroupDetector.h"
#include "simplaylist/TrackPathKey.h"
#include "TestHarness.h"
#include "FixtureFile.h"

using namespace jl::simplaylist;

namespace {

std::string headerOf(const std::string &text) {
    std::vector<int64_t> starts;
    std::vector<std::string> headers;
    SubgroupDetector detector(true);
    detector.shouldAddSubgroup(text.c_str(), true, starts, headers, 0);
    return headers.size() > 0 ? headers[0] : "(none)";
}

}  // namespace

int main() {
    {
        g_context = "text forms";
        fixture::checkTable("text-forms.tsv", 1, [](const fixture::Fields &in) {
            return fixture::Fields{searchFold(in[0]), tagKey(in[0]), nfcPathKey(in[0].c_str(), 7), headerOf(in[0])};
        });
    }
    TEST_MAIN_END();
}
