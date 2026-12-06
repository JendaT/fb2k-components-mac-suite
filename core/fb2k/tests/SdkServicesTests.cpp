#include "fb2k/SdkServices.h"
#include "fb2k/tests/FakeHost.h"
#include "common/tests/SettingsChecks.h"
#include <stdexcept>
using namespace jl;

namespace {
bool isAbout(double a, double b) { return std::abs(a - b) < 1e-9; }
}

TEST(settings) {
    FakeStore& store = *host().store;
    const auto s = fb2kx::makeSettingsStore();
    checkSettingsStore(*s);
    CHECK_EQ(store.scopes, 1);
    CHECK_EQ(store.commits, 1);
    // One key in two tables.
    s->setInt("jl.a", 1);
    s->setString("jl.a", "x");
    CHECK(s->keys("jl.") == std::vector<std::string>{"jl.a"});
    s->erase("jl.a");
    CHECK(store.ints.empty() && store.strings.empty());
    for (const std::int64_t v : {0, 1}) { s->setInt("jl.n", v); CHECK_EQ(s->presence("jl.n"), SettingsStore::Presence::Present); }
    s->erase("jl.n");
    for (const double v : {0.0, 1.0}) { s->setFloat("jl.f", v); CHECK_EQ(s->presence("jl.f"), SettingsStore::Presence::Present); }
    s->erase("jl.f");
    for (const char* v : {"", "a", "b"}) { s->setBlob("jl.b", bytesOf(v)); CHECK_EQ(s->presence("jl.b"), SettingsStore::Presence::Present); }
    s->erase("jl.b");
}

TEST(aStoreThatFails) {
    FakeStore& store = *host().store;
    const auto s = fb2kx::makeSettingsStore();
    s->setInt("jl.a", 3);
    store.broken = true;
    CHECK_EQ(s->getInt("jl.a", 7), 7);
    CHECK_EQ(s->getString("jl.a", "x"), "x");
    CHECK(s->getBlob("jl.a").empty());
    CHECK_EQ(s->presence("jl.a"), SettingsStore::Presence::Unreadable);
    CHECK(s->keys("jl.").empty());
    std::vector<std::string> lost;
    s->onFailedWrite([&](const std::string& key, std::string_view why) { lost.push_back(key + ": " + std::string(why)); });
    s->setInt("jl.a", 4);
    s->setBlob("jl.b", {});
    s->erase("jl.a");
    CHECK((lost == std::vector<std::string>{"jl.a: unknown exception", "jl.b: unknown exception", "jl.a: unknown exception"}));
    bool ran = false;
    s->transaction([&] { ran = true; });
    CHECK(ran);
    store.broken = false;
    CHECK_EQ(s->getInt("jl.a", 7), 3);
    s->erase("jl.a");
}

TEST(noStoreAtAll) {                                               // before the start, late in the shutdown
    Host& h = host();
    const auto services = std::exchange(h.services, {});
    const auto s = fb2kx::makeSettingsStore();
    int lost = 0;
    s->onFailedWrite([&](const std::string&, std::string_view) { ++lost; });
    CHECK_EQ(s->getInt("jl.a", 7), 7);
    CHECK_EQ(s->presence("jl.a"), SettingsStore::Presence::Unreadable);
    s->setString("jl.a", "x");
    s->flush();
    CHECK_EQ(lost, 1);
    fb2kx::VisStreamPull p({});
    CHECK(!p.now() && !p.hasStream() && !p.lastFailed());
    h.services = services;
}

TEST(theConsole) {
    host();
    FakeConsole::lines.clear();
    fb2kx::makeConsoleLog("[Test]")->line("a line");
    CHECK(FakeConsole::lines == std::vector<std::string>{"[Test] a line"});
    FakeConsole::lines.clear();
    fb2kx::makeConsoleLog("[Test]")->error("a fault");
    CHECK_EQ(FakeConsole::lines.size(), 1u);
    if (!FakeConsole::lines.empty()) CHECK(FakeConsole::lines[0].ends_with("[Test] a fault") && FakeConsole::lines[0] != "[Test] a fault");
}

