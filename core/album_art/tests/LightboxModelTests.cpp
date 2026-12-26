#include "album_art/LightboxModel.h"
#include "common/tests/Check.h"
#include "PictureSamples.h"

using namespace jl;
using namespace jl::album_art;

namespace {

RemoteArtwork artwork(const std::string& name, RemoteType type = RemoteType::Front) {
    return {.sourceId = "s", .sourceName = "S", .thumbnailUrl = "small/" + name, .fullUrl = "full/" + name, .resolution = {}, .type = type, .imageHash = {}, .variants = {}};
}

struct Window final : LightboxModel::Client {
    LightboxModel::Decoded decode(SharedBytes bytes) override {
        const std::string name = samples::nameOf(*bytes);
        if (name == "undecodable") return {};
        return {std::make_shared<const std::string>(name), bytesEach};
    }
    void changed() override { ++changes; }
    void filtersChanged() override { events += "filters "; }
    void close() override { events += "close "; }
    void cancelled() override { events += "cancelled "; }
    void chosen(std::vector<ChosenPicture> pictures) override {
        for (const ChosenPicture& c : pictures) events += c.artwork.fullUrl.value_or("no link") + "=" + *static_cast<const std::string*>(c.shown.get()) + (samples::nameOf(*c.picture.bytes) == *static_cast<const std::string*>(c.shown.get()) ? " " : "? ");
    }
    std::string look() { return std::exchange(events, {}); }
    std::string events;
    std::size_t bytesEach = 1;
    int changes = 0;
};

struct Box {
    explicit Box(std::vector<RemoteArtwork> results, std::size_t first = 0) : model(LightboxModel::create(std::move(results), first, std::make_shared<PictureLoader>(http, executor, std::make_shared<samples::FakeCodec>()), window)) { model->start(); }

