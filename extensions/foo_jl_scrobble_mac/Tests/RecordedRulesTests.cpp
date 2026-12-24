//
//  RecordedRulesTests.cpp
//  foo_jl_scrobble_mac
//
//  Compares the widget layout and the small rules with results recorded
//  earlier. One case a line in fixtures/*.txt:
//  kind, arguments, "=", results, with tabs between them.
//

#include "../src/Services/ScrobblePolicy.h"
#include "../src/Core/StreakValidity.h"
#include "../src/Core/WidgetLayoutMath.h"
#include "../src/Core/WidgetSlideshow.h"
#include "common/Collections.h"

#include <fstream>
#include <iterator>

#include "common/tests/Check.h"

using namespace jl;
using namespace jl::scrobble;
using namespace jl::scrobble::WidgetLayout;
using namespace jl::scrobble::WidgetSlideshow;

namespace {

struct Record {
    std::string line, kind;
    std::vector<std::string> in, out;
    std::size_t next = 0;

    double d(std::size_t n) const { return num::parseDouble(in.at(n)).value(); }
    std::int64_t i(std::size_t n) const { return num::parseInt(in.at(n)).value(); }
    int n32(std::size_t n) const { return num::clampToInt32(i(n)); }

    void fail(const std::string& got, const std::string& expected) const {
        test::report(false, __FILE__, __LINE__, line.substr(0, 100) + ": got " + got + ", expected " + expected);
    }
    void is(const std::string& got) {
        const std::string expected = out.at(next++);
        if (got == expected) CHECK(true);
        else fail(got, expected);
    }
    void is(std::int64_t got) { is(std::to_string(got)); }
    // x64 rounds the last bits in another way than arm64, which has fused multiply-add.
    void is(double got) {
        const double expected = num::parseDouble(out.at(next++)).value();
        if (std::fabs(got - expected) <= 1e-9 * std::max(1.0, std::fabs(expected))) CHECK(true);
        else fail(num::shortest(got), num::shortest(expected));
    }
    void is(const Rect& r) { is(r.x); is(r.y); is(r.w); is(r.h); }
};

std::vector<Record> load(const char* name) {
    std::ifstream file(std::string(JL_FIXTURES) + "/" + name, std::ios::binary);
    const std::string all((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
    std::vector<Record> records;
    for (const std::string_view line : text::split(all, "\n")) {
        if (line.empty()) continue;
        Record r;
        r.line = line;
        bool results = false;
        for (const std::string_view field : text::split(line, "\t")) {
            if (r.kind.empty()) r.kind = field;
            else if (!results && field == "=") results = true;
            else (results ? r.out : r.in).emplace_back(field);
        }
        records.push_back(std::move(r));
    }
    return records;
}

// Each result was looked at, and each kind is known.
void finish(const Record& r, bool known) {
    CHECK(known);
    CHECK_EQ(r.next, r.out.size());
}

}  // namespace

TEST(recorded_layout) {
    std::vector<Record> records = load("widget_layout.txt");
    CHECK_EQ(records.size(), 1862);
    for (Record& r : records) {
        bool known = true;
        if (r.kind == "albumSize") {
            r.is(albumSizeForWidth(r.d(0)));
        } else if (r.kind == "grid") {
            const GridGeometry g = gridGeometryForWidth(r.d(0), r.d(1), r.i(2));
            r.is(g.albumsPerRow); r.is(g.totalRows); r.is(g.contentHeight); r.is(g.startX);
            r.is(gridRectForIndex(g, r.d(1), 41.5, 5));
        } else if (r.kind == "bubbleArea") {
            r.is(bubbleAreaSize(r.d(0), r.d(1)));
        } else if (r.kind == "bubble") {
            r.is(bubbleRectForIndex(r.i(0), r.d(1), r.d(2), r.d(3)));
        } else if (r.kind == "crop") {
            r.is(aspectFillSourceRect({r.d(0), r.d(1)}, {r.d(2), r.d(3)}));
        } else if (r.kind == "scroll") {
            r.is(clampScrollOffset(r.d(0), r.d(1), r.d(2)));
        } else if (r.kind == "header") {
            const HeaderGeometry h = headerGeometry(r.d(0), r.d(1), r.i(2) != 0, r.d(3), r.d(4), r.d(5), r.d(6));
            for (const Rect& q : {h.profileImageRect, h.linkButtonRect, h.reloadButtonRect, h.slideshowButtonRect,
                                  h.viewModePillRect, h.periodPillRect, h.typePillRect, h.trackCountPillRect}) r.is(q);
            r.is(h.headerEndY);
        } else if (r.kind == "content") {
            const ContentGeometry c = contentGeometry({r.d(0), r.d(1)}, r.d(2), static_cast<ContentMode>(r.i(3)), r.i(4), r.d(5));
            r.is(c.contentAreaRect); r.is(c.contentTotalHeight); r.is(c.scrollOffset); r.is(c.albumSize); r.is(c.footerY);
            r.is(static_cast<std::int64_t>(c.itemRects.size()));
            for (const Rect& q : c.itemRects) r.is(q);
        } else if (r.kind == "status") {
            r.is(WidgetFooterStatusText(r.i(0) != 0, r.i(1), r.i(2) != 0, r.i(3) != 0, r.i(4), r.i(5)));
        } else if (r.kind == "error") {
            r.is(WidgetFooterErrorText(r.in.at(0)));
        } else {
            known = false;
        }
        finish(r, known);
    }
}

TEST(recorded_rules) {
    std::vector<Record> records = load("rules.txt");
    CHECK_EQ(records.size(), 2786);
    const WallTime now = fromUnixSeconds(1751000000), midnight = fromUnixSeconds(1750975200);
    const auto after = [](WallTime t, double seconds) { return t + Millis(num::toInt64(seconds * 1000)); };
    std::optional<TokenBucket> bucket;
    for (Record& r : records) {
        bool known = true;
        if (r.kind == "next") {
            r.is(std::int64_t{nextScreen(r.n32(0), r.n32(1), r.i(2) != 0)});
        } else if (r.kind == "toggled") {
            r.is(std::int64_t{toggledMask(r.n32(0), r.n32(1))});
        } else if (r.kind == "mask") {
            r.is(std::int64_t{sanitizeMask(r.i(0))});
        } else if (r.kind == "screen") {
            r.is(std::int64_t{screenFor(r.i(0) != 0, r.n32(1))});
        } else if (r.kind == "chart") {
            r.is(std::int64_t{isChartScreen(r.n32(0))});
            r.is(std::int64_t{chartTypeForScreen(r.n32(0))});
            r.is(std::int64_t{screenBit(r.n32(0))});
        } else if (r.kind == "interval") {
            r.is(std::int64_t{sanitizeInterval(r.i(0))});
        } else if (r.kind == "label") {
            r.is(intervalLabel(r.n32(0)));
        } else if (r.kind == "code") {
            const auto code = static_cast<LastFmErrorCode>(r.i(0));
            r.is(std::int64_t{ScrobbleActionForErrorCode(code)});
            r.is(std::int64_t{LastFmErrorRequiresReauth(code)});
            r.is(std::int64_t{LastFmErrorShouldSuspend(code)});
            r.is(std::int64_t{LastFmErrorIsRetriable(code)});
        } else if (r.kind == "backoff") {
            r.is(ScrobbleNextBackoff(r.d(0)));
        } else if (r.kind == "streak") {
            std::optional<WallTime> calculated, stored;
            std::optional<std::string> zone;
            if (r.i(0) != 0) calculated = after(now, -r.d(1));
            if (r.in.at(3) != "-") stored = after(midnight, r.d(3));
            if (r.in.at(4) != "-") zone = r.in.at(4);
            r.is(std::int64_t{StreakCacheIsValid(calculated, now, std::chrono::duration<double>(r.d(2)), stored, midnight,
                                                 zone, "Europe/Prague")});
        } else if (r.kind == "bucket") {
            bucket.emplace(r.d(0), r.d(1), now);
        } else if (r.kind == "take") {
            const WallTime at = now + Millis(r.i(0));
            r.is(std::int64_t{bucket.value().tryTake(at)});
            // The wait is a whole number of milliseconds and never too short.
            const double wait = std::chrono::duration<double>(bucket->waitFor(at)).count(), exact = num::parseDouble(r.out.at(r.next++)).value();
            CHECK(wait > exact - 1e-6 && wait < exact + 0.001 + 1e-6);
            CHECK_NEAR(bucket->tokens(at), num::parseDouble(r.out.at(r.next++)).value(), 1e-5);
        } else {
            known = false;
        }
        finish(r, known);
    }
}
