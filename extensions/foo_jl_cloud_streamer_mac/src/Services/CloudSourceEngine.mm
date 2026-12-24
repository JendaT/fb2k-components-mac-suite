//
//  CloudSourceEngine.mm
//  foo_jl_cloud_streamer_mac
//
//  A search source's searches and resolves, and the one completion of each
//

#import "CloudSourceEngine.h"
#import "../Core/CloudTrack.h"
#include "../Core/CloudRowMapper.h"
#include <algorithm>
#include <utility>
#include <vector>

namespace cloud_streamer {

namespace {

class CloudSourceTask : public jl_source_task {
public:
    CloudSourceTask(CloudSourceEngine* engine, uint64_t id) : m_engine(engine), m_id(id) {}
    void cancel() override { m_engine->cancel(m_id); }

private:
    CloudSourceEngine* const m_engine;
    const uint64_t m_id;
};

const char* orEmpty(const char* text) { return text ? text : ""; }

// Points into row, which must outlive it.
jl_entity_view viewOf(const CloudEntityRow& row) {
    jl_entity_view view = {};
    view.kind = row.kind;
    view.flags = 0;
    view.id = row.id.c_str();
    view.location = row.location.c_str();
    view.subsong = row.subsong;
    view.title = row.title.c_str();
    view.subtitle = row.subtitle.c_str();
    view.detail = row.detail.c_str();
    view.duration = row.duration;
    view.isrc = row.isrc.c_str();
    view.badge = row.badge.c_str();
    view.badge_note = "";
    view.artwork = row.artwork.c_str();
    view.handle = nullptr;
    return view;
}

} // anonymous namespace

CloudSourceEngine::CloudSourceEngine(CloudService service, CloudSourceHooks hooks)
    : m_service(service), m_hooks(std::move(hooks)) {}

void CloudSourceEngine::hop(std::function<void()> work) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!m_quitting) work();
    });
}

CloudSourceEngine::Waiter* CloudSourceEngine::waiting(uint64_t task) {
    auto it = m_waiters.find(task);
    return (it == m_waiters.end() || it->second.cancelled) ? nullptr : &it->second;
}

#pragma mark - Requests

jl_source_task::ptr CloudSourceEngine::search(const jl_search_query& query, jl_search_sink::ptr sink) {
    const uint64_t id = ++m_nextId;
    jl_source_task::ptr task = fb2k::service_new<CloudSourceTask>(this, id);
    if (m_quitting) return task;

    const std::string text = orEmpty(query.text);
    Waiter waiter;
    waiter.sink = sink;
    waiter.limit = query.limit;

    if (text.empty() || (query.kinds & jl_kind_bit(rowKind(m_service))) == 0) {
        m_waiters[id] = waiter;
        hop([this, id] {
            if (waiting(id)) finish(id, jl_source_ok, "");
        });
        return task;
    }

    // A finished result isn't reused here: searching again means a fresh search.
    waiter.fetch = runningFetch(text);
    if (waiter.fetch == 0) waiter.fetch = startFetch(text);
    m_waiters[id] = waiter;
    return task;
}