TEST(nothingGetsPastTheGuard) {
    host();
    auto& lines = FakeConsole::lines;
    lines.clear();
    CHECK(fb2kx::guarded("here", [] {}));
    CHECK(!fb2kx::guarded("here", [] { throw exception_aborted(); }));
    CHECK(lines.empty());
    bool aborted = false;
    CHECK(!fb2kx::guarded("here", [] { throw exception_aborted(); }, aborted) && aborted);
    CHECK(fb2kx::guarded("here", [] {}, aborted) && !aborted);
    CHECK(lines.empty());
    CHECK(!fb2kx::guarded("here", [] { throw std::runtime_error("bad"); }, aborted) && !aborted);
    CHECK(!fb2kx::guarded("there", [] { throw exception_io_not_found(); }));
    CHECK(!fb2kx::guarded("here", [] { throw 5; }));
    CHECK_EQ(lines.size(), 3u);
    if (lines.size() == 3) CHECK(lines[0] == "here: bad" && lines[1].starts_with("there: ") && lines[2] == "here: unknown exception");
    lines.clear();
    fb2kx::setForeignCatch([](void (*body)(void*), void* context, std::string& what) { body(context); what = "foreign"; return false; });
    int runs = 0;
    CHECK(!fb2kx::guarded("here", [&] { ++runs; }));
    CHECK(!fb2kx::guarded("here", [] { throw std::runtime_error("bad"); }));
    fb2kx::setForeignCatch(nullptr);
    CHECK_EQ(runs, 1);
    CHECK((lines == std::vector<std::string>{"here: foreign", "here: bad"}));
}

TEST(guids) {
    constexpr GUID g = {0x01234567, 0x89AB, 0xCDEF, {0xFE, 0xDC, 0xBA, 0x98, 0x76, 0x54, 0x32, 0x10}};
    CHECK_EQ(fb2kx::fromGuid(g).text(true), "01234567-89AB-CDEF-FEDC-BA9876543210");
    CHECK_EQ(fb2kx::view(pfc::print_guid(g)), fb2kx::fromGuid(g).text(true));
    CHECK(fb2kx::toGuid(fb2kx::fromGuid(g)) == g);
}

TEST(soundSinceTheLastTime) {
    host();
    using Pulled = fb2kx::VisStreamPull::Pulled;
    auto& read = FakeStream::read;
    read.clear();
    fb2kx::VisStreamPull p({.firstWindow = 0.02, .maxWindow = 0.05, .backlog = 0.25});
    audio_chunk_impl chunk;
    CHECK(!p.hasStream());
    CHECK_EQ(p.next(chunk), Pulled::Audio);
    CHECK_EQ(FakeStream::backlog, 0.25);
    CHECK(read.size() == 1 && isAbout(read[0].first, 9.98) && isAbout(read[0].second, 0.02));
    CHECK((fb2kx::stereo(chunk) == std::vector<float>{1, 2, 3, 4}));
    CHECK_EQ(p.next(chunk), Pulled::NothingNew);
    FakeStream::time = 10.03;
    CHECK_EQ(p.next(chunk), Pulled::Audio);
    CHECK(read.size() == 2 && isAbout(read[1].first, 10) && isAbout(read[1].second, 0.03));
    FakeStream::time = 12;                                         // the panel stood still
    p.next(chunk);
    CHECK(read.size() == 3 && isAbout(read[2].first, 11.95) && isAbout(read[2].second, 0.05));
    FakeStream::time = 5;                                          // a seek back, and nothing behind it
    FakeStream::begin = 5;
    CHECK_EQ(p.next(chunk), Pulled::Audio);
    CHECK(read.size() == 5 && isAbout(read[3].first, 4.98) && isAbout(read[4].first, 5) && isAbout(read[4].second, 0.02));
    FakeStream::end = 5;
    FakeStream::time = 5.01;
    CHECK_EQ(p.next(chunk), Pulled::NoAudio);
    FakeStream::playing = false;
    CHECK_EQ(p.next(chunk), Pulled::NotPlaying);
    CHECK(!p.now());
    FakeStream::playing = true;
    FakeStream::begin = 0;
    FakeStream::end = 20;
    FakeStream::time = 0.01;                                       // not before the start
    read.clear();
    p.next(chunk);
    CHECK(read.size() == 1 && read[0].first == 0 && isAbout(read[0].second, 0.01));

    p.wantBacklog(0.1);
    CHECK_EQ(FakeStream::backlog, 0.25);
    p.wantBacklog(2);
    CHECK_EQ(FakeStream::backlog, 2.0);
    p.hide();
    CHECK(!p.hasStream());
    FakeStream::backlog = 0;
    CHECK(p.now().value_or(-1) == 0.01);
    CHECK(FakeStream::backlog == 2 && p.streams() == 2);
    read.clear();
    CHECK(p.read(chunk, -1, 1.5));
    CHECK(read.size() == 1 && read[0].first == 0 && isAbout(read[0].second, 0.5));
    CHECK(!p.read(chunk, -1, 0.5));
    fb2kx::VisStreamPull keeps({.releaseWhenHidden = false});
    keeps.now();
    keeps.hide();
    CHECK(keeps.hasStream());
}

