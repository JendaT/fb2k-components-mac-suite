//
//  AnchorFixtureTests.cpp
//  foo_simplaylist_mac
//
//  What the stored JSON of a scroll position reads as, damaged and unusual text included, over fixtures/anchor-json.tsv.
//  ScrollAnchorCodecTests.cpp holds the rules; this holds every answer to what was recorded.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "simplaylist/ScrollAnchorCodec.h"
#include "FixtureFile.h"

#include <cstdio>
#include <optional>
#include <string>

using namespace jl::simplaylist;

namespace {

std::string number(double value) {
    char text[40];
    std::snprintf(text, sizeof(text), "%.17g", value);
    return text;
}

}  // namespace

int main() {
    g_context = "anchors";
    fixture::checkTable("anchor-json.tsv", 1, [](const fixture::Fields &in) {
        const std::optional<ScrollAnchor> anchor = decodeScrollAnchor(in[0]);
        if (!anchor) return fixture::Fields{"none"};
        return fixture::Fields{std::to_string(anchor->index), number(anchor->offset), encodeScrollAnchor(*anchor)};
    });
    TEST_MAIN_END();
}
