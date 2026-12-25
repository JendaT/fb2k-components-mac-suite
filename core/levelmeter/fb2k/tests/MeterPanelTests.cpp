//
//  MeterPanelTests.cpp
//  core/levelmeter
//
//  A panel in a stand-in for foobar2000: when it holds a stream, what it
//  hears about, and what its menu commands do.
//

#include "fb2k/tests/FakeHost.h"
#include "common/tests/Check.h"
#include "levelmeter/fb2k/MeterIds.h"
#include "levelmeter/fb2k/MeterPanel.h"

using namespace jl;
using namespace jl::levelmeter;

namespace {

struct CountedStream : FakeStream {
    inline static int alive = 0;
    CountedStream() { ++alive; }
    ~CountedStream() { --alive; }
};
struct CountingManager : visualisation_manager {
    void create_stream(service_ptr_t<visualisation_stream> &out, unsigned) override { out = new service_impl_t<CountedStream>(); }
};
struct Pages : ui_control {
    inline static std::vector<GUID> shown;
    bool is_visible() override { return true; }
    void activate() override {}
    void hide() override {}
    fb2k::hicon_t get_main_icon() override { return nullptr; }
    fb2k::hicon_t load_main_icon(unsigned, unsigned) override { return nullptr; }
    void show_preferences(const GUID &page) override { shown.push_back(page); }
    bool override_status_text_create(service_ptr_t<ui_status_text_override> &) override { return false; }
};

void start() {
    static const bool once = [] {
        auto &services = host().services;
        for (auto &s : services) if (s.first == visualisation_manager::class_guid) s.second = new service_impl_t<CountingManager>();
        services.emplace_back(ui_control::class_guid, new service_impl_t<Pages>());
        return true;
    }();
    (void)once;
    host().store->ints.clear();
    Pages::shown.clear();
    FakeStream::time = 10;
}

// A service the component registered, as foobar2000 would find it.
template <class T> service_ptr_t<T> registered() {
    service_ptr_t<T> out;
    int found = 0;
    for (service_factory_base *f = service_factory_base::__internal__list; f; f = f->__internal__next) {
        if (f->get_class_guid() != T::class_guid) continue;
        service_ptr_t<service_base> made;
        f->instance_create(made);
        out = static_cast<T *>(made.get_ptr());
        ++found;
    }
    CHECK_EQ(found, 1);
    return out;
}

struct Watched {
    int settingsChanged = 0, shown = 0, stopped = 0;
    Snapshot last;
    MeterPanel panel{ { .settingsChanged = [this] { ++settingsChanged; },
                        .show = [this](const Snapshot &s) { ++shown; last = s; },
                        .stopTimer = [this] { ++stopped; } } };
    double now = 0;

    // A beat of the timer with new sound.
    void beat(bool visible = true) {
        FakeStream::time += 0.02;
        now += 0.02;
        panel.tick(now, visible);
    }
};

} // namespace

TEST(sound_reaches_the_window) {
    start();
    Watched w;
    w.panel.open();
    CHECK_EQ(w.settingsChanged, 1);
    CHECK_EQ(w.shown, 1);
    CHECK(w.panel.start(0));
    CHECK_EQ(CountedStream::alive, 0);
    w.beat();
    CHECK_EQ(CountedStream::alive, 1);
    CHECK_EQ(w.shown, 2);
    CHECK(w.last.active && w.last.ch[0].maxDb > 0);
    w.beat(false);                                   // covered: it measures but shows nothing
    CHECK_EQ(w.shown, 2);
}

TEST(a_hidden_panel_gives_its_stream_back) {
    start();
    {
        Watched w;
        w.panel.open();
        w.beat();
        CHECK_EQ(CountedStream::alive, 1);
        w.panel.hide();
        CHECK_EQ(CountedStream::alive, 0);
        w.beat();
        CHECK_EQ(CountedStream::alive, 1);
    }
    CHECK_EQ(CountedStream::alive, 0);
}

TEST(clicks) {
    start();
    Watched w;
    w.panel.open();
    w.beat();
    CHECK(w.last.ch[0].maxDb > 0);
    const int shown = w.shown;
    CHECK(!w.panel.click(HitArea::None));
    CHECK_EQ(w.shown, shown);
    CHECK(w.panel.click(HitArea::Peaks));
    CHECK_EQ(w.shown, shown + 1);
    CHECK_EQ(w.last.ch[0].maxDb, kFloorDb);
}

TEST(menu_commands) {
    start();
    Watched w, other;
    w.panel.open();
    other.panel.open();
    w.beat();
    const auto choose = [&](MenuCommand c) { w.panel.choose((int)c); };
    choose(MenuCommand::ResetLoudness);
    CHECK_EQ(w.last.truePeakMaxDb, kFloorDb);
    CHECK(w.last.ch[0].maxDb > 0);
    choose(MenuCommand::ResetPeaks);
    CHECK_EQ(w.last.ch[0].maxDb, kFloorDb);
    CHECK_EQ(w.settingsChanged, 1);

    choose(MenuCommand::Analog);
    CHECK_EQ(host().store->ints["foo_jl_levelmeter.style"], 1);
    CHECK_EQ(w.settingsChanged, 2);
    CHECK_EQ(other.settingsChanged, 2);              // every panel follows
    choose(MenuCommand::Digital);
    CHECK_EQ(host().store->ints["foo_jl_levelmeter.style"], 0);
    CHECK_EQ(w.settingsChanged, 3);

    CHECK(Pages::shown.empty());
    choose(MenuCommand::Preferences);
    CHECK_EQ(Pages::shown.size(), 1u);
    CHECK(Pages::shown.at(0) == kPreferencesPageId);
    CHECK_EQ(w.settingsChanged, 3);
}

TEST(a_new_track_resets_what_the_settings_say) {
    start();
    const auto callback = registered<play_callback_static>();
    CHECK_EQ(callback->get_flags(), (unsigned)play_callback::flag_on_playback_new_track);
    Watched w;
    w.panel.open();
    w.beat();
    const int shown = w.shown;
    callback->on_playback_new_track(nullptr);
    CHECK_EQ(w.shown, shown + 1);
    CHECK_EQ(w.last.ch[0].maxDb, kFloorDb);
    w.beat();
    host().store->ints["foo_jl_levelmeter.reset_peaks_on_track"] = 0;
    callback->on_playback_new_track(nullptr);
    CHECK(w.last.ch[0].maxDb > 0);
}

TEST(a_panel_that_is_gone_hears_nothing) {
    start();
    int told = 0;
    {
        MeterPanel p({ .settingsChanged = [&] { ++told; }, .show = [&](const Snapshot &) { ++told; }, .stopTimer = [&] { ++told; } });
        p.open();
    }
    told = 0;
    settingsChanged().notify({});
    newTrack().notify();
    CHECK_EQ(told, 0);
}

// The last one: from then on no panel starts.
TEST(quitting_takes_every_stream_back) {
    start();
    Watched a, b;
    a.panel.open();
    b.panel.open();
    a.beat();
    b.beat();
    CHECK_EQ(CountedStream::alive, 2);
    CHECK(!isQuitting());
    registered<initquit>()->on_quit();
    CHECK(isQuitting());
    CHECK_EQ(CountedStream::alive, 0);
    CHECK_EQ(a.stopped, 1);
    CHECK_EQ(b.stopped, 1);
    CHECK(!a.panel.start(1));
    const int shown = a.shown;
    a.beat();                                        // a timer that still fires
    CHECK_EQ(CountedStream::alive, 0);
    CHECK_EQ(a.stopped, 2);
    CHECK_EQ(a.shown, shown);
}
