// The browser's model where threads matter. What it shows and does is in fb2k/tests/BrowserScenarios.h.
#include "ServiceHarness.h"
#include "ThreadExecutor.h"
#include "common/tests/Check.h"
#include "tidal/BrowserModel.h"
#include "tidal/TidalServices.h"

using namespace jl;
using namespace jl::tidal;

namespace {

/// Album 1 has two tracks, album 2 can't be had; answers come on threads of their own.
struct ThreadedHttp final : HttpClient {
    const std::shared_ptr<ThreadExecutor> executor;
    explicit ThreadedHttp(std::shared_ptr<ThreadExecutor> e) : executor(std::move(e)) {}

    void send(HttpRequest request, CancelToken, HttpDone done) override {
        executor->post(Priority::Default, [path = pathOf(request.url), done = std::move(done)] {
            if (path == "/v1/search") return done(json(R"({"albums":{"items":[{"id":1,"title":"A"},{"id":2,"title":"B"}]}})"));
            if (path == "/v1/albums/1/tracks") return done(json(itemsOf(trackItems(11, 2))));
            done(refusal(404));
        });
    }
    Result<HttpResponse> sendAndWait(HttpRequest, const std::function<bool()> &) override { return Error{ErrorKind::Failed, 0, "not asked for"}; }
};

struct NotedPlaylists final : BrowserPlaylists {
    std::vector<std::string> added;
    bool wasOnMain = true;
    std::shared_ptr<Executor> executor;
    void add(const std::vector<std::string> &urls, Then) override {
        added = urls;
        wasOnMain = executor->onMain();
    }
    void addAsNew(const std::string &, const std::vector<std::string> &) override {}
};

struct ListView : BrowserView {
    void panelChanged() override {}
    void columnsChanged() override {}
    void rowsChanged() override {}
    void scrollToTop() override {}
    Point scrollPosition() override { return {}; }
    void scrollTo(Point) override {}
    void reveal(std::int64_t) override {}
    IndexSet selection() override { return {}; }
    void select(const IndexSet &) override {}
    std::int64_t selectedRow() override { return -1; }
    std::string searchWords() override { return words; }
    void leaveSearchField() override {}
    std::string words;
};

/// Its field ends the typing when it is left, as a real one does.
struct FieldView final : ListView {
    BrowserModel *model = nullptr;
    int left = 0;
    void leaveSearchField() override {
        ++left;
        model->endTyping(false);
    }
};

struct Program {
    std::shared_ptr<ThreadExecutor> executor = std::make_shared<ThreadExecutor>();
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    ApiClient api{ApiServices{.http = std::make_shared<ThreadedHttp>(executor),
                              .executor = executor,
                              .clock = clock,
                              .limiter = std::make_shared<RateLimiter>(),
                              .gates = std::make_shared<ApiGates>()}};
    TidalServices services{api, executor, clock, std::make_shared<StreamCache>(), StreamHost{}, [] { return true; }};
    SyncRunner sync{SyncRunnerDeps{.executor = executor, .hasSession = [] { return true; }, .sync = {}, .confirm = {}, .showMessage = {}}};
    std::shared_ptr<NotedPlaylists> playlists = std::make_shared<NotedPlaylists>();
    std::shared_ptr<const char> life = std::make_shared<char>();  // the model's, seen from here
    ListView view;

    Program() {
        playlists->executor = executor;
        api.setSession(testSession("test-access", "1", "US", expiryAfter(3600, clock->wall())));
    }
    std::shared_ptr<BrowserModel> model() {
        return BrowserModel::make({.api = api,
                                   .executor = executor,
                                   .search = services.search,
                                   .streams = services.streams,
                                   .albumTracks = services.albumTracks,
                                   .sync = sync,
                                   .playlists = playlists,
                                   .hasSession = [] { return true; },
                                   .signInDisplay = [] { return 0; },
                                   .copy = {},
                                   .memory = {.load = [] { return SavedSearch{.type = 1, .query = "q"}; }, .save = [held = life](const SavedSearch &) {}}});
    }
};
/// One thread, which the test drives.
struct Panel {
    ServiceHarness h;
    TidalServices services{h.api, h.executor, std::shared_ptr<Clock>(h.executor, &h.executor->clock()), std::make_shared<StreamCache>(), StreamHost{}, h.hasSession()};
    SyncRunner sync{SyncRunnerDeps{.executor = h.executor, .hasSession = h.hasSession(), .sync = {}, .confirm = {}, .showMessage = {}}};
    FieldView view;
    std::shared_ptr<BrowserModel> model = BrowserModel::make({.api = h.api,
                                                              .executor = h.executor,
                                                              .search = services.search,
                                                              .streams = services.streams,
                                                              .albumTracks = services.albumTracks,
                                                              .sync = sync,
                                                              .playlists = std::make_shared<NotedPlaylists>(),
                                                              .hasSession = h.hasSession(),
                                                              .signInDisplay = [] { return 0; },
                                                              .copy = {},
                                                              .memory = {.load = [] { return SavedSearch{}; }, .save = [](const SavedSearch &) {}}});
    Panel() {
        view.model = model.get();
        model->open(view);
    }
    ~Panel() { model->close(); }
    void type(const std::string &words) {
        view.words = words;
        model->type(words);
    }
};
/// Never destroyed: its threads may outlive a test.
Program &program() { return *new Program; }

}