jl_source_task::ptr CloudSourceEngine::resolve(const jl_entity_ref* refs, size_t count,
                                               jl_resolve_notify::ptr notify) {
    const uint64_t id = ++m_nextId;
    jl_source_task::ptr task = fb2k::service_new<CloudSourceTask>(this, id);
    if (m_quitting) return task;

    Waiter waiter;
    waiter.notify = notify;

    const jl_entity_ref* query =
        std::find_if(refs, refs + count, [](const jl_entity_ref& ref) { return ref.kind == jl_kind_query; });
    if (query != refs + count) {
        const std::string text = orEmpty(query->id);
        const uint64_t running = runningFetch(text);
        NSArray<CloudTrack*>* held = nil;
        if (text.empty()) {
            held = @[];
        } else {
            switch (resolveQueryPlan(text, running ? text : "", m_last ? m_last->text : "")) {
                case ResolveQueryPlan::Join:
                    waiter.fetch = running;
                    break;
                case ResolveQueryPlan::ReturnLast:
                    held = m_last->tracks;
                    break;
                case ResolveQueryPlan::Run:
                    waiter.fetch = startFetch(text);
                    break;
            }
        }
        m_waiters[id] = waiter;
        if (held) {
            hop([this, id, held] {
                if (waiting(id)) deliverTracks(id, held);
            });
        }
        return task;
    }

    // The rows' own locations, in their order. These sources have no containers.
    metadb_handle_list handles;
    size_t missing = 0;
    for (size_t i = 0; i < count; ++i) {
        const jl_entity_ref& ref = refs[i];
        metadb_handle_ptr handle;
        if ((ref.kind == jl_kind_track || ref.kind == jl_kind_mix) && isPlayableRow(orEmpty(ref.location))) {
            handle = m_hooks.makeHandle(ref.location, ref.subsong);
        }
        if (handle.is_valid()) {
            handles.add_item(handle);
        } else {
            ++missing;
        }
    }
    m_waiters[id] = waiter;
    hop([this, id, handles, missing] {
        if (waiting(id)) deliverHandles(id, handles, missing);
    });
    return task;
}

void CloudSourceEngine::cancel(uint64_t task) {
    if (m_quitting) return;
    Waiter* waiter = waiting(task);
    if (!waiter) return;

    waiter->cancelled = true;
    const uint64_t fetch = std::exchange(waiter->fetch, 0);

    // The last one to leave stops the search. Forgetting it here means the
    // same text searched again starts afresh instead of joining a dying one.
    auto it = m_fetches.find(fetch);
    if (it != m_fetches.end() && std::none_of(m_waiters.begin(), m_waiters.end(), [fetch](const auto& entry) {
            return entry.second.fetch == fetch;
        })) {
        CloudSearchJob* job = it->second.job;
        m_fetches.erase(it);
        [job cancel];
    }

    hop([this, task] { finish(task, jl_source_cancelled, ""); });
}

void CloudSourceEngine::shutdown() {
    m_quitting = true;
    for (const auto& entry : m_fetches) [entry.second.job cancel];
    m_fetches.clear();
    m_waiters.clear();
    m_last.reset();
}

#pragma mark - Fetches

uint64_t CloudSourceEngine::runningFetch(const std::string& text) const {
    for (const auto& entry : m_fetches) {
        if (entry.second.text == text) return entry.first;
    }
    return 0;
}

uint64_t CloudSourceEngine::startFetch(const std::string& text) {
    // Only this search's own success may bring a result for its text back.
    if (m_last && m_last->text == text) m_last.reset();

    const uint64_t id = ++m_nextId;
    if (m_service == CloudService::SoundCloud) m_hooks.log("SoundCloud search: starting yt-dlp");

    CloudSearchJob* job = nil;
    if (NSString* query = [NSString stringWithUTF8String:text.c_str()]) {
        job = m_hooks.start(query, kCloudProviderMaxResults, searchTimeoutSeconds(m_service),
                            ^(NSArray<CloudTrack*>* tracks, NSError* error) {
                                fetchEnded(id, tracks, error);
                            });
    }
    m_fetches[id] = Fetch{text, job};

    if (!job) {
        NSError* error = [NSError errorWithDomain:CloudSearchErrorDomain
                                             code:CloudSearchErrorYtDlpFailed
                                         userInfo:@{NSLocalizedDescriptionKey: @"The search could not start"}];
        hop([this, id, error] { fetchEnded(id, nil, error); });
    }
    return id;
}

