//
//  TidalDashFlacFileTests.cpp
//
//  A track that is still downloading, read as a file: what a decoder gets,
//  when it waits, and how a read ends that can't go on.
//

#include "fb2k/tests/FakeHost.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "tidal/fb2k/TidalDashFlacFile.h"
#include "tidal/fb2k/TidalMenuActions.h"
#include <thread>

// The menus are linked into this program, too, and nothing here opens one.
JL_COMPONENT_BEGIN(tidal)
void copyTextToClipboard(const std::string &) {}
bool canStartSync() { return false; }
std::optional<std::string> startSync(SyncDirection) { return std::nullopt; }
void showMessage(std::string_view, const std::string &) {}
JL_COMPONENT_END

using namespace jl;
using namespace jl::tidal;

namespace {

/// A download of three segments that the test answers.
struct Feed {
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>();
    DashCache cache{DashServices{http, executor, std::shared_ptr<Clock>(executor, &executor->clock())}};
    std::shared_ptr<DashStream> stream = cache.open({"1", Quality::Lossless, "https://cdn.example/$Number$", 3});

    Feed() { executor->runAll(); }
    void give(std::string_view segment) { http->setAnswer([=](const HttpRequest &) { return FakeHttp::text(200, segment); }); http->deliver(); }
    void fail() { http->setAnswer([](const HttpRequest &) { return FakeHttp::text(404, ""); }); http->deliver(); }
    void open(DashFlacFile &file, std::uint64_t duration, std::uint64_t timescale) { file.init(stream, duration, timescale); }
};

// The rest needs nothing but Feed.

std::string number(std::size_t n) {
    std::string out;
    for (int shift = 24; shift >= 0; shift -= 8) out += static_cast<char>(n >> shift & 0xFF);
    return out;
}
std::string box(const std::string &type, const std::string &content) { return number(8 + content.size()) + type + content; }

/// 24-bit stereo at 96 kHz, of so many samples.
std::string header(char samples) {
    std::string info(34, '\0');
    info[0] = info[2] = 0x10;
    info[10] = 0x17;
    info[11] = 0x70;
    info[12] = 0x02;
    info[13] = 0x70;
    info[17] = samples;
    return std::string("\x80\0\0\x22", 4) + info;
}
std::string firstSegment() {
    const std::string entry = std::string(28, '\0') + box("dfLa", std::string(4, '\0') + header(0));
    const std::string description = std::string("\0\0\0\0\0\0\0\1", 8) + box("fLaC", entry);
    return box("ftyp", "iso6") + box("moov", box("trak", box("mdia", box("minf", box("stbl", box("stsd", description))))));
}
std::string segment(const std::string &frames) { return box("moof", "0123456789") + box("mdat", frames); }

std::string read(file &f, std::size_t bytes, abort_callback &abort) {
    std::string out(bytes, '?');
    out.resize(f.read(out.data(), bytes, abort));
    return out;
}
/// What the call threw, or nothing.
std::string thrown(const std::function<void()> &call) {
    try {
        call();
    } catch (const exception_aborted &) {
        return "aborted";
    } catch (const exception_io_denied &) {
        return "denied";
    } catch (const exception_io_seek_out_of_range &) {
        return "out of range";
    } catch (const exception_io_data &e) {
        return std::string("data: ") + e.what();
    }
    return "";
}

struct Stop final : abort_callback_dummy {
    std::atomic<bool> stopped = false;
    bool is_aborting() const override { return stopped; }
};

const std::string kStart = "fLaC" + header(77);

}