TEST(dropWaitsForTheTracks) {
    const LogCapture log;
    Program &p = program();
    const auto model = p.model();
    model->open(p.view);
    CHECK(p.executor->spinUntil([&] { return model->rowCount() == 2; }));

    CHECK_EQ(model->dragAlbum(0).value_or(""), "1");
    CHECK(!model->dragAlbum(2) && !model->dragAlbum(-1));
    IndexSet rows;
    rows.add({0, 5});
    model->beginDrag(rows);
    CHECK_EQ(model->draggedAlbumLinks(), "tidal://album/1\ntidal://album/2");
    CHECK_EQ(text::join(model->draggedUrls(), " "), "tidal://track/11 tidal://track/12");
    CHECK_EQ(model->panel().status, "1 of 2 dragged album(s) could not be loaded from TIDAL");
    CHECK_EQ(model->draggedUrls().size(), 2u);  // read once for each format and row, asked for once

    model->beginDrag({});
    CHECK_EQ(model->draggedUrls().size(), 0u);
    model->close();
}

TEST(lastAnswerAfterThePanelClosed) {
    Program &p = program();
    auto model = p.model();
    model->open(p.view);
    CHECK(p.executor->spinUntil([&] { return model->rowCount() == 2; }));
    model->run(BrowserCommand::Add, 0);
    model->close();
    model = nullptr;
    CHECK(p.life.use_count() > 1);  // it waits for the tracks
    CHECK(p.executor->spinUntil([&] { return p.life.use_count() == 1; }));
    CHECK_EQ(text::join(p.playlists->added, " "), "tidal://track/11 tidal://track/12");
    CHECK(p.playlists->wasOnMain);
}

TEST(openedAlbum) {
    Panel p;
    p.h.respond([](const std::string &url) -> Result<HttpResponse> {
        if (pathOf(url) == "/v1/albums/1") return json(R"({"id":1,"title":"A","artist":{"name":"N"}})");
        if (pathOf(url) == "/v1/albums/1/tracks") return json(itemsOf(trackItems(11, 2)));
        if (pathOf(url) == "/v1/tracks/12") return json(R"({"id":12,"title":"t12","album":{"id":1,"title":"A"}})");
        return refusal(404);
    });
    p.type("https://tidal.com/browse/track/12");
    p.model->endTyping(true);
    // More is typed before the answer. That the field is left for the track doesn't search for it.
    p.type("more");
    p.h.answerAll();
    CHECK_EQ(p.view.left, 1);
    CHECK_EQ(p.model->rowCount(), std::int64_t(2));
    CHECK_EQ(p.h.sentTo("/v1/search"), 0u);
    // A drag of the album has nothing to ask for.
    CHECK(p.services.albumTracks.cachedTracks("1") != nullptr);
    p.h.pass(5000);
    CHECK_EQ(p.h.sentTo("/v1/search"), 1u);
}

TEST(linkToATrackWithAMalformedCount) {
    Panel p;
    p.h.respond([](const std::string &) { return json(R"({"id":5,"title":"t5","duration":null,"album":{"id":1,"title":"A"}})"); });
    p.type("tidal://track/5");
    p.model->endTyping(true);
    p.h.answerAll();
    CHECK_EQ(p.model->panel().status, "Failed to open TIDAL link: the track has no album");
    CHECK(!p.model->panel().isBusy);
    CHECK_EQ(p.h.sentTo("/v1/albums/1"), 0u);
}
