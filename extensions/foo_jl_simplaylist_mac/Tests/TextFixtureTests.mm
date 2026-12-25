//
//  TextFixtureTests.mm
//  foo_simplaylist_mac
//
//  Folding, NFC and what isn't UTF-8, over core/simplaylist/tests/fixtures/text-forms.tsv: SearchFold's two keys, a track's
//  path key and a subgroup's header, as they were recorded. SearchFoldTests.mm and TrackPathKeyTests.mm say what the keys
//  are for; this says that none of them moved.
//
// TEST_DEPS: src/Core/SearchFold.mm

#include "simplaylist/SearchFold.h"
#include "../src/Core/SubgroupDetector.h"
#include "simplaylist/TrackPathKey.h"
#include "../src/Core/CoreNames.h"
#include "TestHarness.h"
#include "simplaylist/tests/FixtureFile.h"

namespace {

std::string headerOf(const std::string &text) {
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    NSMutableArray<NSString *> *headers = [NSMutableArray array];
    SubgroupDetector detector(true);
    detector.shouldAddSubgroup(text.c_str(), true, starts, headers, 0);
    return headers.count > 0 ? headers[0].UTF8String : "(none)";
}

}  // namespace

int main() {
    @autoreleasepool {
        g_context = "text forms";
        fixture::checkTable("text-forms.tsv", 1, [](const fixture::Fields &in) {
            return fixture::Fields{searchFold(in[0]), tagKey(in[0]), simplaylist::nfcPathKey(in[0].c_str(), 7), headerOf(in[0])};
        });
    }
    TEST_MAIN_END();
}
