#include "album_art/fb2k/SuiteTidal.h"
#include "album_art/HostGate.h"
#include "album_art/fb2k/HostExecutor.h"
#include "fb2k/SdkServices.h"

#include <algorithm>
#include <set>

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr const char* kWhere = "[AlbumArt] TIDAL";

std::set<SuiteTidal*>& live() {
    static auto* const all = new std::set<SuiteTidal*>;            // never destroyed: a source may go while the process exits
    return *all;
}

jl_source_provider::ptr tidalProvider() {
    jl_source_provider::ptr found;
    fb2kx::guarded(kWhere, [&] {
        for (auto provider : jl_source_provider::enumerate()) {
            const bool answered = fb2kx::guarded(kWhere, [&] { if (provider->get_guid() == kSuiteTidalGuid) found = provider; });
            if (answered && found.is_valid()) return;
        }
    });
    return found;
}

std::optional<jl_source_state> stateOf(const jl_source_provider::ptr& provider) {
    if (provider.is_empty()) return std::nullopt;
    jl_source_state state = jl_state_offline;                      // one that throws can't be asked
    pfc::string8 reason;
    fb2kx::guarded(kWhere, [&] { state = provider->get_state(reason); });
    return state;
}

std::string copied(const char* s) { return s ? s : ""; }

// Both live on after the search has ended, as the Tidal component may still hold them.
class Sink : public jl_search_sink {
public:
    using Ended = std::function<void(std::vector<TidalRow> rows, std::optional<SourceError> error)>;
    explicit Sink(Ended ended) : ended_(std::move(ended)) {}

    void on_page(jl_entity_kind kind, const jl_entity_view* items, size_t count, uint32_t) override {
        if (kind != jl_kind_album || !items) return;
        for (size_t i = 0; i < count; ++i) rows_.push_back({copied(items[i].id), copied(items[i].title), copied(items[i].subtitle), copied(items[i].detail), copied(items[i].artwork)});
    }
    void on_done(jl_source_status status, const char* message) override { if (const Ended ended = std::exchange(ended_, nullptr)) ended(std::move(rows_), tidalFailure(status, copied(message))); }

private:
    Ended ended_;
    std::vector<TidalRow> rows_;
};

// None if something isn't known of one of them.
std::optional<TrackList> trackList(metadb_handle_list_cref handles) {
    TrackList tracks;
    for (t_size i = 0; i < handles.get_count(); ++i) {
        metadb_info_container::ptr info;
        if (!handles[i]->get_info_ref(info) || info.is_empty()) return std::nullopt;
        const file_info& known = info->info();
        const FileFact f = fileFact([&](const char* field) { return known.meta_get(field, 0); }, handles[i]->get_path(), known.get_length(), 1);
        tracks.push_back({.disc = f.disc, .number = f.number, .title = f.info.title, .seconds = f.seconds});
    }
    return tracks.empty() ? std::nullopt : std::optional(std::move(tracks));
}

class Notify : public jl_resolve_notify {
public:
    using Ended = std::function<void(std::optional<TrackList> tracks, std::optional<SourceError> error)>;
    explicit Notify(Ended ended) : ended_(std::move(ended)) {}

    void on_resolved(jl_source_status status, metadb_handle_list_cref tracks, const char* message) override {
        const Ended ended = std::exchange(ended_, nullptr);
        if (!ended) return;
        std::optional<TrackList> list;
        // With a message, some of the tracks are missing.
        if (status == jl_source_ok && copied(message).empty()) fb2kx::guarded(kWhere, [&] { list = trackList(tracks); });
        ended(std::move(list), tidalFailure(status, copied(message)));
    }

private:
    Ended ended_;
};

}  // namespace

SuiteTidal::SuiteTidal(std::shared_ptr<Clock> clock) : clock_(std::move(clock)) { live().insert(this); }

SuiteTidal::~SuiteTidal() {
    cancel();
    live().erase(this);
}

bool SuiteTidal::installed() { return tidalProvider().is_valid(); }

bool SuiteTidal::configured() const { return suiteTidalState(false) != TidalState::SignedOut; }

TidalState suiteTidalState(bool developerKeys) { return tidalState(stateOf(tidalProvider()), developerKeys); }

void SuiteTidal::quit() {
    for (SuiteTidal* source : live()) source->cancel();
}