TEST(whatGoesOnFromTheLastTime) {
    host();
    FakeStream::begin = 0;
    FakeStream::end = 1000;
    FakeStream::time = 10;
    fb2kx::VisStreamPull p({.firstWindow = 0.02, .maxWindow = 0.05});
    audio_chunk_impl chunk;
    const auto at = [&](double time) { FakeStream::time = time; p.next(chunk); return p.continues(); };
    CHECK(!at(10));                                                // the first
    CHECK(at(10.02));
    CHECK(!at(10.02));                                             // nothing new, but nothing is lost either
    CHECK(at(10.05));
    CHECK(!at(11));                                                // the panel stood still
    CHECK(at(11.02));
    CHECK(!at(5));                                                 // a seek
    CHECK(at(5.02));
    FakeStream::begin = 5.03;                                      // nothing behind the position: this is from ahead of it
    CHECK(!at(5.04));
    CHECK(!at(5.06));                                              // and that begins at the position again
    CHECK(at(5.08));
    FakeStream::end = 5.08;
    CHECK(!at(5.1));                                               // no sound
    FakeStream::end = 1000;
    CHECK(!at(5.12));
    CHECK(at(5.14));
    FakeStream::broken = true;
    CHECK(!at(5.16));
    FakeStream::broken = false;
    CHECK(!at(5.18));
    CHECK(at(5.2));
    p.release();
    CHECK(!at(5.22));
    CHECK(at(5.24));
    FakeStream::begin = 0;
    FakeStream::end = 20;
    FakeStream::time = 10;
}

TEST(aCallThatFailsIsNoSilence) {
    host();
    fb2kx::VisStreamPull p({});
    audio_chunk_impl chunk;
    CHECK(!p.read(chunk, 100, 1) && !p.lastFailed());              // no such sound
    FakeStream::broken = true;
    CHECK(!p.read(chunk, 1, 1) && p.lastFailed());
    CHECK(!p.now() && p.lastFailed());
    CHECK(p.next(chunk) == fb2kx::VisStreamPull::Pulled::NoAudio && p.lastFailed());
    FakeStream::broken = false;
    CHECK(p.now() && !p.lastFailed());
}

TEST(monoAndSurround) {
    host();
    audio_chunk_impl chunk;
    const audio_sample samples[6] = {1, 2, 3, 4, 5, 6};
    chunk.set_data(samples, 2, 1, 1000);
    CHECK((fb2kx::stereo(chunk) == std::vector<float>{1, 1, 2, 2}));
    chunk.set_data(samples, 1, 6, 1000);
    CHECK((fb2kx::stereo(chunk) == std::vector<float>{1, 2}));
    chunk.reset();
    CHECK(fb2kx::stereo(chunk).empty());
}
