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
#include "tidal/fb2k/TidalHost.h"
#include "tidal/fb2k/TidalMenuActions.h"
#include "tidal/tests/Fmp4Flac.h"
#include <stdexcept>
#include <thread>

// The whole component is linked into this program, and nothing here uses the rest of it.
JL_COMPONENT_BEGIN(tidal)
void copyTextToClipboard(const std::string &) {}
bool canStartSync() { return false; }
std::optional<std::string> startSync(SyncDirection) { return std::nullopt; }
void showMessage(std::string_view, const std::string &) {}
TidalPlatform tidalPlatform() { throw std::logic_error("not here"); }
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

const std::string kStart = "fLaC" + flacHeader(77);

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
    feed.give(flacFirstSegment());
    CHECK_EQ(read(*f, 4, abort), "fLaC");
    CHECK_EQ(f->get_position(abort), 4);
    CHECK(read(*f, 38, abort) == flacHeader(77));  // with the length from the manifest
    feed.give(flacSegment("frames one,"));
    CHECK_EQ(read(*f, 6, abort), "frames");
    feed.give(flacSegment("frames two"));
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
        feed.give(flacFirstSegment());
        std::this_thread::sleep_for(std::chrono::milliseconds(60));
        feed.give(flacSegment("ab"));
        std::this_thread::sleep_for(std::chrono::milliseconds(60));
        feed.give(flacSegment("cd"));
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
    feed.give(flacFirstSegment());
    CHECK_EQ(thrown([&] { read(*f, 4, abort); }), "aborted");  // also with the bytes there
}

TEST(brokenOff) {
    Feed feed;
    auto f = fb2k::service_new<DashFlacFile>();
    feed.open(*f, 77, 96000);
    abort_callback_dummy abort;
    feed.give(flacFirstSegment());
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
