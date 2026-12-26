//
//  CloudSourceEngine.cpp
//  cloud_streamer
//
//  A search source's searches and resolves, and the one completion of each
//

#include "cloud_streamer/CloudSourceEngine.h"
#include "cloud_streamer/TextRules.h"
#include <algorithm>

JL_COMPONENT_BEGIN(cloud_streamer)

namespace {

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

CloudSourceEngine::CloudSourceEngine(CloudService service, std::shared_ptr<Executor> executor, CloudSourceHooks hooks)
    : m_service(service), m_executor(std::move(executor)), m_hooks(std::move(hooks)) {}

void CloudSourceEngine::hop(std::function<void()> work) {
    m_executor->postMain([this, work = std::move(work)] {
        if (!m_quitting) work();
    });
}

CloudSourceEngine::Waiter* CloudSourceEngine::waiting(uint64_t task) {
    auto it = m_waiters.find(task);
    return (it == m_waiters.end() || it->second.cancelled) ? nullptr : &it->second;
}

// ---------------------------------------------------------------------------
// Requests

uint64_t CloudSourceEngine::search(const jl_search_query& query, std::shared_ptr<SearchSink> sink) {
    const uint64_t id = ++m_nextId;
    if (m_quitting) return id;

    const std::string text = orEmpty(query.text);
    Waiter waiter;
    waiter.search = std::move(sink);
    waiter.limit = query.limit;

    if (text.empty() || (query.kinds & jl_kind_bit(rowKind(m_service))) == 0) {
        m_waiters[id] = waiter;
        hop([this, id] {
            if (waiting(id)) finish(id, jl_source_ok, "");
        });
        return id;
    }

    // A finished result isn't reused here: searching again means a fresh search.
    waiter.fetch = runningFetch(text);
    if (waiter.fetch == 0) waiter.fetch = startFetch(text);
    m_waiters[id] = waiter;
    return id;
}

uint64_t CloudSourceEngine::resolve(const jl_entity_ref* refs, size_t count, std::shared_ptr<ResolveSink> sink) {
    const uint64_t id = ++m_nextId;
    if (m_quitting) return id;

    Waiter waiter;
    waiter.resolve = std::move(sink);

    const jl_entity_ref* query =
        std::find_if(refs, refs + count, [](const jl_entity_ref& ref) { return ref.kind == jl_kind_query; });
    if (query != refs + count) {
        const std::string text = orEmpty(query->id);
        const uint64_t running = runningFetch(text);
        Tracks held;
        if (text.empty()) {
            held = std::make_shared<const std::vector<CloudTrack>>();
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
        return id;
    }

    // The rows' own locations, in their order. These sources have no containers.
    TrackHandles handles;
    size_t missing = 0;
    for (size_t i = 0; i < count; ++i) {
        const jl_entity_ref& ref = refs[i];
        TrackHandle handle;
        if ((ref.kind == jl_kind_track || ref.kind == jl_kind_mix) && isPlayableRow(orEmpty(ref.location))) {
            handle = m_hooks.makeHandle(ref.location, ref.subsong);
        }
        if (handle) {
            handles.push_back(std::move(handle));
        } else {
            ++missing;
        }
    }
    m_waiters[id] = waiter;
    hop([this, id, handles, missing] {
        if (waiting(id)) deliverHandles(id, handles, missing);
    });
    return id;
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
        const std::shared_ptr<SearchJob> job = it->second.job;
        m_fetches.erase(it);
        if (job) job->cancel();
    }

    hop([this, task] { finish(task, jl_source_cancelled, ""); });
}

void CloudSourceEngine::shutdown() {
    m_quitting = true;
    for (const auto& entry : m_fetches) {
        if (entry.second.job) entry.second.job->cancel();
    }
    m_fetches.clear();
    m_waiters.clear();
    m_last.reset();
}

// ---------------------------------------------------------------------------
// Fetches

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

    std::shared_ptr<SearchJob> job;
    if (const auto query = textOf(text)) {
        job = m_hooks.start(*query, kCloudProviderMaxResults, searchTimeoutSeconds(m_service),
                            [this, id](const SearchOutcome& outcome) { fetchEnded(id, outcome); });
    }
    m_fetches[id] = Fetch{text, job};