// A hop later, so that nothing here runs inside a call of the Tidal component's.
template <class F> auto SuiteTidal::onMain(F f) {
    return [weak = weak_from_this(), call = call_, f = std::move(f)](auto... answer) {
        hostExecutor().postMain([weak, call, f, ... answer = std::move(answer)] {
            const auto self = weak.lock();
            if (self && self->call_ == call && !hostIsShuttingDown()) f(answer...);
        });
    };
}

// False: the component is gone, or it threw.
bool SuiteTidal::start(const Call& call) {
    const jl_source_provider::ptr provider = tidalProvider();
    if (provider.is_valid()) fb2kx::guarded(kWhere, [&] { task_ = call(*provider); });
    return task_.is_valid();
}

void SuiteTidal::search(const TrackInfo& track, Millis budget, Done done) {
    cancel();
    if (hostIsShuttingDown()) return;
    done_ = std::move(done);
    until_ = clock_->awake() + budget;
    if (!track.searchable()) {
        end(missingNames());
        return;
    }
    limit_ = hostExecutor().after(std::min(kSearchLimit, budget), [weak = weak_from_this()] { if (const auto self = weak.lock()) self->end(SourceError{ArtworkError::Timeout, "Out of time"}); });
    album_ = factsOf(track);
    std::optional<std::string> plain = withoutEdition(track.album);
    if (plain) plain = track.albumArtist + " " + *plain;
    ask(track.albumArtist + " " + track.album, std::move(plain));
}

void SuiteTidal::ask(const std::string& text, std::optional<std::string> next) {
    ++call_;
    const Sink::Ended ended = onMain([this, next](const std::vector<TidalRow>& rows, const std::optional<SourceError>& error) {
        task_.release();
        bool likely = false;
        for (const TidalRow& row : rows) {
            auto artwork = tidalRowArtwork(row);
            if (!artwork || isRepeated(found_, *artwork)) continue;
            likely = likely || matchAlbum(album_, artwork->claim).level <= MatchLevel::Likely;
            found_.push_back(std::move(*artwork));
        }
        if (error || likely || !next) end(error);
        else ask(*next, std::nullopt);
    });
    const jl_search_query query{text.c_str(), jl_kind_bit(jl_kind_album), kRows, 0};
    const jl_search_sink::ptr sink = new service_impl_t<Sink>(ended);
    if (!start([&](jl_source_provider& provider) { return provider.search(query, sink); })) end(SourceError{ArtworkError::ApiError, "The Tidal component can't be asked"});
}

void SuiteTidal::tracks(const std::string& albumId, TracksDone done) {
    cancel();
    if (hostIsShuttingDown()) return;
    tracksDone_ = std::move(done);
    const SourceError late{ArtworkError::Timeout, "Out of time"};
    const Millis left = std::chrono::floor<Millis>(until_ - clock_->awake());
    if (left <= Millis(0)) {
        endTracks({}, late);
        return;
    }
    limit_ = hostExecutor().after(std::min(kTracksLimit, left), [weak = weak_from_this(), late] { if (const auto self = weak.lock()) self->endTracks({}, late); });
    ++call_;
    const Notify::Ended ended = onMain([this](const std::optional<TrackList>& tracks, const std::optional<SourceError>& error) {
        task_.release();
        endTracks(tracks, error);
    });
    const jl_entity_ref album{jl_kind_album, albumId.c_str(), "", 0};
    const jl_resolve_notify::ptr notify = new service_impl_t<Notify>(ended);
    if (!start([&](jl_source_provider& provider) { return provider.resolve(&album, 1, notify); })) endTracks({}, SourceError{ArtworkError::ApiError, "The Tidal component can't be asked"});
}

void SuiteTidal::cancel() {
    stop();
    found_.clear();
    done_ = nullptr;
    tracksDone_ = nullptr;
}

void SuiteTidal::stop() {
    ++call_;
    limit_.reset();
    const jl_source_task::ptr task = std::move(task_);
    task_.release();
    if (task.is_valid()) fb2kx::guarded(kWhere, [&] { task->cancel(); });
}

void SuiteTidal::end(std::optional<SourceError> error) {
    const Done done = std::exchange(done_, nullptr);
    std::vector<RemoteArtwork> found = std::exchange(found_, {});
    stop();
    done(std::move(found), std::move(error));
}

void SuiteTidal::endTracks(std::optional<TrackList> tracks, std::optional<SourceError> error) {
    const TracksDone done = std::exchange(tracksDone_, nullptr);
    stop();
    done(std::move(tracks), std::move(error));
}

JL_COMPONENT_END
