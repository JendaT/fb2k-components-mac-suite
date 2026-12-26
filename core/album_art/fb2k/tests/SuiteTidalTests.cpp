#include "HostFakes.h"
#include "album_art/HostGate.h"
#include "album_art/fb2k/SuiteTidal.h"

namespace {

struct Running : jl_source_task {
    int cancelled = 0;
    void cancel() override { ++cancelled; }
};

// The suite's Tidal component. The test ends what it was asked for.
struct Component : jl_source_provider {
    bool installed = true, throws = false;
    jl_source_state state = jl_state_ready;
    Strings asked;
    std::vector<jl_search_sink::ptr> sinks;
    std::vector<jl_resolve_notify::ptr> notifies;
    std::vector<service_ptr_t<service_impl_t<Running>>> tasks;

    jl_source_task::ptr begin(std::string what) {
        if (throws) throw 5;
        asked.push_back(std::move(what));
        tasks.push_back(new service_impl_t<Running>());
        return tasks.back();
    }
    GUID get_guid() override { return installed ? kSuiteTidalGuid : GUID{}; }
    void get_name(pfc::string_base& out) override { out = "TIDAL"; }
    uint32_t get_capabilities() override { return 0; }
    uint32_t get_kinds() override { return 0; }
    jl_context natural_context(jl_entity_kind) override { return jl_context_list; }
    uint32_t debounce_ms() override { return 0; }
    uint32_t search_deadline_ms() override { return 0; }
    uint32_t resolve_deadline_ms() override { return 0; }
    jl_source_state get_state(pfc::string_base&) override { if (throws) throw 5; return state; }
    void open_settings() override {}
    jl_source_task::ptr search(const jl_search_query& q, jl_search_sink::ptr sink) override {
        const auto task = begin(std::to_string(q.kinds) + "/" + std::to_string(q.limit) + " " + q.text);
        sinks.push_back(sink);
        return task;
    }
    jl_source_task::ptr resolve(const jl_entity_ref* refs, size_t count, jl_resolve_notify::ptr notify) override {
        const auto task = begin(std::string(jl_kind_name(refs[0].kind)) + " " + refs[0].id + " of " + std::to_string(count));
        notifies.push_back(notify);
        return task;
    }

    static jl_entity_view row(const char* id, const char* title) {
        jl_entity_view v{};
        v.kind = jl_kind_album;
        v.id = id;
        v.title = title;
        v.subtitle = "Band";
        v.artwork = "https://resources.tidal.com/images/ab/cd/320x320.jpg";
        return v;                                                  // the other texts are null, which no component may send
    }
    void found(std::vector<jl_entity_view> rows) { sinks.back()->on_page(jl_kind_album, rows.data(), rows.size(), jl_total_unknown); }
    void done(jl_source_status status = jl_source_ok, const char* message = "") { sinks.back()->on_done(status, message); executor().runAll(); }
};

struct Bench : World {
    Bench() {
        component.installed = true;
        component.throws = false;
        component.state = jl_state_ready;
        component.asked.clear();
        component.sinks.clear();
        component.notifies.clear();
        component.tasks.clear();
        track.artist = track.albumArtist = "Band";
        track.album = "Record (Deluxe Edition)";
    }
    void search(Millis budget = Millis(35000)) {
        source->search(track, budget, [this](std::vector<RemoteArtwork> artwork, std::optional<SourceError> error) {
            said = "found";
            for (const RemoteArtwork& a : artwork) said += " " + a.claim.id;
            if (error) said += ", " + std::to_string(static_cast<int>(error->code));
            ++ends;
        });
    }
    void tracks() {
        source->tracks("7", [this](std::optional<TrackList> list, std::optional<SourceError> error) {
            said = list ? "tracks" : "unknown";
            if (list) for (const TrackFact& t : *list) said += " " + std::to_string(t.disc) + "." + std::to_string(t.number) + " " + t.title + " " + std::to_string(static_cast<int>(t.seconds));
            if (error) said += ", " + std::to_string(static_cast<int>(error->code));
            ++ends;
        });
    }
    void searched() {
        track.album = "Record";
        search();
        component.found({Component::row("7", "Record")});
        component.done();
    }
    void resolved(std::initializer_list<const char*> paths, jl_source_status status = jl_source_ok, const char* message = "") {
        metadb_handle_list handles;
        for (const char* path : paths) handles.add_item(database.at_(path, 0));
        component.notifies.back()->on_resolved(status, handles, message);
        executor().runAll();
    }
    Component& component = service<Component, jl_source_provider>();
    std::shared_ptr<SuiteTidal> source = std::make_shared<SuiteTidal>(std::shared_ptr<Clock>(std::shared_ptr<void>(), &executor().clock()));
    TrackInfo track;
    std::string said;
    int ends = 0;
};

}  // namespace

TEST(itsStates) {
    host();
    Bench b;
    CHECK(SuiteTidal::installed() && b.source->configured());
    CHECK(suiteTidalState(true) == TidalState::Ready);
    b.component.state = jl_state_signed_out;
    CHECK(SuiteTidal::installed() && !b.source->configured());
    b.component.throws = true;
    CHECK(suiteTidalState(true) == TidalState::Offline);
    b.component.installed = false;
    CHECK(!SuiteTidal::installed());
    CHECK(suiteTidalState(true) == TidalState::DeveloperAccount);
}