void CloudSourceEngine::fetchEnded(uint64_t fetch, NSArray<CloudTrack*>* tracks, NSError* error) {
    if (m_quitting) return;
    auto it = m_fetches.find(fetch);
    if (it == m_fetches.end()) return;  // everybody left
    const std::string text = it->second.text;
    m_fetches.erase(it);

    CloudSearchStatus status;
    if (error) {
        NSNumber* raw = error.userInfo[CloudSearchRawErrorKey] ?: @(error.code);
        const bool networkDown = [error.userInfo[CloudSearchNetworkDownKey] boolValue] || m_hooks.networkDown();
        status = mapSearchError(m_service, (JLCloudError)raw.unsignedIntValue, networkDown);
        if (status.status != jl_source_ok && status.status != jl_source_cancelled) {
            m_hooks.log(std::string(identityFor(m_service).name) + " search failed (" +
                        std::to_string(raw.unsignedIntValue) + "): " + orEmpty(error.localizedDescription.UTF8String));
        }
    }

    NSMutableArray<CloudTrack*>* playable = [NSMutableArray array];
    if (status.status == jl_source_ok) {
        for (CloudTrack* track in tracks) {
            if (isPlayableRow(playableLocation(rowInputFor(track)))) [playable addObject:track];
        }
        m_last = Result{text, playable};
    }

    // A completion may start or cancel tasks, so each one is looked up again.
    std::vector<uint64_t> tasks;
    for (const auto& entry : m_waiters) {
        if (entry.second.fetch == fetch) tasks.push_back(entry.first);
    }
    for (uint64_t task : tasks) {
        if (m_quitting) return;
        Waiter* waiter = waiting(task);
        if (!waiter) continue;
        if (waiter->sink.is_valid()) {
            deliverSearch(task, playable, status);
        } else if (status.status == jl_source_ok) {
            deliverTracks(task, playable);
        } else {
            finish(task, status.status, status.resolveMessage);
        }
    }
}

#pragma mark - Deliveries

void CloudSourceEngine::deliverSearch(uint64_t task, NSArray<CloudTrack*>* tracks, const CloudSearchStatus& status) {
    const Waiter waiter = m_waiters.at(task);
    const size_t count = std::min<size_t>(tracks.count, waiter.limit);

    if (count > 0) {
        std::vector<CloudEntityRow> rows;
        rows.reserve(count);
        for (size_t i = 0; i < count; ++i) {
            m_hooks.seed(tracks[i]);
            rows.push_back(mapRow(m_service, rowInputFor(tracks[i])));
        }
        std::vector<jl_entity_view> views;
        views.reserve(count);
        for (const CloudEntityRow& row : rows) views.push_back(viewOf(row));

        // Neither service gives a count, and a short answer isn't proof of a full one.
        waiter.sink->on_page(rowKind(m_service), views.data(), views.size(), jl_total_unknown);
        if (m_quitting || !waiting(task)) return;
    }
    finish(task, status.status, status.message);
}

void CloudSourceEngine::deliverTracks(uint64_t task, NSArray<CloudTrack*>* tracks) {
    metadb_handle_list handles;
    size_t missing = 0;
    for (CloudTrack* track in tracks) {
        m_hooks.seed(track);
        const CloudEntityRow row = mapRow(m_service, rowInputFor(track));
        metadb_handle_ptr handle = m_hooks.makeHandle(row.location.c_str(), row.subsong);
        if (handle.is_valid()) {
            handles.add_item(handle);
        } else {
            ++missing;
        }
    }
    deliverHandles(task, handles, missing);
}

void CloudSourceEngine::deliverHandles(uint64_t task, const metadb_handle_list& handles, size_t missing) {
    // A handle made from an address has no info until something reads it.
    if (handles.get_count() > 0) m_hooks.loadInfo(handles);
    finishResolve(task, jl_source_ok, handles, notFoundMessage(m_service, missing));
}

void CloudSourceEngine::finish(uint64_t task, jl_source_status status, const std::string& message) {
    auto it = m_waiters.find(task);
    if (it == m_waiters.end()) return;
    if (it->second.notify.is_valid()) {
        finishResolve(task, status, metadb_handle_list(), message);
        return;
    }
    jl_search_sink::ptr sink = it->second.sink;
    m_waiters.erase(it);
    if (sink.is_valid()) sink->on_done(status, message.c_str());
}

void CloudSourceEngine::finishResolve(uint64_t task, jl_source_status status, metadb_handle_list_cref handles,
                                      const std::string& message) {
    auto it = m_waiters.find(task);
    if (it == m_waiters.end()) return;
    jl_resolve_notify::ptr notify = it->second.notify;
    m_waiters.erase(it);
    if (notify.is_valid()) notify->on_resolved(status, handles, message.c_str());
}

} // namespace cloud_streamer