TEST(isARemoteStream) {
    host();
    Feed feed;
    auto f = fb2k::service_new<DashFlacFile>();
    feed.open(*f, 77, 96000);
    abort_callback_dummy abort;
    pfc::string8 type;
    CHECK(f->get_content_type(type));
    CHECK_EQ(type.get_ptr(), "audio/flac");
    CHECK(f->is_remote());
    CHECK(!f->can_seek());
    CHECK(f->get_size(abort) == filesize_invalid);
    CHECK(f->get_timestamp(abort) == filetimestamp_invalid);
    CHECK_EQ(f->get_position(abort), 0);
    CHECK_EQ(thrown([&] { f->write("x", 1, abort); }), "denied");
    CHECK_EQ(thrown([&] { f->resize(1, abort); }), "denied");
    CHECK_EQ(read(*f, 0, abort), "");  // without waiting
}

TEST(readsWhatIsThere) {
    Feed feed;
    auto f = fb2k::service_new<DashFlacFile>();
    feed.open(*f, 77, 96000);
    abort_callback_dummy abort;
    feed.give(firstSegment());
    CHECK_EQ(read(*f, 4, abort), "fLaC");
    CHECK_EQ(f->get_position(abort), 4);
    CHECK(read(*f, 38, abort) == header(77));  // with the length from the manifest
    feed.give(segment("frames one,"));
    CHECK_EQ(read(*f, 6, abort), "frames");
    feed.give(segment("frames two"));
    CHECK_EQ(read(*f, 100, abort), " one,frames two");  // short only at the end
    CHECK_EQ(read(*f, 100, abort), "");
    CHECK_EQ(f->get_position(abort), 63);

    // Any position is reached again, from the start if need be.
    f->seek(49, abort);
    CHECK_EQ(read(*f, 3, abort), "one");
    f->seek(60, abort);
    CHECK_EQ(f->get_position(abort), 60);
    CHECK_EQ(read(*f, 9, abort), "two");
    f->seek(63, abort);
    CHECK_EQ(thrown([&] { f->seek(64, abort); }), "out of range");
    f->reopen(abort);
    CHECK_EQ(f->get_position(abort), 0);
    CHECK(read(*f, 42, abort) == kStart);
}

TEST(waitsForTheRest) {
    Feed feed;
    auto f = fb2k::service_new<DashFlacFile>();
    feed.open(*f, 77, 96000);
    abort_callback_dummy abort;
    std::thread later([&] {
        std::this_thread::sleep_for(std::chrono::milliseconds(60));
        feed.give(firstSegment());
        std::this_thread::sleep_for(std::chrono::milliseconds(60));
        feed.give(segment("ab"));
        std::this_thread::sleep_for(std::chrono::milliseconds(60));
        feed.give(segment("cd"));
    });
    CHECK(read(*f, 45, abort) == kStart + "abc");
    later.join();
}

TEST(aborted) {
    Feed feed;
    auto f = fb2k::service_new<DashFlacFile>();
    feed.open(*f, 77, 96000);
    Stop abort;
    std::thread later([&] {
        std::this_thread::sleep_for(std::chrono::milliseconds(60));
        abort.stopped = true;
    });
    CHECK_EQ(thrown([&] { read(*f, 4, abort); }), "aborted");
    later.join();
    feed.give(firstSegment());
    CHECK_EQ(thrown([&] { read(*f, 4, abort); }), "aborted");  // also with the bytes there
}

TEST(brokenOff) {
    Feed feed;
    auto f = fb2k::service_new<DashFlacFile>();
    feed.open(*f, 77, 96000);
    abort_callback_dummy abort;
    feed.give(firstSegment());
    feed.fail();
    CHECK(read(*f, 42, abort) == kStart);  // what came is still good
    CHECK_EQ(thrown([&] { read(*f, 1, abort); }), "data: Tidal DASH download failed mid-track");
}

TEST(notFlac) {
    Feed feed;
    auto f = fb2k::service_new<DashFlacFile>();
    feed.open(*f, 0, 0);
    abort_callback_dummy abort;
    feed.give(box("ftyp", "iso6") + box("moov", box("trak", "")));
    const std::string why = thrown([&] { read(*f, 1, abort); });
    CHECK(why.starts_with("data: Tidal DASH stream is not valid FLAC: "));
    CHECK(why.size() > 43);
}