TEST(aSecondSearchWithoutTheEdition) {
    host();
    Bench b;
    b.search();
    CHECK_EQ(b.component.asked, (Strings{"2/10 Band Record (Deluxe Edition)"}));
    b.component.found({Component::row("1", "Record")});
    b.component.sinks.back()->on_done(jl_source_ok, "");
    CHECK_EQ(b.component.asked.size(), 1u);                        // not inside the component's call
    executor().runAll();
    CHECK_EQ(b.component.asked.back(), "2/10 Band record");
    CHECK_EQ(b.ends, 0);
    b.component.found({Component::row("1", "Record"), Component::row("2", "Record (Live)")});
    b.component.done();
    CHECK_EQ(b.said, "found 1 2");
    CHECK_EQ(b.component.asked.size(), 2u);

    b.search();                                                    // the edition is there
    b.component.found({Component::row("3", "Record (Deluxe)")});
    b.component.done();
    CHECK_EQ(b.said, "found 3");
    CHECK_EQ(b.component.asked.size(), 3u);

    b.search();                                                    // an error is no reason to ask again
    b.component.done(jl_source_rate_limited);
    CHECK_EQ(b.said, "found, 1004");
    CHECK_EQ(b.component.asked.size(), 4u);
    CHECK_EQ(b.ends, 3);
    for (const auto& task : b.component.tasks) CHECK_EQ(task->cancelled, 0);
}

TEST(theTracks) {
    host();
    Bench b;
    b.database.knows("tidal://1", 0, {{"TITLE", "One"}, {"TRACKNUMBER", "1"}});
    b.database.knows("tidal://2", 0, {{"TITLE", "Two"}, {"TRACKNUMBER", "1"}, {"DISCNUMBER", "2"}});
    b.searched();
    b.tracks();
    CHECK_EQ(b.component.asked.back(), "album 7 of 1");
    b.resolved({"tidal://1", "tidal://2"});
    CHECK_EQ(b.said, "tracks 1.1 One 60 2.1 Two 60");

    b.tracks();
    b.resolved({"tidal://1", "tidal://unread"});
    CHECK_EQ(b.said, "unknown");
    b.tracks();
    b.resolved({"tidal://1"}, jl_source_ok, "1 track could not be resolved");
    CHECK_EQ(b.said, "unknown");
    b.tracks();
    b.resolved({});
    CHECK_EQ(b.said, "unknown");
    b.tracks();
    b.resolved({}, jl_source_signed_out);
    CHECK_EQ(b.said, "unknown, 1007");
}

TEST(itsTime) {
    host();
    Bench b;
    b.search();
    b.component.found({Component::row("1", "Record")});
    b.component.done();
    executor().advance(Millis(19999));
    CHECK_EQ(b.ends, 0);
    executor().advance(Millis(1));                                 // both searches together
    CHECK_EQ(b.said, "found 1, 1002");
    CHECK_EQ(b.component.tasks.back()->cancelled, 1);
    b.component.done();                                            // too late
    CHECK_EQ(b.ends, 1);

    b.search(Millis(5000));
    executor().advance(Millis(5000));
    CHECK_EQ(b.said, "found, 1002");

    b.searched();
    b.tracks();
    executor().advance(Millis(34999));
    CHECK_EQ(b.said, "found 7");
    executor().advance(Millis(1));                                 // of the 35 s for all
    CHECK_EQ(b.said, "unknown, 1002");
    CHECK_EQ(b.component.tasks.back()->cancelled, 1);
    const std::size_t asked = b.component.asked.size();
    b.tracks();
    CHECK_EQ(b.said, "unknown, 1002");
    CHECK_EQ(b.component.asked.size(), asked);
}

TEST(aComponentThatThrows) {
    host();
    Bench b;
    b.searched();
    b.component.throws = true;
    b.tracks();
    CHECK_EQ(b.said, "unknown, 1003");
    b.search();
    CHECK_EQ(b.said, "found, 1003");
    b.component.throws = b.component.installed = false;            // it went
    b.said.clear();
    b.search();
    CHECK_EQ(b.said, "found, 1003");
}

TEST(cancelled) {
    host();
    Bench b;
    b.search();
    b.source->cancel();
    CHECK_EQ(b.component.tasks.back()->cancelled, 1);
    b.component.done(jl_source_cancelled);
    b.search();
    b.component.sinks.back()->on_done(jl_source_ok, "");           // its answer is on the way
    b.source->cancel();
    executor().runAll();
    b.search();
    b.source.reset();
    CHECK_EQ(b.component.tasks.back()->cancelled, 1);
    b.component.done();
    CHECK_EQ(b.ends, 0);
}

// The last: the shutdown gate stays closed.
TEST(theQuit) {
    host();
    Bench b;
    b.track.album = "Record";                                      // one answer ends it
    b.search();
    b.component.sinks.back()->on_done(jl_source_ok, "");
    Bench c;
    c.search();
    hostShutdownGate().beginShutdown();
    executor().runAll();
    SuiteTidal::quit();
    CHECK_EQ(c.component.tasks.back()->cancelled, 1);
    c.component.done();
    const std::size_t asked = c.component.asked.size();
    c.search();
    c.tracks();
    CHECK_EQ(c.component.asked.size(), asked);
    CHECK_EQ(b.ends + c.ends, 0);
}
