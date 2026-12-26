//
//  DashDownloadTests.cpp
//
//  One DASH track: segments in order, retries, limits, and how it ends.
//

#include "tidal/tests/DashHarness.h"
#include "common/tests/Check.h"
#include <cstdlib>
#include <new>
#include <thread>

using namespace jl;
using namespace jl::tidal;

using Lines = std::vector<std::string>;

// No memory for a block larger than this.
static std::atomic<std::size_t> largestBlock = SIZE_MAX;
static std::atomic<int> refusedBlocks = 0;

void *operator new(std::size_t size) {
    if (size > largestBlock) {
        ++refusedBlocks;
        throw std::bad_alloc();
    }
    if (void *block = std::malloc(size > 0 ? size : 1)) return block;
    throw std::bad_alloc();
}
void operator delete(void *block) noexcept { std::free(block); }
void operator delete(void *block, std::size_t) noexcept { std::free(block); }

namespace {

struct Download : DashHarness {
    std::shared_ptr<Lane> waits = executor->makeLane("waits", Priority::UserInitiated);
    std::shared_ptr<DashDownload> download;
    std::vector<std::string> ended;

    explicit Download(std::int64_t segments, std::size_t maxBytes = DashLimits().trackBytes,
                      std::string media = "https://cdn.example/s/$Number$.mp4?token=secret") {
        download = std::make_shared<DashDownload>(services, waits, maxBytes, "7", std::move(media), segments,
                                                  [this](SharedBytes track) { ended.push_back(textOf(track)); });
        download->start();
    }
};

}

TEST(inOrder) {
    Download d(6);
    CHECK_EQ(d.http->requests().size(), 0);  // start() only queues it
    d.settle();
    CHECK(d.asked() == (Lines{"s/0.mp4", "s/1.mp4", "s/2.mp4", "s/3.mp4"}));
    CHECK_EQ(d.http->requests()[0].url, "https://cdn.example/s/0.mp4?token=secret");
    CHECK_EQ(d.http->requests()[0].method, "GET");
    CHECK(d.http->requests()[0].idleTimeout == Millis(30000));
    CHECK(d.http->requests()[0].totalTimeout == Millis(120000));
    CHECK(look(*d.download) == Seen{});

    d.answer(2, "CC");  // 2, so 0 1 3 and then 4 wait
    CHECK_EQ(d.http->requests().size(), 5);
    CHECK_EQ(look(*d.download).bytes, "");
    d.answer(0, "A");
    CHECK_EQ(look(*d.download).bytes, "A");
    d.executor->clock().advance(std::chrono::milliseconds(2340));
    d.answer(0, "");  // an empty segment is one
    CHECK_EQ(look(*d.download).bytes, "ACC");
    CHECK_EQ(d.http->requests().size(), 6);
    d.answer(2, "F");
    d.answer(1, "E");
    CHECK(look(*d.download) == (Seen{"ACC"}));
    CHECK(d.ended.empty());
    d.answer(0, "D");
    CHECK(look(*d.download) == (Seen{"ACCDEF", true, false}));
    CHECK(d.ended == Lines{"ACCDEF"});
    CHECK_EQ(textOf(d.download->waitForBlob(nullptr)), "ACCDEF");
    CHECK(d.log() == Lines{"D [Tidal] DASH assembled 7: 6 segments, 0.0 MB in 2.3s"});

    d.download->stop();
    CHECK_EQ(d.ended.size(), 1);
    CHECK(look(*d.download).complete);
}

TEST(sizeInTheLog) {
    Download d(1);
    d.settle();
    d.answer(0, std::string(1024 * 1024 * 5 / 4, 'x'));
    CHECK(d.log() == Lines{"D [Tidal] DASH assembled 7: 1 segments, 1.2 MB in 0.0s"});  // 1.25, to even
}

TEST(fewSegments) {
    Download d(2);
    d.settle();
    CHECK_EQ(d.http->requests().size(), 2);
}

