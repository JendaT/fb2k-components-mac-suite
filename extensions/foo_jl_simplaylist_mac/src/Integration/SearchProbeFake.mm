//
//  SearchProbeFake.mm
//  foo_simplaylist_mac
//
//  The probe's fake search sources (SearchProbeFake.h, U1-4). Each search is a Run on main: its pages are main-queue
//  hops at the script's times, each one checking whether the run was cancelled or finished meanwhile. A cancel ends
//  the run with on_done(cancelled) a hop later; Late's sends one more page first, as a provider whose page was already
//  queued would, which jl_source_api.h forbids and the host must drop. A resolve() answers a hop later from the tracks
//  the trial gave the slot (U3-2).
//

#include "SearchProbeFake.h"

#if SIMPLAYLIST_PROBE

#import <Foundation/Foundation.h>

#include <cstdlib>
#include <cstring>
#include <map>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

namespace simplaylist::search::probe_fake {

const char *const kRelatedId = "fake-related-id-";

namespace {

struct Slot {
    Identity identity;
    Script script;
    Stats stats;
    metadb_handle_list tracks;
    std::map<uint32_t, metadb_handle_list> albums;  // by the album row's number
    struct Related {
        metadb_handle_list tracks;
        std::string message;  // resolve() fails with it
        jl_source_status status = jl_source_failed;  // and with this
        int64_t delayMs = 0;
    };
    std::map<uint32_t, Related> related;  // by jl_relation
};

bool g_registered = false;
bool g_streaming = false;
bool g_quitting = false;

const char *const kNames[kSlots] = {"Fake A", "Fake B", "Fake C"};

// Minted for the probe; a Release build has none of them.
// {24F800FC-E6DD-4BCD-9646-F4D2F6C14EDA}, {2BFAB4EC-5FC8-49C9-8D9A-E44BD539A07C}, {90EBB00D-C63E-4CD7-AE4E-6AF82FBBA31A}
const GUID kGuids[kSlots] = {
    {0x24f800fc, 0xe6dd, 0x4bcd, {0x96, 0x46, 0xf4, 0xd2, 0xf6, 0xc1, 0x4e, 0xda}},
    {0x2bfab4ec, 0x5fc8, 0x49c9, {0x8d, 0x9a, 0xe4, 0x4b, 0xd5, 0x39, 0xa0, 0x7c}},
    {0x90ebb00d, 0xc63e, 0x4cd7, {0xae, 0x4e, 0x6a, 0xf8, 0x2f, 0xbb, 0xa3, 0x1a}},
};

// The three. Main's, but for the identity, set before the host reads it. Made at the first use and never destroyed, as the
// host's registry is: registerFromEnvironment runs at dlopen from OpenPathProbe.mm's initializer, which comes before this
// file's own, so a plain array here was built over the identities it had set (U3-2, u32stream1).
Slot *slots() {
    static Slot *const made = new Slot[kSlots];
    return made;
}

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
    Stats &stats = slots()[run->slot].stats;
    stats.dones++;
    if (stats.open > 0) stats.open--;
    jl_search_sink::ptr sink = std::move(run->sink);
    run->sink.release();
    if (g_quitting || sink.is_empty()) return;
    sink->on_done(status, message);
}

std::string trackId(size_t slot, uint64_t row) {
    return "fake-" + std::to_string(slot) + "-" + std::to_string(row);
}

// One on_page: `count` rows of a kind from row number `first` on. A track row's location is the track behind it, but
// never its handle (setTracks).
void sendRows(const RunPtr &run, jl_entity_kind kind, uint64_t first, uint32_t count, uint32_t total) {
    const bool album = kind == jl_kind_album;
    const metadb_handle_list &tracks = slots()[run->slot].tracks;
    std::vector<std::string> ids(count), titles(count);
    std::vector<jl_entity_view> views(count);
    for (uint32_t i = 0; i < count; i++) {
        const uint64_t row = first + i;
        ids[i] = album ? albumId(run->slot, (uint32_t)row) : trackId(run->slot, row);
        titles[i] = (album ? "Fake album " : "Fake row ") + std::to_string(row);
        jl_entity_view &view = views[i];
        view = jl_entity_view{};
        view.kind = kind;
        view.id = ids[i].c_str();
        view.location = "";
        if (!album && tracks.get_count() > 0) {
            const metadb_handle_ptr track = tracks[(size_t)(row % tracks.get_count())];
            view.location = track->get_path();
            view.subsong = track->get_subsong_index();
        }
        view.title = titles[i].c_str();
        view.subtitle = kNames[run->slot];
        view.detail = "";
        view.isrc = "";
        view.badge = "";
        view.badge_note = "";
        view.artwork = "";
    }
    if (g_quitting || run->sink.is_empty()) return;
    jl_search_sink::ptr sink = run->sink;  // on_page may cancel the run, which lets go of run->sink
    sink->on_page(kind, views.data(), views.size(), total);
}

void sendPage(const RunPtr &run) {
    const Script &script = run->script;
    const uint64_t sent = run->sent;
    run->sent++;
    Stats &stats = slots()[run->slot].stats;
    stats.pages++;
    if (run->cancelled) stats.pagesAfterCancel++;
    const bool cancelled = run->cancelled;
    if (script.rows > 0 || script.albumRows == 0) sendRows(run, jl_kind_track, sent * script.rows, script.rows, script.total);
    if (script.albumRows == 0 || run->done || run->cancelled != cancelled) return;  // the tracks' handling may cancel it
    sendRows(run, jl_kind_album, sent * script.albumRows, script.albumRows, script.pages * script.albumRows);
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
        if (run->cancelled) {
            finish(run, jl_source_cancelled, "");
        } else if (run->script.mode == Mode::ErrorAfter) {
            finish(run, jl_source_failed, "Fake failed");
        } else {
            finish(run, jl_source_ok, "");
        }
    });
}