    // The picture of this name that the last request brings; others that were cancelled come back first. "": it fails. "broken": no picture.
    void arrives(const std::string& body, int status = 200) {
        http->setAnswer([body, status](const HttpRequest&) -> Result<HttpResponse> {
            if (body.empty()) return Error{ErrorKind::Timeout, 0, ""};
            return FakeHttp::text(status, body == "broken" ? "<html>" : samples::jpeg(body));
        });
        const std::size_t n = http->waiting();
        for (std::size_t i = 0; i < n; ++i) {
            http->deliver();
            executor->runMain();
        }
    }
    // What "Save Selected" would save now. It ends a download.
    std::string chosen() {
        window->look();
        model->confirm();
        const std::string events = window->look();
        return events.starts_with("close ") ? events.substr(6) : events;
    }
    std::size_t asked() const { return http->requests().size(); }
    std::string last() const { return http->requests().back().url; }
    std::string says() const {
        const LightboxModel::View& v = model->view();
        std::string s = v.picture ? *static_cast<const std::string*>(v.picture.get()) : "none";
        if (v.loading) s += " loading";
        if (v.error) s += " '" + *v.error + "'";
        s += v.ticked ? " [x]" : " [ ]";
        s += v.canTick ? "" : "off";
        return s + " " + v.confirm + (v.canConfirm ? "" : " off");
    }
    static KeyInput key(Key k, std::string text = {}) { return {.key = k, .text = std::move(text)}; }

    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>();
    std::shared_ptr<Window> window = std::make_shared<Window>();
    std::shared_ptr<LightboxModel> model;
};

TEST(theFirstPicture) {
    Box b({artwork("a"), artwork("b", RemoteType::Back)}, 1);
    CHECK_EQ(b.window->look(), "filters ");
    CHECK_EQ(b.last(), "full/b");
    CHECK_EQ(b.says(), "none loading [x]off Save Selected off");
    CHECK_EQ(b.model->view().info, "2 of 2 \xC2\xB7 Back \xC2\xB7 S");
    CHECK(b.model->view().canStep);
    b.arrives("B");
    CHECK_EQ(b.model->view().info, "2 of 2 \xC2\xB7 Back \xC2\xB7 100 x 80 \xC2\xB7 S");
    CHECK_EQ(b.says(), "B [x] Save Selected (1)");
    b.model->confirm();
    CHECK_EQ(b.window->look(), "close full/b=B ");
    b.model->windowClosed();
    b.model->cancel();
    CHECK_EQ(b.window->look(), "close ");                          // told already
}

TEST(theLineAboutIt) {
    RemoteArtwork a = artwork("a");
    a.resolution = {600, 599.5};
    a.variants = {"Vinyl", "Limited Edition"};
    RemoteArtwork narrow = artwork("b", RemoteType::Other);
    narrow.resolution = {0, 700};
    Box b({a, narrow});
    CHECK_EQ(b.model->view().info, "1 of 2 \xC2\xB7 Front (Vinyl, Limited Edition) \xC2\xB7 S");
    b.arrives("A");                                                // its true size, not the service's
    CHECK_EQ(b.model->view().info, "1 of 2 \xC2\xB7 Front (Vinyl, Limited Edition) \xC2\xB7 100 x 80 \xC2\xB7 S");
    b.model->step(1);
    CHECK_EQ(b.model->view().info, "2 of 2 \xC2\xB7 Other \xC2\xB7 S");
    b.model->step(1);
    CHECK_EQ(b.model->view().info.substr(0, 6), "1 of 2");
    b.model->step(-1);
    CHECK_EQ(b.model->view().info.substr(0, 6), "2 of 2");
    CHECK(!Box({a}).model->view().canStep);
}

TEST(filters) {
    Box b({artwork("a"), artwork("i", RemoteType::Icon), artwork("b", RemoteType::Booklet), artwork("c", RemoteType::Artist), artwork("d", RemoteType::Artist)});
    const auto labels = [&] {
        std::string s;
        for (const auto& f : b.model->filters()) s += (f.selected ? "<" : "[") + f.label + (f.selected ? ">" : "]");
        return s;
    };
    CHECK_EQ(labels(), "<All (5)>[Front (1)][Booklet (1)][Artist (2)][Icon (1)]");
    b.window->look();
    b.model->showFilter(3);
    CHECK_EQ(labels(), "[All (5)][Front (1)][Booklet (1)]<Artist (2)>[Icon (1)]");
    CHECK_EQ(b.window->look(), "filters ");
    CHECK_EQ(b.model->view().info, "1 of 2 \xC2\xB7 Artist \xC2\xB7 S");
    CHECK_EQ(b.last(), "full/c");
    b.model->step(-1);
    CHECK_EQ(b.last(), "full/d");
    b.model->showFilter(2);
    CHECK(!b.model->view().canStep);
    b.model->showFilter(5);                                        // there is none
    CHECK_EQ(b.model->view().info, "1 of 1 \xC2\xB7 Booklet \xC2\xB7 S");
    b.model->showFilter(4);
    CHECK_EQ(b.model->view().info, "1 of 1 \xC2\xB7 Icon \xC2\xB7 S");
    b.model->showFilter(0);
    CHECK_EQ(b.model->view().info, "1 of 5 \xC2\xB7 Front \xC2\xB7 S");
}

TEST(keys) {
    Box b({artwork("a"), artwork("b", RemoteType::Back)});
    CHECK(b.model->key(Box::key(Key::Space, " ")));
    CHECK_EQ(b.says(), "none loading [x]off Save Selected off");
    b.arrives("A");
    CHECK(b.model->key(Box::key(Key::Space, " ")));
    CHECK_EQ(b.says(), "A [ ] Save Selected off");
    CHECK(b.model->key(Box::key(Key::Space, " ")));
    CHECK_EQ(b.says(), "A [x] Save Selected (1)");
    CHECK(b.model->key(Box::key(Key::Right)));
    CHECK_EQ(b.last(), "full/b");
    CHECK(b.model->key(Box::key(Key::Left)));
    CHECK_EQ(b.model->view().info.substr(0, 1), "1");
    CHECK(b.model->key(Box::key(Key::Character, "3")));
    CHECK_EQ(b.model->view().info, "1 of 1 \xC2\xB7 Back \xC2\xB7 S");
    CHECK(b.model->key(Box::key(Key::Character, "9")));            // no such filter, but not passed on
    CHECK_EQ(b.model->view().info, "1 of 1 \xC2\xB7 Back \xC2\xB7 S");
    for (const KeyInput& other : {Box::key(Key::Character, "0"), Box::key(Key::Character, "a"), Box::key(Key::Character, "\xC3\xA9"), Box::key(Key::Up), Box::key(Key::Return)}) CHECK(!b.model->key(other));
}

// One of each type: another of the same type takes its place.
TEST(ticks) {
    Box b({artwork("a"), artwork("a2"), artwork("b", RemoteType::Back)});
    b.arrives("A");
    b.model->step(1);
    CHECK_EQ(b.says(), "none loading [x]off Save Selected off");
    b.arrives("A2");
    b.model->setTicked(true);
    CHECK_EQ(b.says(), "A2 [x] Save Selected (1)");
    b.model->step(1);
    b.arrives("B");
    b.model->setTicked(true);
    CHECK_EQ(b.says(), "B [x] Save Selected (2)");
    b.model->step(1);
    CHECK_EQ(b.says(), "A [ ] Save Selected (2)");                 // known
    CHECK_EQ(b.asked(), 3u);
    b.model->confirm();
    CHECK_EQ(b.window->look(), "filters close full/a2=A2 full/b=B ");
}

TEST(inTheOrderOfTheTypes) {
    Box b({artwork("o", RemoteType::Other), artwork("b", RemoteType::Booklet), artwork("a")});
    b.arrives("O");
    for (const char* body : {"B", "A"}) {
        b.model->step(1);
        b.arrives(body);
        b.model->setTicked(true);
    }
    b.model->confirm();
    CHECK_EQ(b.window->look(), "filters close full/a=A full/b=B full/o=O ");
}

TEST(aTickWhileItLoads) {
    Box b({artwork("a"), artwork("b")});
    b.arrives("A");
    b.model->setTicked(false);
    b.model->step(1);
    CHECK_EQ(b.says(), "none loading [ ]off Save Selected off");   // the one before is gone at once
    b.model->setTicked(true);
    CHECK_EQ(b.says(), "none loading [ ]off Save Selected off");   // nothing to tick yet
    b.arrives("B");
    b.model->setTicked(true);
    CHECK_EQ(b.says(), "B [x] Save Selected (1)");
    CHECK_EQ(b.chosen(), "full/b=B ");
}

TEST(theFirstTickFollowsTheScreen) {
    Box b({artwork("a"), artwork("b")});
    CHECK_EQ(b.says(), "none loading [x]off Save Selected off");   // ticked, but not saved before it has come
    CHECK_EQ(b.chosen(), "");
    b.model->retry();
    b.arrives("A");
    CHECK_EQ(b.chosen(), "full/a=A ");
    b.model->step(1);
    CHECK_EQ(b.says(), "none loading [x]off Save Selected off");   // A isn't saved while B loads
    b.arrives("");
    b.arrives("");
    CHECK_EQ(b.says(), "none 'Failed to load image' [x]off Save Selected off");   // nor if B fails
    CHECK_EQ(b.chosen(), "");
    b.model->retry();
    b.arrives("B");
    CHECK_EQ(b.says(), "B [x] Save Selected (1)");
    CHECK_EQ(b.chosen(), "full/b=B ");
}

TEST(aTickByHandStays) {
    Box b({artwork("a"), artwork("b")});
    b.arrives("A");
    b.model->setTicked(false);
    b.model->setTicked(true);
    b.model->step(1);
    CHECK_EQ(b.says(), "none loading [ ]off Save Selected (1)");   // A can be saved meanwhile
    b.arrives("B");
    CHECK_EQ(b.says(), "B [ ] Save Selected (1)");
    CHECK_EQ(b.chosen(), "full/a=A ");
    b.model->setTicked(true);
    CHECK_EQ(b.chosen(), "full/b=B ");
    b.model->setTicked(false);
    CHECK_EQ(b.says(), "B [ ] Save Selected off");
    CHECK_EQ(b.chosen(), "");
}

TEST(oneOfEachType) {
    Box b({artwork("front"), artwork("back", RemoteType::Back)});
    b.window->bytesEach = LightboxModel::kMostBytes + 1;           // none is kept, so it loads again
    b.arrives("F");
    b.model->step(1);
    b.arrives("K");
    CHECK_EQ(b.says(), "K [ ] Save Selected (1)");                 // looking at another type doesn't tick it
    b.model->setTicked(true);
    CHECK_EQ(b.says(), "K [x] Save Selected (2)");
    CHECK_EQ(b.chosen(), "full/front=F full/back=K ");
    b.model->step(1);
    CHECK_EQ(b.says(), "F [x] Save Selected (2)");                 // a ticked one is there all the same
    CHECK_EQ(b.chosen(), "full/front=F full/back=K ");
    b.model->showFilter(2);                                        // the ticks don't depend on what is shown
    CHECK_EQ(b.says(), "K [x] Save Selected (2)");
    CHECK_EQ(b.chosen(), "full/front=F full/back=K ");
    CHECK_EQ(b.asked(), 2u);
}

// By the time the user is back, the service may give only the small one.
TEST(aTickedWholeOneStays) {
    Box b({artwork("a"), artwork("b", RemoteType::Back)});
    b.window->bytesEach = LightboxModel::kMostBytes + 1;           // none is kept
    b.arrives("A");
    b.model->setTicked(true);
    b.model->step(1);
    b.arrives("B");
    b.model->setTicked(true);
    b.model->step(1);
    b.arrives("A", 503);
    b.arrives("small");
    CHECK_EQ(b.says(), "A [x] Save Selected (2)");
    CHECK_EQ(b.model->view().info, "1 of 2 \xC2\xB7 Front \xC2\xB7 100 x 80 \xC2\xB7 S");
    CHECK_EQ(b.chosen(), "full/a=A full/b=B ");
}

// One that stands in is asked for again, and is saved until the whole one comes.
TEST(aTickedSmallOneIsReplaced) {
    Box b({artwork("a"), artwork("b", RemoteType::Back)});
    b.arrives("A", 503);
    b.arrives("small");
    b.model->setTicked(true);
    b.model->step(1);
    b.model->step(1);
    CHECK_EQ(b.says(), "none loading [x]off Save Selected (1)");
    CHECK_EQ(b.chosen(), "full/a=small ");
    b.model->retry();
    b.arrives("A");
    CHECK_EQ(b.chosen(), "full/a=A ");
}

TEST(oneThatNeverCame) {
    Box b({artwork("a"), artwork("a2"), artwork("b", RemoteType::Back)});
    b.model->step(-1);
    b.arrives("B");
    CHECK_EQ(b.says(), "B [ ] Save Selected off");
    b.model->confirm();
    CHECK_EQ(b.window->look(), "filters ");                        // still open
    b.model->setTicked(true);
    CHECK_EQ(b.says(), "B [x] Save Selected (1)");
    b.model->confirm();
    CHECK_EQ(b.window->look(), "close full/b=B ");
}

TEST(errors) {
    Box b({artwork("a")});
    b.arrives("");
    CHECK_EQ(b.last(), "small/a");
    CHECK_EQ(b.says(), "none loading [x]off Save Selected off");
    b.arrives("");
    CHECK_EQ(b.says(), "none 'Failed to load image' [x]off Save Selected off");
    CHECK_EQ(b.asked(), 2u);
    b.model->setTicked(false);                                     // nothing without a picture
    CHECK_EQ(b.says(), "none 'Failed to load image' [x]off Save Selected off");
    b.model->retry();
    CHECK_EQ(b.last(), "full/a");
    CHECK_EQ(b.says(), "none loading [x]off Save Selected off");
    b.arrives("broken");
    CHECK_EQ(b.last(), "small/a");
    b.arrives("broken");
    CHECK_EQ(b.says(), "none 'Invalid image data' [x]off Save Selected off");
    b.model->retry();
    b.arrives("");
    b.arrives("a");
    CHECK_EQ(b.says(), "a [x] Save Selected (1)");
}

TEST(missingLinks) {
    RemoteArtwork thumb = artwork("a"), full = artwork("b"), none = artwork("c");
    thumb.fullUrl = none.fullUrl = none.thumbnailUrl = full.thumbnailUrl = std::nullopt;
    thumb.type = RemoteType::Back;
    Box b({thumb, full, none});
    CHECK_EQ(b.last(), "small/a");
    b.arrives("");
    CHECK_EQ(b.asked(), 1u);                                       // not the same once more by itself
    b.model->retry();
    CHECK_EQ(b.last(), "small/a");
    b.arrives("A");
    CHECK_EQ(b.says(), "A [x] Save Selected (1)");                 // though it isn't equal to itself
    CHECK_EQ(b.chosen(), "no link=A ");
    b.model->step(1);
    CHECK_EQ(b.last(), "full/b");
    b.arrives("");
    CHECK_EQ(b.asked(), 3u);                                       // there is no small one
    CHECK_EQ(b.says(), "none 'Failed to load image' [ ]off Save Selected (1)");
    b.model->retry();
    b.arrives("B");
    b.model->step(1);
    CHECK_EQ(b.asked(), 4u);
    CHECK_EQ(b.says(), "none 'No image URL available' [ ]off Save Selected (1)");
    b.model->setTicked(true);
    CHECK_EQ(b.chosen(), "no link=A ");
}

// Largest first, and the small one last.
TEST(aSmallOneStandsIn) {
    RemoteArtwork a = artwork("a");
    a.largerUrls = {"huge/a"};
    Box b({a, artwork("b", RemoteType::Back)});
    CHECK_EQ(b.last(), "huge/a");
    b.arrives("A", 403);
    CHECK_EQ(b.last(), "full/a");
    b.arrives("A", 404);
    CHECK_EQ(b.last(), "small/a");
    b.arrives("a");
    CHECK_EQ(b.model->view().info, "Only a small preview could be loaded (100 x 80)");
    CHECK_EQ(b.says(), "a [x] Save Selected (1)");
    b.model->step(1);
    b.model->step(1);                                              // the whole one may come this time
    CHECK_EQ(b.last(), "huge/a");
    CHECK_EQ(b.model->view().info, "1 of 2 \xC2\xB7 Front \xC2\xB7 S");
    b.arrives("A", 403);
    b.arrives("A");
    CHECK_EQ(b.model->view().info, "1 of 2 \xC2\xB7 Front \xC2\xB7 100 x 80 \xC2\xB7 S");
    CHECK_EQ(b.chosen(), "full/a=A ");
    const std::size_t asked = b.asked();
    b.model->step(1);
    b.model->step(1);                                              // and is kept, though the largest wasn't there
    CHECK_EQ(b.asked(), asked + 1);
    CHECK_EQ(b.says(), "A [x] Save Selected (1)");
}

TEST(whatThePlatformCannotDecode) {
    Box b({artwork("a")});
    b.arrives("undecodable");
    CHECK_EQ(b.says(), "none 'Invalid image data' [x]off Save Selected off");
}

// The files count too.
TEST(largeFilesAreNotKept) {
    Box b({artwork("a"), artwork("b", RemoteType::Back)});
    b.window->bytesEach = LightboxModel::kMostBytes - 10;
    b.arrives("A");
    b.model->step(1);
    b.arrives("B");
    b.model->step(1);                                              // ticked, so it is still there
    b.model->step(1);
    CHECK_EQ(b.asked(), 3u);
    CHECK_EQ(b.last(), "full/b");
}

TEST(quickSteps) {
    Box b({artwork("a"), artwork("b"), artwork("c")});
    b.model->step(1);
    CHECK_EQ(b.asked(), 2u);
    b.http->deliver();                                             // the first, which was cancelled
    b.executor->runMain();
    CHECK_EQ(b.says(), "none loading [x]off Save Selected off");
    b.arrives("B");
    CHECK_EQ(b.says(), "B [x] Save Selected (1)");
    b.model->step(1);
    b.model->step(-1);                                             // known
    CHECK_EQ(b.says(), "B [x] Save Selected (1)");
    b.arrives("C");
    CHECK_EQ(b.says(), "B [x] Save Selected (1)");
    b.model->step(1);
    CHECK_EQ(b.asked(), 4u);                                       // what was under way for it was cancelled
}

// A client may take its time to tell that a download was cancelled. By then the picture may be shown and loading again.
TEST(cancelledOnesEndLate) {
    Box b({artwork("a"), artwork("b", RemoteType::Back)});
    b.model->step(1);
    b.executor->runMain();
    CHECK_EQ(b.says(), "none loading [ ]off Save Selected off");
    b.model->step(1);
    CHECK_EQ(b.asked(), 3u);
    for (int i = 0; i < 2; ++i) {
        b.http->deliver();
        b.executor->runMain();
        CHECK_EQ(b.says(), "none loading [x]off Save Selected off");
        CHECK_EQ(b.last(), "full/a");
    }
    b.arrives("A");
    CHECK_EQ(b.says(), "A [x] Save Selected (1)");
    CHECK_EQ(b.chosen(), "full/a=A ");
}

// It had come, and only waited for the main thread.
TEST(cancelledAfterItCame) {
    Box b({artwork("a"), artwork("b")});
    b.http->setAnswer([](const HttpRequest&) -> Result<HttpResponse> { return FakeHttp::text(200, "A"); });
    b.http->deliver();
    b.model->step(1);
    b.executor->runMain();
    CHECK_EQ(b.says(), "none loading [x]off Save Selected off");
    b.arrives("B");
    CHECK_EQ(b.says(), "B [x] Save Selected (1)");
}

TEST(whatIsKept) {
    std::vector<RemoteArtwork> many;
    for (int i = 0; i < 12; ++i) many.push_back(artwork(std::to_string(i)));
    Box b(many);
    b.arrives("x");
    for (int i = 1; i < 11; ++i) {
        b.model->step(1);
        b.arrives("x");
    }
    CHECK_EQ(b.asked(), 11u);
    b.model->step(-1);
    CHECK_EQ(b.asked(), 11u);
    b.model->step(1);
    b.model->step(1);
    b.arrives("x");
    b.model->step(1);                                              // the first again: ten newer ones have come
    CHECK_EQ(b.asked(), 13u);

    Box large(many);
    large.window->bytesEach = 40 * 1024 * 1024;                    // two of these
    large.arrives("x");
    for (int i = 0; i < 2; ++i) {
        large.model->step(1);
        large.arrives("x");
    }
    large.model->step(-1);
    CHECK_EQ(large.asked(), 3u);
    large.model->step(-1);
    CHECK_EQ(large.asked(), 4u);
}

TEST(closing) {
    Box b({artwork("a")});
    b.model->cancel();
    CHECK_EQ(b.window->look(), "filters close cancelled ");
    const std::weak_ptr<LightboxModel> model = b.model;
    b.model.reset();
    CHECK(!model.expired());
    b.arrives("A");
    CHECK(model.expired());
    CHECK_EQ(b.asked(), 1u);                                       // the small one isn't wanted
}

TEST(closedByItsTitleBar) {
    Box b({artwork("a")});
    b.model->windowClosed();
    b.model->windowClosed();
    CHECK_EQ(b.window->look(), "filters cancelled ");
    b.arrives("");                                                 // cancelled too, so nothing more is asked for
    CHECK_EQ(b.asked(), 1u);
}

RemoteArtwork matched(const std::string& name, MatchLevel level, RemoteType type = RemoteType::Front) {
    RemoteArtwork a = artwork(name, type);
    a.match = {level, "why " + name};
    return a;
}

TEST(otherAlbums) {
    const auto labels = [](Box& b) {
        std::string s;
        for (const auto& f : b.model->filters()) s += (f.selected ? "<" : "[") + f.label + (f.selected ? ">" : "]");
        return s;
    };
    Box b({matched("a", MatchLevel::Likely), matched("b", MatchLevel::Possible), matched("w", MatchLevel::Wrong), matched("back", MatchLevel::Wrong, RemoteType::Back)}, 1);
    CHECK_EQ(b.model->view().reason, "why b");
    CHECK_EQ(b.model->view().others, "Show other albums (2)");
    CHECK_EQ(labels(b), "<All (2)>[Front (2)]");
    CHECK(b.model->view().info.starts_with("2 of 2"));
    b.model->step(1);
    CHECK_EQ(b.last(), "full/a");                                  // round, without the others
    b.model->step(1);
    b.arrives("B");
    b.window->look();
    const std::size_t asked = b.asked();
    b.model->showOthers();
    CHECK_EQ(b.asked(), asked);                                    // still the same picture
    CHECK_EQ(b.window->look(), "filters ");
    CHECK_EQ(b.says(), "B [x] Save Selected (1)");
    CHECK(b.model->view().info.starts_with("2 of 4"));
    CHECK_EQ(b.model->view().others, "");
    CHECK_EQ(labels(b), "<All (4)>[Front (3)][Back (1)]");
    b.model->step(1);
    CHECK_EQ(b.last(), "full/w");
    CHECK_EQ(b.model->view().reason, "why w");
}

TEST(otherAlbumsWithinAFilter) {
    Box b({matched("a", MatchLevel::Likely), matched("w", MatchLevel::Wrong), matched("back", MatchLevel::Wrong, RemoteType::Back)});
    b.model->showFilter(1);
    CHECK(!b.model->view().canStep);
    b.model->showOthers();
    CHECK(b.model->view().canStep);
    CHECK(b.model->view().info.starts_with("1 of 2"));
}

// All are of other albums, or it opens with one.
TEST(openedWithAnotherAlbum) {
    Box b({matched("v", MatchLevel::Wrong), matched("w", MatchLevel::Wrong)}, 1);
    CHECK_EQ(b.model->view().others, "");
    CHECK(b.model->view().info.starts_with("2 of 2"));
    CHECK_EQ(b.last(), "full/w");
}

}  // namespace