TEST(retries) {
    for (const Result<HttpResponse> &hiccup : {Result<HttpResponse>(HttpResponse{.status = 500}), Result<HttpResponse>(HttpResponse{.status = 429}),
                                               Result<HttpResponse>(HttpResponse{.status = 599}), Result<HttpResponse>(Error{ErrorKind::Timeout, 0, "x"}),
                                               Result<HttpResponse>(Error{ErrorKind::Cancelled, 0, "x"}), Result<HttpResponse>(Error{ErrorKind::Malformed, 0, "x"})}) {
        Download d(1);
        d.settle();
        d.answer(0, hiccup);
        d.pass(499);
        CHECK_EQ(d.http->requests().size(), 1);
        d.pass(1);
        CHECK_EQ(d.http->requests().size(), 2);
        d.answer(0, hiccup);
        d.pass(999);
        CHECK_EQ(d.http->requests().size(), 2);
        d.pass(1);
        CHECK_EQ(d.http->requests().size(), 3);
        CHECK(d.ended.empty());
        CHECK(d.log().empty());
        d.answer(0, "ok");
        CHECK(d.ended == Lines{"ok"});
    }
}

TEST(givesUp) {
    const auto after = [](const Result<HttpResponse> &answer, int times) {
        Download d(1);
        d.settle();
        for (int i = 0; i < times; ++i) {
            CHECK_EQ(d.http->waiting(), 1);
            d.answer(0, answer);
            d.pass(1000);
        }
        CHECK_EQ(d.http->requests().size(), times);
        CHECK(d.ended == Lines{"(none)"});
        CHECK(look(*d.download).failed);
        CHECK(!d.download->waitForBlob(nullptr));
        CHECK(!d.log().empty() && d.log().back() == "E [Tidal] DASH segment 1 of 1 failed for 7");
        return d.log().size() == 2 ? d.log().front() : std::to_string(d.log().size()) + " lines";
    };
    // Never the query: it is signed.
    const std::string get = "E [Tidal] DASH GET 0.mp4 → ";
    CHECK_EQ(after(HttpResponse{.status = 503}, 3), get + "HTTP 503 (after 3 attempts)");
    for (int status : {403, 404, 304, 199, 600, 428, 499}) {
        CHECK_EQ(after(HttpResponse{.status = status}, 1), get + "HTTP " + std::to_string(status) + " (after 1 attempt)");
    }
    CHECK_EQ(after(Error{ErrorKind::Unreachable, -1005, "The line is down."}, 3), get + "The line is down. (after 3 attempts)");
    CHECK_EQ(after(Error{ErrorKind::Unreachable, 0, "https://cdn.example/s/0.mp4: The line is down."}, 3), get + "The line is down. (after 3 attempts)");
    CHECK_EQ(after(Error{ErrorKind::Timeout, 0, "https://cdn.example/s/0.mp4"}, 3), get + "https://cdn.example/s/0.mp4 (after 3 attempts)");
    CHECK_EQ(after(HttpResponse{.status = 0}, 1), "1 lines");  // no HTTP answer: only the segment is named
}

TEST(nameInTheLog) {
    const auto nameOf = [](const std::string &mediaTemplate) {
        Download d(1, DashLimits().trackBytes, mediaTemplate);
        d.settle();
        d.answer(0, HttpResponse{.status = 404});
        for (const std::string &line : d.log()) CHECK(line.find("secret") == std::string::npos);
        return d.log().empty() ? "" : d.log().front();
    };
    const std::string end = " → HTTP 404 (after 1 attempt)";
    CHECK_EQ(nameOf("https://cdn.example/s/$Number$.mp4?token=secret/secret="), "E [Tidal] DASH GET 0.mp4" + end);
    CHECK_EQ(nameOf("https://cdn.example?token=secret$Number$/secret"), "E [Tidal] DASH GET ?" + end);
    CHECK_EQ(nameOf("https://cdn.example/%FF?token=secret$Number$"), "E [Tidal] DASH GET ?" + end);
}

TEST(oneFailureStopsAll) {
    Download d(8);
    d.settle();
    d.answer(0, "first");
    d.answer(2, Error{ErrorKind::Failed, 0, "x"});  // segment 3 waits for its second attempt
    d.answer(1, HttpResponse{.status = 404});
    CHECK(d.ended == Lines{"(none)"});
    CHECK(look(*d.download) == (Seen{"first", false, true}));
    CHECK(d.log().back() == "E [Tidal] DASH segment 3 of 8 failed for 7");
    const std::size_t lines = d.log().size();
    CHECK_EQ(d.http->requests().size(), 5);
    d.answer(0, "late");  // cancelled on the wire
    d.answer(0, "late");
    d.pass(5000);
    CHECK_EQ(d.http->requests().size(), 5);
    CHECK_EQ(d.log().size(), lines);
    CHECK_EQ(look(*d.download).bytes, "first");
}

