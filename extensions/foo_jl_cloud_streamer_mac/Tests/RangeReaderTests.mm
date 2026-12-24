//
//  RangeReaderTests.mm
//  foo_jl_cloud_streamer_mac
//
//  Unit tests for RangeReader against a fake server: content, read-ahead, the
//  chunks kept, links that run out, failures, aborts and late answers.
//  Compiled standalone (Foundation only); gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#include "../src/Core/RangeReader.h"

#include <atomic>
#include <chrono>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

using namespace cloud_streamer;
using Result = RangeReader::Result;

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL [%s] %s\n", g_context.c_str(), what);                   \
        }                                                                        \
    } while (0)

static const uint64_t kChunk = RangeReader::kChunkSize;

static uint8_t byteAt(uint64_t offset) { return (uint8_t)((offset * 31) ^ (offset >> 11)); }

// Answers on other threads, like the real one. Its fields are set between requests.
struct Server {
    uint64_t size = 0;
    std::set<std::string> goodLinks{"link1"};
    std::atomic<int> failNext{0};   // so many requests get no answer
    std::atomic<int> shortNext{0};  // so many answers miss their last byte
    std::atomic<bool> silent{false};
    std::mutex mutex;
    std::vector<uint64_t> asked;           // chunk of each request
    std::vector<RangeCompletion> pending;  // held while silent

    int count(uint64_t chunk) {
        std::lock_guard<std::mutex> lock(mutex);
        return (int)std::count(asked.begin(), asked.end(), chunk);
    }
    int total() {
        std::lock_guard<std::mutex> lock(mutex);
        return (int)asked.size();
    }

    RangeFetch fetch() {
        return [this](const std::string& link, uint64_t offset, uint64_t length, RangeCompletion completion) {
            {
                std::lock_guard<std::mutex> lock(mutex);
                asked.push_back(offset / kChunk);
                if (silent) {
                    pending.push_back(completion);
                    return;
                }
            }
            RangeResponse response;
            if (failNext > 0) {
                failNext--;
                response.message = "no network";
            } else if (!goodLinks.count(link)) {
                response.status = 403;
            } else if (offset >= size) {
                response.status = 416;
            } else {
                uint64_t give = std::min(length, size - offset);
                if (shortNext > 0) {
                    shortNext--;
                    give--;
                }
                NSMutableData* data = [NSMutableData dataWithLength:(NSUInteger)give];
                for (uint64_t i = 0; i < give; i++) ((uint8_t*)data.mutableBytes)[i] = byteAt(offset + i);
                response.status = 206;
                response.data = data;
                response.totalSize = size;
            }
            std::thread([completion, response] { completion(response); }).detach();
        };
    }
};

static AbortCheck never() {
    return [] { return false; };
}

static bool readsRight(RangeReader& reader, uint64_t offset, size_t bytes, size_t expected) {
    std::vector<uint8_t> buffer(bytes + 1, 0xEE);
    size_t got = 0;
    if (reader.read(offset, buffer.data(), bytes, got, never()) != Result::Ok || got != expected) return false;
    for (size_t i = 0; i < got; i++) {
        if (buffer[i] != byteAt(offset + i)) return false;
    }
    return buffer[bytes] == 0xEE;
}

static double secondsSince(std::chrono::steady_clock::time_point start) {
    return std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
}

