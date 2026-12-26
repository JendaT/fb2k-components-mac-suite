#include "album_art/ThumbnailStrip.h"
#include "common/tests/Check.h"
#include "PictureSamples.h"

using namespace jl;
using namespace jl::album_art;

namespace {

RemoteArtwork result(const std::string& name, std::optional<std::string> thumbnail) {
    RemoteArtwork a;
    a.fullUrl = "https://a.example/" + name;
    a.thumbnailUrl = std::move(thumbnail);
    return a;
}
RemoteArtwork result(const std::string& name) { return result(name, "https://a.example/small/" + name); }

struct Footer final : ThumbnailStrip::Client {
    Footer() {
        http->setAnswer([](const HttpRequest& r) -> Result<HttpResponse> {
            if (r.url.ends_with("fails")) return Error{ErrorKind::Timeout, 0, ""};
            return FakeHttp::text(r.url.ends_with("404") ? 404 : 200, r.url.ends_with("page") ? "<html>" : samples::jpeg(r.url.substr(r.url.rfind('/') + 1)));
        });
    }
    AnyPicture thumbnail(SharedBytes bytes) override {
        CHECK(executor->onMain());
        return std::make_shared<const std::string>(bytes ? samples::nameOf(*bytes) : "-");
    }
    void showThumbnails(const std::vector<ThumbnailStrip::Item>& items) override {
        shown.clear();
        for (const auto& item : items) shown += *static_cast<const std::string*>(item.picture.get()) + "@" + std::to_string(item.result) + " ";
        ++times;
    }
    void deliverAll() {
        http->deliverAll();
        executor->runMain();
    }
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>();
    std::string shown;
    int times = 0;
    std::unique_ptr<ThumbnailStrip> strip = std::make_unique<ThumbnailStrip>(std::make_shared<PictureLoader>(http, executor, std::make_shared<samples::FakeCodec>()), *this);
};

}  // namespace

TEST(shownInTheOrderOfTheResults) {
    Footer f;
    f.strip->setResults({result("a"), result("b"), result("c")});
    CHECK_EQ(f.times, 0);
    f.http->deliver(2);
    f.executor->runMain();
    CHECK_EQ(f.shown, "c@2 ");
    f.strip->setResults({result("c"), result("a"), result("d"), result("b")});   // sorted anew, and one more
    CHECK_EQ(f.shown, "c@0 ");
    CHECK_EQ(f.http->requests().size(), 4u);
    f.deliverAll();
    CHECK_EQ(f.shown, "c@0 a@1 d@2 b@3 ");
}

TEST(onlyTheFirstTen) {
    Footer f;
    std::vector<RemoteArtwork> many;
    for (int i = 0; i < 12; ++i) many.push_back(result(std::to_string(i)));
    f.strip->setResults(many);
    CHECK_EQ(f.http->requests().size(), 10u);
    f.deliverAll();
    CHECK_EQ(f.strip->results(), 12u);
    CHECK_EQ(f.strip->resultAt(9), std::optional<std::size_t>(9));
    CHECK(!f.strip->resultAt(10) && !f.strip->resultAt(-1));
}

TEST(whatIsAskedFor) {
    Footer f;
    RemoteArtwork linkless;
    f.strip->setResults({result("a", std::nullopt), result("b", ""), result("c", "https://a.example/a"), linkless});
    const auto requests = f.http->requests();
    CHECK_EQ(requests.size(), 2u);                                 // a and c share an address
    CHECK_EQ(requests[0].url, "https://a.example/a");
    CHECK_EQ(requests[1].url, "");                                 // an empty link is asked for all the same, and fails
    CHECK(requests[0].idleTimeout == Millis(15000));
}

TEST(aFailedOneGetsTheSign) {
    Footer f;
    f.strip->setResults({result("fails"), result("404"), result("page")});
    f.deliverAll();
    CHECK_EQ(f.shown, "-@0 -@1 -@2 ");
}

TEST(clicks) {
    Footer f;
    f.strip->setResults({result("a"), result("b")});
    f.http->deliver(1);
    f.executor->runMain();
    CHECK_EQ(f.strip->resultAt(0), std::optional<std::size_t>(1));
    f.strip->setResults({result("x"), result("y"), result("b", std::nullopt)});   // nothing new shown yet: the same picture, elsewhere
    CHECK_EQ(f.strip->resultAt(0), std::optional<std::size_t>(2));
    f.strip->setResults({result("x")});
    CHECK(!f.strip->resultAt(0));
}

// As it is: the results stay after a cancel, so its downloads count as failed and bring the strip back.
TEST(aCancelledDownloadIsShownAsFailed) {
    Footer f;
    f.strip->setResults({result("a")});
    f.strip->cancel();
    CHECK_EQ(f.times, 0);
    f.deliverAll();
    CHECK_EQ(f.shown, "-@0 ");
}

TEST(aDroppedDownloadShowsNothing) {
    Footer f;
    f.strip->setResults({result("a"), result("b")});
    f.http->deliver(1);
    f.executor->runMain();
    f.strip->drop();
    f.deliverAll();
    CHECK_EQ(f.shown, "b@1 ");
    CHECK_EQ(f.times, 1);
    CHECK_EQ(f.strip->results(), 2u);
    f.strip->setResults({result("a"), result("b")});
    CHECK_EQ(f.http->requests().size(), 3u);                       // a is asked for again
    f.deliverAll();
    CHECK_EQ(f.shown, "a@0 b@1 ");
}

TEST(forgottenResults) {
    Footer f;
    f.strip->setResults({result("a"), result("b")});
    f.http->deliver();
    f.executor->runMain();
    f.strip->forget();
    CHECK_EQ(f.strip->results(), 0u);
    CHECK(!f.strip->resultAt(0));
    f.strip->setResults({result("b")});                            // still on its way
    CHECK_EQ(f.http->requests().size(), 2u);
    f.deliverAll();
    CHECK_EQ(f.shown, "b@0 ");
    f.strip->setResults({});
    CHECK_EQ(f.times, 2);
}

TEST(aForgottenResultsDownloadIsNotKept) {
    Footer f;
    f.strip->setResults({result("a")});
    f.strip->forget();
    f.deliverAll();
    f.strip->setResults({result("a")});                            // asked for again
    CHECK_EQ(f.http->requests().size(), 2u);
    CHECK_EQ(f.shown, "");
    f.deliverAll();
    CHECK_EQ(f.shown, "a@0 ");
}

TEST(afterACancelTheSameAddressIsAskedForAgain) {
    Footer f;
    f.strip->setResults({result("a")});
    f.strip->cancel();
    f.strip->forget();
    f.strip->setResults({result("a")});                            // the cancelled one hasn't come back yet
    CHECK_EQ(f.http->requests().size(), 2u);
}

TEST(nothingComesAfterTheStripIsGone) {
    Footer f;
    f.strip->setResults({result("a"), result("b")});
    f.http->deliver();
    f.strip = nullptr;
    f.deliverAll();
    CHECK_EQ(f.times, 0);
}

TEST(otherAlbumsOnlyIfThereIsNothingElse) {
    Footer f;
    RemoteArtwork other = result("other");
    other.match.level = MatchLevel::Wrong;
    f.strip->setResults({other});
    f.deliverAll();
    CHECK_EQ(f.shown, "other@0 ");
    f.strip->setResults({result("a"), other});
    f.deliverAll();
    CHECK_EQ(f.shown, "a@0 ");
    CHECK(!f.strip->resultAt(1));
    CHECK_EQ(f.strip->results(), 2u);
}