class FakeTask : public jl_source_task {
public:
    explicit FakeTask(RunPtr run) : m_run(std::move(run)) {}

    void cancel() override {
        RunPtr run = m_run;
        if (!run || run->done || run->cancelled) return;
        run->cancelled = true;
        Stats &stats = slots()[run->slot].stats;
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

// A resolve() on its way: the answer a hop later, cancelled if cancel() came first.
struct Resolve {
    jl_resolve_notify::ptr notify;
    jl_source_status status = jl_source_failed;
    metadb_handle_list tracks;
    std::string message;
    int64_t delayMs = 0;
    bool cancelled = false;
};

class ResolveTask : public jl_source_task {
public:
    explicit ResolveTask(std::shared_ptr<Resolve> resolve) : m_resolve(std::move(resolve)) {}

    void cancel() override { m_resolve->cancelled = true; }

private:
    std::shared_ptr<Resolve> m_resolve;
};

// The refs' tracks: a track row's own, an album row's slice, every track of the slot for a query. False for a ref that
// names none of them.
bool resolveRef(size_t slot, const jl_entity_ref &ref, metadb_handle_list &out) {
    Slot &state = slots()[slot];
    const std::string id = ref.id ? ref.id : "";
    if (ref.kind == jl_kind_track) {
        state.stats.trackRefs++;
        const std::string prefix = trackId(slot, 0).substr(0, trackId(slot, 0).size() - 1);
        if (state.tracks.get_count() == 0 || id.size() <= prefix.size() || id.rfind(prefix, 0) != 0) return false;
        out.add_item(state.tracks[(size_t)(strtoull(id.c_str() + prefix.size(), nullptr, 10) % state.tracks.get_count())]);
        return true;
    }
    if (ref.kind == jl_kind_album) {
        state.stats.albumRefs++;
        for (const auto &album : state.albums) {
            if (id != albumId(slot, album.first)) continue;
            out.add_items(album.second);
            return true;
        }
        return false;
    }
    if (ref.kind == jl_kind_query) {
        state.stats.queryRefs++;
        out.add_items(state.tracks);
        return state.tracks.get_count() > 0;
    }
    return false;
}

std::string relatedId(jl_relation relation) { return kRelatedId + std::to_string((uint32_t)relation); }

// A ref of related()'s: whether it was one, its tracks or its message then in resolve.
bool resolveRelated(size_t slot, const jl_entity_ref &ref, Resolve &resolve) {
    Slot &state = slots()[slot];
    for (const auto &related : state.related) {
        if (!ref.id || relatedId((jl_relation)related.first) != ref.id) continue;
        state.stats.relatedRefs++;
        resolve.tracks = related.second.tracks;
        resolve.message = related.second.message;
        resolve.status = resolve.message.empty() ? jl_source_ok : related.second.status;
        resolve.delayMs = related.second.delayMs;
        return true;
    }
    return false;
}

bool relatedTo(size_t slot, const char *location, uint32_t subsong, jl_relation relation, jl_entity_kind &kind,
               pfc::string_base &id) {
    Slot &state = slots()[slot];
    state.stats.relatedAsks++;
    if (!location || state.related.count((uint32_t)relation) == 0) return false;
    for (size_t i = 0; i < state.tracks.get_count(); i++) {
        if (state.tracks[i]->get_subsong_index() != subsong || strcmp(state.tracks[i]->get_path(), location) != 0) continue;
        kind = relation == jl_relation_album ? jl_kind_album : relation == jl_relation_artist ? jl_kind_artist : jl_kind_mix;
        id = relatedId(relation).c_str();
        state.stats.relatedYes++;
        return true;
    }
    return false;
}

jl_source_task::ptr startResolve(size_t slot, const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify) {
    slots()[slot].stats.resolves++;
    auto resolve = std::make_shared<Resolve>();
    resolve->notify = notify;
    if (count != 1 || !resolveRelated(slot, refs[0], *resolve)) {
        bool found = slots()[slot].identity.resolve && count > 0;
        for (size_t i = 0; i < count && found; i++) found = resolveRef(slot, refs[i], resolve->tracks);
        if (found) {
            resolve->status = jl_source_ok;
        } else {
            resolve->tracks.remove_all();
            resolve->message = "Fake can't resolve";
        }
    }
    afterMs(resolve->delayMs, ^{
        if (g_quitting) return;
        if (resolve->cancelled) {
            resolve->notify->on_resolved(jl_source_cancelled, metadb_handle_list(), "");
        } else {
            resolve->notify->on_resolved(resolve->status, resolve->tracks, resolve->message.c_str());
        }
        resolve->notify.release();
    });
    return fb2k::service_new<ResolveTask>(resolve);
}

jl_source_task::ptr startSearch(size_t slot, jl_search_sink::ptr sink) {
    Slot &state = slots()[slot];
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
class FakeSource : public jl_source_provider_v2 {
public:
    GUID get_guid() override { return kGuids[S]; }
    void get_name(pfc::string_base &out) override { out = kNames[S]; }
    uint32_t get_capabilities() override {
        const Identity &identity = slots()[S].identity;
        return (identity.enterOnly ? (uint32_t)jl_cap_enter_only : 0u) | (identity.resolve ? (uint32_t)jl_cap_resolve : 0u);
    }
    uint32_t get_kinds() override { return slots()[S].identity.kinds; }
    jl_context natural_context(jl_entity_kind) override {
        return slots()[S].identity.single ? jl_context_single : jl_context_list;
    }
    uint32_t debounce_ms() override { return slots()[S].identity.debounceMs; }
    uint32_t search_deadline_ms() override { return slots()[S].identity.searchDeadlineMs; }
    uint32_t resolve_deadline_ms() override { return 0; }
    jl_source_state get_state(pfc::string_base &reason) override {
        reason = "";
        return slots()[S].script.mode == Mode::SignedOut ? jl_state_signed_out : jl_state_ready;
    }
    void open_settings() override {}
    jl_source_task::ptr search(const jl_search_query &, jl_search_sink::ptr sink) override {
        return startSearch(S, sink);
    }
    // Without jl_cap_resolve the host never asks. Answered all the same, a hop later, failed.
    jl_source_task::ptr resolve(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify) override {
        return startResolve(S, refs, count, notify);
    }
    bool related(const char *location, uint32_t subsong, jl_relation relation, jl_entity_kind &kind,
                 pfc::string_base &id) override {
        return relatedTo(S, location, subsong, relation, kind, id);
    }
};

// The "stream" spec's three (U3-2 P2). The session reads a source's identity when it opens, which is lazy, so it is set
// here, before any step runs.
void setStreamIdentities() {
    Identity a;
    a.kinds = jl_kind_bit(jl_kind_track) | jl_kind_bit(jl_kind_album);
    a.resolve = true;
    slots()[0].identity = a;
    Identity b;
    b.enterOnly = true;
    b.resolve = true;
    slots()[1].identity = b;
    Identity c;
    c.single = true;
    c.resolve = true;
    c.debounceMs = 400;  // TIDAL's shape: the Waiting phase, its rows stale
    slots()[2].identity = c;
}

}  // namespace

void registerFromEnvironment() {
    const char *spec = getenv("SPL_PROBE_FAKE_SOURCE");
    if (!spec) return;
    g_streaming = strcmp(spec, "stream") == 0;
    if (!g_streaming && strcmp(spec, "1") != 0) return;
    if (g_streaming) setStreamIdentities();
    // Local statics, so without the variable none of them enters the chain.
    static service_factory_single_t<FakeSource<0>> a;
    static service_factory_single_t<FakeSource<1>> b;
    static service_factory_single_t<FakeSource<2>> c;
    g_registered = true;
}

bool registered() { return g_registered; }

bool streaming() { return g_streaming; }

const char *name(size_t slot) { return slot < kSlots ? kNames[slot] : ""; }

GUID guid(size_t slot) { return slot < kSlots ? kGuids[slot] : pfc::guid_null; }

void setIdentity(size_t slot, const Identity &identity) {
    if (slot < kSlots) slots()[slot].identity = identity;
}

void setScript(size_t slot, const Script &script) {
    if (slot < kSlots) slots()[slot].script = script;
}

void setTracks(size_t slot, metadb_handle_list_cref tracks) {
    if (slot < kSlots) slots()[slot].tracks = tracks;
}

void setAlbumTracks(size_t slot, uint32_t album, metadb_handle_list_cref tracks) {
    if (slot < kSlots) slots()[slot].albums[album] = tracks;
}

std::string albumId(size_t slot, uint32_t album) {
    return "fake-" + std::to_string(slot) + "-album-" + std::to_string(album);
}

void setRelated(size_t slot, jl_relation relation, metadb_handle_list_cref tracks, const char *message,
                jl_source_status status, int64_t delayMs) {
    if (slot >= kSlots) return;
    slots()[slot].related[(uint32_t)relation] = {metadb_handle_list(tracks), message, status, delayMs};
}

void clearRelated(size_t slot) {
    if (slot < kSlots) slots()[slot].related.clear();
}

Stats stats(size_t slot) { return slot < kSlots ? slots()[slot].stats : Stats{}; }

void resetStats() {
    for (size_t i = 0; i < kSlots; i++) {
        Slot &slot = slots()[i];
        const uint64_t open = slot.stats.open;
        slot.stats = Stats{};
        slot.stats.open = open;  // runs still going stay counted
    }
}

void quit() {
    g_quitting = true;
    for (size_t i = 0; i < kSlots; i++) {
        Slot &slot = slots()[i];
        slot.tracks.remove_all();
        slot.albums.clear();
        slot.related.clear();
    }
}

}  // namespace simplaylist::search::probe_fake

#endif  // SIMPLAYLIST_PROBE