int main(void) {
    @autoreleasepool {

    {
        g_context = "content-range";
        CHECK(totalSizeFromContentRange("bytes 0-99/10271496") == 10271496, "size after the slash");
        CHECK(totalSizeFromContentRange("bytes 0-99/*") == 0, "unknown size");
        CHECK(totalSizeFromContentRange("") == 0, "no header");
    }

    {
        g_context = "content";
        Server server;
        server.size = kChunk * 3 + 1000;
        RangeReader reader("link1", server.fetch(), nullptr);
        CHECK(reader.open(never()) == Result::Ok, "opens");
        CHECK(reader.size() == server.size, "learns the size from the first answer");
        CHECK(server.total() == 1, "one request to open");
        CHECK(readsRight(reader, 0, 100, 100), "start");
        CHECK(readsRight(reader, kChunk - 50, 100, 100), "over a chunk's edge");
        CHECK(readsRight(reader, 10, (size_t)(kChunk * 2 + 5), (size_t)(kChunk * 2 + 5)), "over several chunks");
        CHECK(readsRight(reader, server.size - 10, 100, 10), "ends with the file");
        CHECK(readsRight(reader, server.size, 100, 0), "nothing at its end");
        CHECK(readsRight(reader, server.size + 500, 100, 0), "nothing past its end");
        for (uint64_t chunk = 0; chunk < 4; chunk++) CHECK(server.count(chunk) == 1, "each chunk asked for once");
    }

    {
        g_context = "small-file";
        Server server;
        server.size = 700;
        RangeReader reader("link1", server.fetch(), nullptr);
        CHECK(reader.open(never()) == Result::Ok, "opens");
        CHECK(readsRight(reader, 0, 1000, 700), "whole file");
        CHECK(server.total() == 1, "nothing asked for past the end");
    }

    {
        g_context = "read-ahead";
        Server server;
        server.size = kChunk * 10;
        RangeReader reader("link1", server.fetch(), nullptr);
        reader.open(never());
        readsRight(reader, 0, 10, 10);
        CHECK(server.count(1) == 1, "the next chunk is asked for early");
        CHECK(server.count(2) == 0, "and only the next");
        readsRight(reader, 20, 10, 10);
        CHECK(server.total() == 2, "not again on every read");
        readsRight(reader, kChunk * 7, 10, 10);
        CHECK(server.count(3) == 0 && server.count(7) == 1 && server.count(8) == 1, "a seek skips what lies between");
        readsRight(reader, 0, 10, 10);
        CHECK(server.count(0) == 1, "going back needs no request");
    }

    {
        g_context = "chunks-kept";
        Server server;
        server.size = kChunk * (RangeReader::kMaxChunks + 20);
        RangeReader reader("link1", server.fetch(), nullptr);
        reader.open(never());
        bool right = true;
        for (uint64_t chunk = 0; chunk < RangeReader::kMaxChunks + 20; chunk++) {
            right = right && readsRight(reader, chunk * kChunk, 16, 16);
        }
        CHECK(right, "a long file reads right");
        readsRight(reader, kChunk * 30, 16, 16);
        CHECK(server.count(30) == 1, "a recent chunk is kept");
        CHECK(readsRight(reader, 0, 16, 16) && server.count(0) == 2, "the oldest was let go and comes back");
    }

    {
        g_context = "link-over-at-open";
        Server server;
        server.size = kChunk * 2;
        server.goodLinks = {"link2"};
        int refreshes = 0;
        RangeReader reader("link1", server.fetch(), [&](const AbortCheck&) { refreshes++; return std::string("link2"); });
        CHECK(reader.open(never()) == Result::Ok, "opens on the new link");
        CHECK(readsRight(reader, kChunk, 10, 10) && refreshes == 1, "and stays on it");
    }

    {
        g_context = "link-over-midway";
        Server server;
        server.size = kChunk * 6;
        int refreshes = 0;
        RangeReader reader("link1", server.fetch(), [&](const AbortCheck&) {
            refreshes++;
            server.goodLinks = {"link" + std::to_string(refreshes + 1)};
            return "link" + std::to_string(refreshes + 1);
        });
        reader.open(never());
        readsRight(reader, 0, 10, 10);
        server.goodLinks = {"link2"};
        CHECK(readsRight(reader, kChunk * 3 + 7, 100, 100), "goes on at the same place");
        CHECK(refreshes == 1, "one lookup");
        server.goodLinks = {"link3"};
        CHECK(readsRight(reader, kChunk * 5, 100, 100) && refreshes == 2, "and again hours later");
    }

    {
        g_context = "no-new-link";
        Server server;
        server.size = kChunk;
        server.goodLinks = {};
        int refreshes = 0;
        RangeReader dead("link1", server.fetch(), [&](const AbortCheck&) { refreshes++; return std::string("link2"); });
        CHECK(dead.open(never()) == Result::Failed && refreshes == 1, "a refused new link isn't looked up again");
        CHECK(dead.error().find("403") == std::string::npos && !dead.error().empty(),
              "no 403 in the reason: the decoder would start the track over");
        RangeReader none("link1", server.fetch(), [](const AbortCheck&) { return std::string(); });
        CHECK(none.open(never()) == Result::Failed, "no new link");
        RangeReader without("link1", server.fetch(), nullptr);
        CHECK(without.open(never()) == Result::Failed, "no way to get one");
    }

    {
        g_context = "another-file";
        Server server;
        server.size = kChunk * 4;
        RangeReader reader("link1", server.fetch(), [&](const AbortCheck&) {
            server.goodLinks = {"link2"};
            server.size = kChunk * 4 + 1;
            return std::string("link2");
        });
        reader.open(never());
        server.goodLinks = {};
        std::vector<uint8_t> buffer(10);
        size_t got = 0;
        CHECK(reader.read(kChunk * 2, buffer.data(), 10, got, never()) == Result::Failed, "a new size is refused");
    }

    {
        g_context = "retries";
        Server server;
        server.size = kChunk * 3;
        RangeReader reader("link1", server.fetch(), nullptr);
        server.failNext = 2;
        CHECK(reader.open(never()) == Result::Ok && server.count(0) == 3, "two lost requests are made up for");
        server.shortNext = 1;
        CHECK(readsRight(reader, kChunk * 2, 10, 10) && server.count(2) == 2, "a cut answer is asked for again");

        Server down;
        down.size = kChunk;
        down.failNext = 100;
        RangeReader lost("link1", down.fetch(), nullptr);
        CHECK(lost.open(never()) == Result::Failed && down.total() == 3, "gives up after three");
        CHECK(lost.error() == "no network", "and says why");
    }

    {
        g_context = "abort";
        auto server = std::make_unique<Server>();
        server->size = kChunk * 3;
        auto reader = std::make_unique<RangeReader>("link1", server->fetch(), nullptr);
        reader->open(never());
        server->silent = true;
        std::atomic<bool> stop{false};
        std::thread stopper([&] {
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
            stop = true;
        });
        const auto start = std::chrono::steady_clock::now();
        std::vector<uint8_t> buffer(10);
        size_t got = 0;
        CHECK(reader->read(kChunk * 2, buffer.data(), 10, got, [&] { return stop.load(); }) == Result::Aborted,
              "an abort ends the wait");
        CHECK(secondsSince(start) < 0.5, "at once");
        stopper.join();

        reader.reset();
        RangeResponse late;
        late.status = 206;
        for (const auto& completion : server->pending) completion(late);
        CHECK(!server->pending.empty(), "an answer after the reader is gone does no harm");

        Server refused;
        refused.size = kChunk;
        refused.goodLinks = {};
        bool aborted = false;
        RangeReader waiting("link1", refused.fetch(), [&](const AbortCheck& aborting) {
            aborted = true;
            CHECK(aborting(), "the lookup sees the abort");
            return std::string();
        });
        CHECK(waiting.open([&] { return aborted; }) == Result::Aborted, "an abort during the lookup is an abort");
    }

    printf("\n%s: %d checks, %d failures\n",
           g_failures == 0 ? "PASS" : "FAIL", g_checks, g_failures);
    }
    return g_failures == 0 ? 0 : 1;
}
