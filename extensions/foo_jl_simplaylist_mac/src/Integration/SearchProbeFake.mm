//
//  SearchProbeFake.mm
//  foo_simplaylist_mac
//
//  The probe's fake search sources (SearchProbeFake.h, U1-4). Each search is a Run on main: its pages are main-queue
//  hops at the script's times, each one checking whether the run was cancelled or finished meanwhile. A cancel ends
//  the run with on_done(cancelled) a hop later; Late's sends one more page first, as a provider whose page was already
//  queued would, which jl_source_api.h forbids and the host must drop.
//

#include "SearchProbeFake.h"

#if SIMPLAYLIST_PROBE

#include "../../../../shared/jl_source_api.h"

#import <Foundation/Foundation.h>

#include <cstdlib>
#include <cstring>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

namespace simplaylist::search::probe_fake {

namespace {

struct Slot {
    Identity identity;
    Script script;
    Stats stats;
};

Slot g_slots[kSlots];  // main's, but for the identity, set before the host reads it
bool g_registered = false;
bool g_quitting = false;

const char *const kNames[kSlots] = {"Fake A", "Fake B", "Fake C"};

// Minted for the probe; a Release build has none of them.
// {24F800FC-E6DD-4BCD-9646-F4D2F6C14EDA}, {2BFAB4EC-5FC8-49C9-8D9A-E44BD539A07C}, {90EBB00D-C63E-4CD7-AE4E-6AF82FBBA31A}
const GUID kGuids[kSlots] = {
    {0x24f800fc, 0xe6dd, 0x4bcd, {0x96, 0x46, 0xf4, 0xd2, 0xf6, 0xc1, 0x4e, 0xda}},
    {0x2bfab4ec, 0x5fc8, 0x49c9, {0x8d, 0x9a, 0xe4, 0x4b, 0xd5, 0x39, 0xa0, 0x7c}},
    {0x90ebb00d, 0xc63e, 0x4cd7, {0xae, 0x4e, 0x6a, 0xf8, 0x2f, 0xbb, 0xa3, 0x1a}},
};

uint64_t nowNs() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

// At least a hop later, even for 0 ms.
void afterMs(int64_t ms, dispatch_block_t block) {
    if (ms <= 0) {
        dispatch_async(dispatch_get_main_queue(), block);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), block);
}

struct Run {
    size_t slot = 0;
    Script script;
    jl_search_sink::ptr sink;
    uint32_t sent = 0;
    bool cancelled = false;
    bool done = false;
};
using RunPtr = std::shared_ptr<Run>;

void finish(const RunPtr &run, jl_source_status status, const char *message) {
    if (run->done) return;
    run->done = true;
    Stats &stats = g_slots[run->slot].stats;
    stats.dones++;
    if (stats.open > 0) stats.open--;
    jl_search_sink::ptr sink = std::move(run->sink);
    run->sink.release();
    if (g_quitting || sink.is_empty()) return;
    sink->on_done(status, message);
}

void sendPage(const RunPtr &run) {
    const uint32_t rows = run->script.rows;
    std::vector<std::string> ids(rows);
    std::vector<jl_entity_view> views(rows);
    for (uint32_t i = 0; i < rows; i++) {
        ids[i] = "fake-" + std::to_string(run->slot) + "-" + std::to_string((uint64_t)run->sent * rows + i);
        jl_entity_view &view = views[i];
        view = jl_entity_view{};
        view.kind = jl_kind_track;
        view.id = ids[i].c_str();
        view.location = "";
        view.title = "Fake row";
        view.subtitle = kNames[run->slot];
        view.detail = "";
        view.isrc = "";
        view.badge = "";
        view.badge_note = "";
        view.artwork = "";
    }
    run->sent++;
    Stats &stats = g_slots[run->slot].stats;
    stats.pages++;
    if (run->cancelled) stats.pagesAfterCancel++;
    if (g_quitting || run->sink.is_empty()) return;
    jl_search_sink::ptr sink = run->sink;  // on_page may cancel the run, which lets go of run->sink
    sink->on_page(jl_kind_track, views.data(), views.size(), run->script.total);
}

void step(RunPtr run) {
    if (run->done || run->cancelled || g_quitting) return;
    if (run->sent < run->script.pages) {
        sendPage(run);
        if (run->done || run->cancelled) return;  // the page's handling may have cancelled it
        if (run->sent < run->script.pages) {
            afterMs(run->script.gapMs, ^{
                step(run);
            });
            return;
        }
    }
    afterMs(0, ^{
        finish(run, run->cancelled ? jl_source_cancelled : jl_source_ok, "");
    });
}

class FakeTask : public jl_source_task {
public:
    explicit FakeTask(RunPtr run) : m_run(std::move(run)) {}