    if (!job) {
        SearchOutcome refused;
        refused.error = JLCloudError::YtDlpFailed;
        refused.message = "The search could not start";
        hop([this, id, refused] { fetchEnded(id, refused); });
    }
    return id;
}

void CloudSourceEngine::fetchEnded(uint64_t fetch, const SearchOutcome& outcome) {
    if (m_quitting) return;
    auto it = m_fetches.find(fetch);
    if (it == m_fetches.end()) return;  // everybody left
    const std::string text = it->second.text;
    m_fetches.erase(it);

    CloudSearchStatus status;
    if (outcome.error != JLCloudError::None) {
        status = mapSearchError(m_service, outcome.error, outcome.networkDown || m_hooks.networkDown());
        if (status.status != jl_source_ok && status.status != jl_source_cancelled) {
            m_hooks.log(std::string(identityFor(m_service).name) + " search failed (" +
                        std::to_string(static_cast<uint32_t>(outcome.error)) + "): " + outcome.message);
        }
    }

    auto playable = std::make_shared<std::vector<CloudTrack>>();
    if (status.status == jl_source_ok) {
        for (const CloudTrack& track : outcome.tracks) {
            if (isPlayableRow(playableLocation(track))) playable->push_back(track);
        }
        m_last = Found{text, playable};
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
        if (waiter->search) {
            deliverSearch(task, playable, status);
        } else if (status.status == jl_source_ok) {
            deliverTracks(task, playable);
        } else {
            finish(task, status.status, status.resolveMessage);
        }
    }
}

// ---------------------------------------------------------------------------
// Deliveries

void CloudSourceEngine::deliverSearch(uint64_t task, const Tracks& tracks, const CloudSearchStatus& status) {
    const Waiter waiter = m_waiters.at(task);
    const size_t count = std::min<size_t>(tracks->size(), waiter.limit);

    if (count > 0) {
        std::vector<CloudEntityRow> rows;
        rows.reserve(count);
        for (size_t i = 0; i < count; ++i) {
            m_hooks.seed((*tracks)[i]);
            rows.push_back(mapRow(m_service, (*tracks)[i]));
        }
        std::vector<jl_entity_view> views;
        views.reserve(count);
        for (const CloudEntityRow& row : rows) views.push_back(viewOf(row));

        // Neither service gives a count, and a short answer isn't proof of a full one.
        waiter.search->onPage(rowKind(m_service), views.data(), views.size(), jl_total_unknown);
        if (m_quitting || !waiting(task)) return;
    }
    finish(task, status.status, status.message);
}

void CloudSourceEngine::deliverTracks(uint64_t task, const Tracks& tracks) {
    TrackHandles handles;
    size_t missing = 0;
    for (const CloudTrack& track : *tracks) {
        m_hooks.seed(track);
        const CloudEntityRow row = mapRow(m_service, track);
        TrackHandle handle = m_hooks.makeHandle(row.location, row.subsong);
        if (handle) {
            handles.push_back(std::move(handle));
        } else {
            ++missing;
        }
    }
    deliverHandles(task, handles, missing);
}

void CloudSourceEngine::deliverHandles(uint64_t task, const TrackHandles& handles, size_t missing) {
    // A handle made from an address has no info until something reads it.
    if (!handles.empty()) m_hooks.loadInfo(handles);
    finishResolve(task, jl_source_ok, handles, notFoundMessage(m_service, missing));
}

void CloudSourceEngine::finish(uint64_t task, jl_source_status status, const std::string& message) {
    auto it = m_waiters.find(task);
    if (it == m_waiters.end()) return;
    if (it->second.resolve) {
        finishResolve(task, status, {}, message);
        return;
    }
    const std::shared_ptr<SearchSink> sink = it->second.search;
    m_waiters.erase(it);
    if (sink) sink->onDone(status, message);
}

void CloudSourceEngine::finishResolve(uint64_t task, jl_source_status status, const TrackHandles& handles,
                                      const std::string& message) {
    auto it = m_waiters.find(task);
    if (it == m_waiters.end()) return;
    const std::shared_ptr<ResolveSink> sink = it->second.resolve;
    m_waiters.erase(it);
    if (sink) sink->onResolved(status, handles, message);
}

JL_COMPONENT_END