TEST(stopped) {
    Download early(2);
    early.download->stop();
    early.settle();
    CHECK_EQ(early.http->requests().size(), 0);
    CHECK(early.ended == Lines{"(none)"});

    Download d(2);
    d.settle();
    d.answer(0, HttpResponse{.status = 500});
    d.download->stop();
    d.download->stop();
    CHECK_EQ(d.ended.size(), 1);
    d.pass(5000);
    d.answer(0, "late");
    CHECK_EQ(d.http->requests().size(), 2);
    CHECK(look(*d.download) == (Seen{"", false, true}));
    CHECK(d.log().empty());

    // On its last attempt: no word about a failure.
    Download last(1);
    last.settle();
    for (int i = 0; i < 2; ++i) {
        last.answer(0, HttpResponse{.status = 500});
        last.pass(1000);
    }
    CHECK_EQ(last.http->waiting(), 1);
    last.download->stop();
    last.answer(0, "late");
    CHECK(last.log().empty());
}

TEST(tooLarge) {
    Download exact(3, 6);
    exact.answerAll("ab");
    CHECK(exact.ended == Lines{"ababab"});

    Download d(6, 2 * 1024 * 1024);
    d.settle();
    d.answer(0, std::string(2 * 1024 * 1024, 'x'));
    CHECK(d.ended.empty());
    d.answer(0, "x");
    CHECK(d.ended == Lines{"(none)"});
    CHECK(d.log() == Lines{"E [Tidal] DASH assembly for 7 exceeded 2 MB, aborting"});
    CHECK_EQ(DashLimits().trackBytes, 1073741824);
}

TEST(nothingInIt) {
    Download empty(2);
    empty.answerAll("");
    CHECK(empty.ended == Lines{"(none)"});
    CHECK(look(*empty.download).failed);
    CHECK(empty.log() == Lines{"D [Tidal] DASH assembled 7: 2 segments, 0.0 MB in 0.0s"});

    Download fixed(2, DashLimits().trackBytes, "https://cdn.example/whole.mp4");
    fixed.settle();
    CHECK(fixed.ended == Lines{"(none)"});
    CHECK_EQ(fixed.http->requests().size(), 0);
    CHECK(fixed.log().empty());
}

TEST(noRoomForTheWholeTrack) {
    Download d(100);
    largestBlock = 50 * 1024 * 1024;
    d.answerAll("ab");
    largestBlock = SIZE_MAX;
    CHECK_EQ(refusedBlocks, 1);
    CHECK(d.ended.size() == 1 && d.ended[0].size() == 200);
}

TEST(waiting) {
    Download d(2);
    d.settle();
    int asked = 0;
    CHECK(!d.download->waitForBlob([&] { return ++asked == 2; }));
    CHECK_EQ(asked, 2);

    // An hour stands for ever: these return because there is something to see.
    d.download->waitForMore(0, Millis(1));
    d.answer(0, "ab");
    d.download->waitForMore(1, std::chrono::hours(1));
    const auto before = std::chrono::steady_clock::now();
    d.download->waitForMore(2, Millis(50));
    CHECK(std::chrono::steady_clock::now() - before >= Millis(45));  // else a reader would spin
    CHECK_EQ(textOf(d.download->waitForBlob([&] { d.answer(0, "c"); return false; })), "abc");
    d.download->waitForMore(3, std::chrono::hours(1));
}

TEST(wokenByBytes) {
    Download d(2);
    d.settle();
    std::atomic<bool> inTime = false;
    std::thread reader([&] {
        const auto before = std::chrono::steady_clock::now();
        d.download->waitForMore(0, std::chrono::seconds(20));
        inTime = std::chrono::steady_clock::now() - before < std::chrono::seconds(10);
    });
    std::this_thread::sleep_for(Millis(50));  // so that it waits by now
    d.answer(0, "ab");
    reader.join();
    CHECK(inTime);
}

TEST(handedOverFirst) {
    // Whoever waited for the track finds it in the cache afterwards.
    static DashDownload *download;
    static bool early;
    Download d(1);
    download = d.download.get();
    early = false;
    setLogBackend([](LogLevel, const char *) { early = download->waitForBlob([] { return true; }) != nullptr; });
    d.answerAll("ab");
    CHECK(!early);
    CHECK(d.ended == Lines{"ab"});
    CHECK_EQ(textOf(d.download->waitForBlob(nullptr)), "ab");
}