    void cancel() override {
        RunPtr run = m_run;
        if (!run || run->done || run->cancelled) return;
        run->cancelled = true;
        Stats &stats = g_slots[run->slot].stats;
        stats.cancels++;
        stats.lastCancelNs = nowNs();
        const bool late = run->script.mode == Mode::Late;
        afterMs(0, ^{
            if (late && !run->done && run->sent < run->script.pages) sendPage(run);
            finish(run, jl_source_cancelled, "");
        });
    }

private:
    RunPtr m_run;
};

class NoTask : public jl_source_task {
public:
    void cancel() override {}
};

jl_source_task::ptr startSearch(size_t slot, jl_search_sink::ptr sink) {
    Slot &state = g_slots[slot];
    state.stats.searches++;
    if (state.script.mode == Mode::ThrowCpp) throw std::runtime_error("the fake source threw");
    if (state.script.mode == Mode::ThrowObjc) {
        @throw [NSException exceptionWithName:@"SplProbeFakeSource" reason:@"the fake source raised" userInfo:nil];
    }
    auto run = std::make_shared<Run>();
    run->slot = slot;
    run->script = state.script;
    run->sink = sink;
    state.stats.open++;
    // Ifs, not a switch: a block literal's scope can't be jumped into.
    const Mode mode = run->script.mode;
    if (mode == Mode::Error) {
        afterMs(run->script.firstDelayMs, ^{
            if (!run->cancelled) finish(run, jl_source_failed, "Fake failed");
        });
    } else if (mode == Mode::SignedOut) {
        afterMs(0, ^{
            if (!run->cancelled) finish(run, jl_source_signed_out, "");
        });
    } else if (mode != Mode::Hang) {
        afterMs(run->script.firstDelayMs, ^{
            step(run);
        });
    }
    return fb2k::service_new<FakeTask>(run);
}

template <size_t S>
class FakeSource : public jl_source_provider {
public:
    GUID get_guid() override { return kGuids[S]; }
    void get_name(pfc::string_base &out) override { out = kNames[S]; }
    uint32_t get_capabilities() override { return g_slots[S].identity.enterOnly ? jl_cap_enter_only : 0u; }
    uint32_t get_kinds() override { return jl_kind_bit(jl_kind_track); }
    jl_context natural_context(jl_entity_kind) override {
        return g_slots[S].identity.single ? jl_context_single : jl_context_list;
    }
    uint32_t debounce_ms() override { return 0; }
    uint32_t search_deadline_ms() override { return g_slots[S].identity.searchDeadlineMs; }
    uint32_t resolve_deadline_ms() override { return 0; }
    jl_source_state get_state(pfc::string_base &reason) override {
        reason = "";
        return g_slots[S].script.mode == Mode::SignedOut ? jl_state_signed_out : jl_state_ready;
    }
    void open_settings() override {}
    jl_source_task::ptr search(const jl_search_query &, jl_search_sink::ptr sink) override {
        return startSearch(S, sink);
    }
    // No jl_cap_resolve, so the host never asks. Answered all the same, a hop later.
    jl_source_task::ptr resolve(const jl_entity_ref *, size_t, jl_resolve_notify::ptr notify) override {
        afterMs(0, ^{
            if (!g_quitting) notify->on_resolved(jl_source_failed, metadb_handle_list(), "Fake can't resolve");
        });
        return fb2k::service_new<NoTask>();
    }
};

}  // namespace

void registerFromEnvironment() {
    const char *fake = getenv("SPL_PROBE_FAKE_SOURCE");
    if (!fake || strcmp(fake, "1") != 0) return;
    // Local statics, so without the variable none of them enters the chain.
    static service_factory_single_t<FakeSource<0>> a;
    static service_factory_single_t<FakeSource<1>> b;
    static service_factory_single_t<FakeSource<2>> c;
    g_registered = true;
}

bool registered() { return g_registered; }

const char *name(size_t slot) { return slot < kSlots ? kNames[slot] : ""; }

void setIdentity(size_t slot, const Identity &identity) {
    if (slot < kSlots) g_slots[slot].identity = identity;
}

void setScript(size_t slot, const Script &script) {
    if (slot < kSlots) g_slots[slot].script = script;
}

Stats stats(size_t slot) { return slot < kSlots ? g_slots[slot].stats : Stats{}; }

void resetStats() {
    for (Slot &slot : g_slots) {
        const uint64_t open = slot.stats.open;
        slot.stats = Stats{};
        slot.stats.open = open;  // runs still going stay counted
    }
}

void quit() { g_quitting = true; }

}  // namespace simplaylist::search::probe_fake

#endif  // SIMPLAYLIST_PROBE
