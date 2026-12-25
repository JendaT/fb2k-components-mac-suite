#include "album_art/PictureLoader.h"
#include "common/tests/Check.h"
#include "PictureSamples.h"

using namespace samples;

namespace {

RemoteArtwork artwork() {
    RemoteArtwork a;
    a.thumbnailUrl = "small";
    a.fullUrl = "full";
    a.largerUrls = {"huge", "large"};
    return a;
}

struct Bench {
    Bench() {
        http->setAnswer([this](const HttpRequest& r) -> Result<HttpResponse> {
            const auto found = answers.find(r.url);
            return found == answers.end() ? Result<HttpResponse>(FakeHttp::text(403, jpeg("refused"))) : found->second;
        });
    }
    void load(const RemoteArtwork& a) { loader.load(a, cancel, [this](Result<Picture> r) { CHECK(executor->onMain()); note(r); }); }
    void loadSmall(const RemoteArtwork& a) { loader.loadSmall(a, cancel, [this](Result<Picture> r) { note(r); }); }
    void note(const Result<Picture>& r) {
        ++calls;
        if (r) got = nameOf(*r.value().bytes) + " from " + r.value().url + (r.value().thumbnail ? ", small" : "");
        else got = r.error().kind == ErrorKind::Malformed ? "malformed" : r.error().kind == ErrorKind::Cancelled ? "cancelled" : r.error().kind == ErrorKind::NotFound ? "no address" : "failed";
    }
    void run() { do executor->runMain(); while (http->deliver()); }
    std::string asked() const {
        std::string s;
        for (const HttpRequest& r : http->requests()) s += r.url + " ";
        return s;
    }
    std::map<std::string, Result<HttpResponse>> answers;
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>();
    PictureLoader loader{http, executor, std::make_shared<FakeCodec>()};
    CancelToken cancel;
    std::string got;
    int calls = 0;
};

Result<HttpResponse> ok(const std::string& body) { return FakeHttp::text(200, body); }

TEST(addresses) {
    const auto of = [](const RemoteArtwork& a) {
        std::string s;
        for (const PictureAddress& p : pictureAddresses(a)) s += p.url + (p.thumbnail ? "(small) " : " ");
        return s;
    };
    RemoteArtwork a = artwork();
    CHECK_EQ(of(a), "huge large full small(small) ");
    a.thumbnailUrl = "full";                                       // the service has only one
    CHECK_EQ(of(a), "huge large full ");
    a.largerUrls.clear();
    a.fullUrl.reset();
    a.thumbnailUrl = "small";
    CHECK_EQ(of(a), "small(small) ");
    a.thumbnailUrl = "";
    CHECK_EQ(of(a), "");
}

TEST(theLargestFirst) {
    Bench b;
    b.answers.insert({"huge", ok(jpeg("H"))});
    b.load(artwork());
    CHECK_EQ(b.calls, 0);
    b.run();
    CHECK_EQ(b.got, "H from huge");
    CHECK_EQ(b.asked(), "huge ");
    CHECK_EQ(b.calls, 1);
}

// 403, too large, an error page with 200, and no answer at all.
TEST(theNextSize) {
    Bench b;
    b.answers.insert({"large", ok(jpeg("L") + std::string(PictureLoader::kMostBytes, ' '))});
    b.answers.insert({"full", ok("<html>")});
    b.answers.insert({"small", ok(png("S"))});
    b.load(artwork());
    b.run();
    CHECK_EQ(b.got, "S from small, small");
    CHECK_EQ(b.asked(), "huge large full small ");
    CHECK_EQ(b.calls, 1);

    Bench c;
    c.answers.insert({"huge", Error{ErrorKind::Timeout, 0, ""}});
    c.answers.insert({"large", ok(jpeg("L").substr(0, 20))});      // cut off
    c.answers.insert({"full", FakeHttp::text(206, jpeg("F"))});
    c.load(artwork());
    c.run();
    CHECK_EQ(c.got, "F from full");
}

TEST(noneOfThem) {
    Bench b;
    b.load(artwork());
    b.run();
    CHECK_EQ(b.got, "failed");
    b.answers.insert({"small", ok("<html>")});
    b.load(artwork());
    b.run();
    CHECK_EQ(b.got, "malformed");
    b.load({});
    CHECK_EQ(b.calls, 2);                                          // not inside the call
    b.run();
    CHECK_EQ(b.got, "no address");
}

TEST(cancelled) {
    Bench b;
    b.load(artwork());
    b.cancel.cancel();
    b.run();
    CHECK_EQ(b.got, "cancelled");
    CHECK_EQ(b.asked(), "huge ");

    b.cancel = CancelToken();
    b.load(artwork());
    b.http->deliver();                                             // refused, and before the next is asked for:
    b.cancel.cancel();
    b.run();
    CHECK_EQ(b.asked(), "huge huge ");
    CHECK_EQ(b.calls, 2);

    b.cancel = CancelToken();
    b.answers.insert({"huge", ok(jpeg("H"))});
    b.load(artwork());
    b.http->deliver();
    b.cancel.cancel();                                             // it has come
    b.run();
    CHECK_EQ(b.got, "H from huge");
}

TEST(theSmallOneAlone) {
    Bench b;
    b.answers.insert({"small", ok(jpeg("S"))});
    b.answers.insert({"full", ok(jpeg("F"))});
    b.loadSmall(artwork());
    b.run();
    CHECK_EQ(b.got, "S from small, small");
    CHECK(b.http->requests()[0].idleTimeout == Millis(15000));
    RemoteArtwork a = artwork();
    a.thumbnailUrl.reset();
    b.loadSmall(a);
    b.run();
    CHECK_EQ(b.got, "F from full");
    CHECK_EQ(b.asked(), "small full ");
    a.fullUrl = "other";
    b.loadSmall(a);
    b.run();
    CHECK_EQ(b.got, "failed");
    CHECK_EQ(b.asked(), "small full other ");
}

// What done holds goes on the main thread, with the last step.
TEST(nothingIsKept) {
    Bench b;
    const auto held = std::make_shared<int>(0);
    b.loader.load(artwork(), b.cancel, [held](const Result<Picture>&) {});
    CHECK(held.use_count() > 1);
    b.run();
    CHECK_EQ(held.use_count(), 1);
}

}  // namespace
