#pragma once
//
//  FakeSync.h
//
//  foobar2000 and TIDAL as the playlist sync sees them: playlists with names,
//  GUIDs and locks, imports that arrive when the test says so, and a server
//  with an account of playlists, folders and favorites. One thread and a clock
//  that stands still, so that the order of every call is the same each time.
//  For tests on both platforms; include it once in a program.
//

#include "FakePlayer.h"
#include "common/Json.h"
#include "common/Text.h"
#include "common/Url.h"
#include "common/tests/Fakes.h"
#include "tidal/PKCEAuth.h"
#include "tidal/TidalLog.h"

JL_COMPONENT_BEGIN(tidal)
namespace syncing {

using player::world;

// MARK: What happens, as text

/// GUIDs of the fake playlists, and what else would make a line long.
inline std::string shortened(std::string s) {
    s = text::replaceAll(s, "00000000-0000-0000-0000-0000000000", "#");
    s = text::replaceAll(s, "tidal://track/", "t");
    return s;
}
/// Runs before each line, so that what happened unseen is written down where it happened.
inline std::function<void()> &beforeLine() {
    static auto &f = *new std::function<void()>;
    return f;
}
inline void line(const std::string &s) {
    if (const auto look = std::exchange(beforeLine(), nullptr)) {
        look();
        beforeLine() = look;
    }
    for (const std::string_view part : text::split(s, "\n")) world().line(shortened(std::string(part)));
}

inline std::shared_ptr<ManualExecutor> &executor() {
    static auto &e = *new std::shared_ptr<ManualExecutor>(std::make_shared<ManualExecutor>());
    return e;
}

// MARK: foobar2000's playlists

/// Another component's.
struct ForeignLock : playlist_lock {
    t_uint32 mask = 0;
    bool query_items_add(t_size, const pfc::list_base_const_t<metadb_handle_ptr> &, const bit_array &) override { return !(mask & filter_add); }
    bool query_items_reorder(const t_size *, t_size) override { return !(mask & filter_reorder); }
    bool query_items_remove(const bit_array &, bool) override { return !(mask & filter_remove); }
    bool query_item_replace(t_size, const metadb_handle_ptr &, const metadb_handle_ptr &) override { return !(mask & filter_replace); }
    bool query_playlist_rename(const char *, t_size) override { return !(mask & filter_rename); }
    bool query_playlist_remove() override { return !(mask & filter_remove_playlist); }
    bool execute_default_action(t_size) override { return false; }
    void on_playlist_index_change(t_size) override {}
    void on_playlist_remove() override {}
    void get_lock_name(pfc::string_base &out) override { out = "Foreign"; }
    void show_ui() override {}
    t_uint32 get_filter_mask() override { return mask; }
};

struct LocalList {
    int number = 0;  // its GUID
    std::string name;
    std::vector<std::string> rows;  // paths
    service_ptr_t<playlist_lock> lock = {};
};

inline GUID guidOf(int number) {
    GUID g = pfc::guid_null;
    g.Data4[7] = static_cast<unsigned char>(number / 10 * 16 + number % 10);  // reads as the number
    return g;
}

struct Import {
    std::vector<std::string> paths;
    process_locations_notify_ptr notify;
};
/// How an import ends.
struct ImportEnd {
    enum Kind { All, Nothing, Aborted, Without, Twice, AbortedThenAll, NothingTwice } kind = All;
    std::vector<std::string> missing = {};  // Without
};

struct LocalState {
    std::vector<LocalList> lists;
    std::size_t active = SIZE_MAX;
    int lastNumber = 0;
    bool hasGuids = true;
    bool failsCreate = false;
    std::deque<Import> imports;
};
inline LocalState &local() {
    static LocalState &s = *new LocalState;
    return s;
}

inline std::string inQuotes(const std::string &s) { return "\"" + s + "\""; }
inline std::string joined(const std::vector<std::string> &all) { return all.empty() ? " (none)" : " " + text::join(all, " "); }

struct SyncPlaylists : player::PlaylistsOn<playlist_manager_v5> {
    static LocalList &at(t_size i) {
        if (!executor()->onMain()) line("!! the playlists are used off the main thread");
        return local().lists.at(i);
    }
    static void note(const std::string &s) {
        if (!executor()->onMain()) line("!! the playlists are changed off the main thread");
        line(s);
    }

    t_size get_playlist_count() override { return local().lists.size(); }
    t_size get_active_playlist() override { return local().active; }
    t_size playlist_get_item_count(t_size i) override { return at(i).rows.size(); }
    void playlist_enum_items(t_size i, enum_items_callback &callback, const bit_array &mask) override {
        for (std::size_t row = 0; row < at(i).rows.size(); ++row) {
            if (mask.get(row) && !callback.on_item(row, player::handleOf(at(i).rows[row]), false)) return;
        }
    }
    bool playlist_get_name(t_size i, pfc::string_base &out) override {
        out = at(i).name.c_str();
        return true;
    }
    GUID playlist_get_guid(size_t i) override { return guidOf(at(i).number); }
    size_t find_playlist_by_guid(const GUID &id) override {
        for (std::size_t i = 0; i < local().lists.size(); ++i) {
            if (guidOf(at(i).number) == id) return i;
        }
        return SIZE_MAX;
    }

    t_size create_playlist(const char *name, t_size length, t_size index) override {
        const std::string wanted(name, strnlen(name, length));
        if (local().failsCreate) {
            note("create " + inQuotes(wanted) + ": refused");
            return SIZE_MAX;
        }
        if (index != SIZE_MAX) line("!! not at the end");
        local().lists.push_back({++local().lastNumber, wanted, {}});
        note("create " + inQuotes(wanted) + " at " + std::to_string(local().lists.size() - 1));
        return local().lists.size() - 1;
    }
    bool remove_playlists(const bit_array &mask) override {
        for (std::size_t i = 0; i < local().lists.size(); ++i) {
            if (!mask.get(i)) continue;
            const LocalList going = at(i);
            if (going.lock.is_valid() && !going.lock->query_playlist_remove()) {
                note("remove " + inQuotes(going.name) + ": locked");
                return false;
            }
            note("remove " + inQuotes(going.name) + " at " + std::to_string(i));
            local().lists.erase(local().lists.begin() + static_cast<std::ptrdiff_t>(i));
            if (going.lock.is_valid()) going.lock->on_playlist_remove();
            for (std::size_t n = i; n < local().lists.size(); ++n) {
                if (local().lists[n].lock.is_valid()) local().lists[n].lock->on_playlist_index_change(n);
            }
            return true;
        }
        return false;
    }
    bool playlist_rename(t_size i, const char *name, t_size length) override {
        LocalList &list = at(i);
        const std::string wanted(name, strnlen(name, length));
        const bool isLocked = list.lock.is_valid() && !list.lock->query_playlist_rename(name, length);
        note("rename " + inQuotes(list.name) + " to " + inQuotes(wanted) + (isLocked ? ": locked" : ""));
        if (isLocked) return false;
        list.name = wanted;
        return true;
    }
    void playlist_undo_backup(t_size i) override { note("undo point of " + inQuotes(at(i).name)); }
    bool playlist_remove_items(t_size i, const bit_array &mask) override {
        LocalList &list = at(i);
        const bool isLocked = list.lock.is_valid() && !list.lock->query_items_remove(mask, false);
        std::size_t count = 0;
        for (std::size_t row = 0; row < list.rows.size(); ++row) count += mask.get(row);
        note("take " + std::to_string(count) + " rows from " + inQuotes(list.name) + (isLocked ? ": locked" : ""));
        if (isLocked) return false;
        std::vector<std::string> kept;
        for (std::size_t row = 0; row < list.rows.size(); ++row) {
            if (!mask.get(row)) kept.push_back(list.rows[row]);
        }
        list.rows = kept;
        return true;
    }
    bool playlist_replace_item(t_size i, t_size row, const metadb_handle_ptr &with) override {
        LocalList &list = at(i);
        const bool isLocked = list.lock.is_valid() && !list.lock->query_item_replace(row, player::handleOf(list.rows.at(row)), with);
        note("replace row " + std::to_string(row) + " of " + inQuotes(list.name) + " with " + with->get_path() + (isLocked ? ": locked" : ""));
        if (!isLocked) list.rows.at(row) = with->get_path();
        return !isLocked;
    }
    t_size playlist_insert_items(t_size i, t_size base, const pfc::list_base_const_t<metadb_handle_ptr> &items, const bit_array &selection) override {
        LocalList &list = at(i);
        std::vector<std::string> paths;
        bool selects = false;
        for (t_size n = 0; n < items.get_count(); ++n) {
            paths.push_back(items[n]->get_path());
            selects = selects || selection.get(n);
        }
        note("insert into " + inQuotes(list.name) + ":" + joined(paths) + (base == SIZE_MAX ? "" : ", not at the end") + (selects ? ", selected" : ""));
        list.rows.insert(list.rows.end(), paths.begin(), paths.end());
        return list.rows.size() - paths.size();
    }

    bool playlist_lock_is_present(t_size i) override { return at(i).lock.is_valid(); }
    bool playlist_lock_install(t_size i, const service_ptr_t<playlist_lock> &lock) override {
        if (at(i).lock.is_valid()) return false;
        at(i).lock = lock;
        pfc::string8 name;
        lock->get_lock_name(name);
        note("lock " + inQuotes(at(i).name) + " with \"" + name.c_str() + "\", filter " + std::to_string(lock->get_filter_mask()));
        return true;
    }
    bool playlist_lock_uninstall(t_size i, const service_ptr_t<playlist_lock> &lock) override {
        if (at(i).lock != lock) return false;
        note("unlock " + inQuotes(at(i).name));
        at(i).lock.release();
        return true;
    }

    // Not asked for.
    void playlist_set_property(t_size, const GUID &, stream_reader *, t_size, abort_callback &) override {}
    bool playlist_get_property(t_size, const GUID &, stream_writer *, abort_callback &) override { return false; }
    bool playlist_have_property(t_size, const GUID &) override { return false; }
    bool playlist_remove_property(t_size, const GUID &) override { return false; }
    void playlist_set_runtime_property(t_size, const GUID &, service_ptr_t<service_base>) override {}
    bool playlist_get_runtime_property(t_size, const GUID &, service_ptr_t<service_base> &) override { return false; }
    bool playlist_have_runtime_property(t_size, const GUID &) override { return false; }
    bool playlist_remove_runtime_property(t_size, const GUID &) override { return false; }
    t_size recycler_get_count() override { return 0; }
    void recycler_get_content(t_size, metadb_handle_list_ref) override {}
    void recycler_get_name(t_size, pfc::string_base &) override {}
    t_uint32 recycler_get_id(t_size) override { return 0; }
    void recycler_purge(const bit_array &) override {}
    void recycler_restore(t_size) override {}
    void playlist_get_sideinfo(t_size, stream_writer *, abort_callback &) override {}
    t_size create_playlist_ex(const char *, t_size, t_size, metadb_handle_list_cref, stream_reader *, abort_callback &) override { return SIZE_MAX; }
};

/// Without GUIDs it is what foobar2000 had before 2.0.
struct SyncPlaylistsService : service_impl_t<SyncPlaylists> {
    bool service_query(service_ptr &out, const GUID &id) override {
        if (!local().hasGuids && id == playlist_manager_v5::class_guid) return false;
        return service_impl_t<SyncPlaylists>::service_query(out, id);
    }
};

/// Windows has more to implement, see TidalSyncTests.cpp.
struct SyncImports : playlist_incoming_item_filter_v2 {
    void process_locations_async(const pfc::list_base_const_t<const char *> &paths, t_uint32 flags, const char *restricted, const char *excluded, fb2k::hwnd_t parent,
                                 process_locations_notify_ptr notify) override {
        Import import{{}, notify};
        for (t_size i = 0; i < paths.get_count(); ++i) import.paths.push_back(paths[i]);
        SyncPlaylists::note("import" + joined(import.paths) + ", flags " + std::to_string(flags) + (restricted || excluded || parent ? " and more" : ""));
        local().imports.push_back(std::move(import));
    }
    // Not asked for.
    bool filter_items(metadb_handle_list_cref, metadb_handle_list_ref) override { return false; }
    bool process_locations(const pfc::list_base_const_t<const char *> &, pfc::list_base_t<metadb_handle_ptr> &, bool, const char *, const char *, fb2k::hwnd_t) override { return false; }
};

/// Whether foobar2000's own queue runs this. It isn't the executor's: see
/// SaverHost::onHostMain.
inline bool &isInHostQueue() {
    static bool is = false;
    return is;
}
struct MainThread : main_thread_callback_manager {
    void add_callback(service_ptr_t<main_thread_callback> callback) override {
        executor()->postMain([callback] {
            const bool before = std::exchange(isInHostQueue(), true);
            callback->callback_run();
            isInHostQueue() = before;
        });
    }
};

// MARK: TIDAL

struct RemoteList {
    std::string uuid, title;
    std::vector<std::string> tracks;
    int version = 1;  // its ETag
};
struct RemoteFolder {
    std::string id, name;
    std::vector<std::string> uuids;
    std::string parent = "root";
};
struct RemoteAlbum {
    std::string id, title;
    std::vector<std::string> tracks;
};

/// An answer in place of the account's own.
struct Answer {
    int status = 200;
    std::string body = {};
    Headers headers = {};
    std::string networkError = {};  // instead of an answer
};

struct Waiting {
    std::string key;  // "GET /v1/..." without the query
    HttpRequest request;
    CancelToken cancel;
    HttpDone done;
};

struct Account {
    std::vector<RemoteList> lists;
    std::vector<RemoteFolder> folders;
    std::vector<std::string> favorites;
    std::vector<RemoteAlbum> albums;
    std::map<std::string, std::string> isrcs;  // track -> ISRC
    int created = 0;

    std::map<std::string, std::deque<Answer>> instead;  // by key, used up one by one
    std::set<std::string> always;                       // keys whose last answer stays
    std::set<std::string> late;                         // keys that wait until nothing else does
    std::map<std::string, std::function<void()>> before;  // run once, on the main thread, before that answer
    bool newestFirst = false;
    bool answersTwice = false;
    bool isClosed = false;  // the client

    std::deque<Waiting> waiting;

    RemoteList *find(const std::string &uuid) {
        for (RemoteList &l : lists) {
            if (l.uuid == uuid) return &l;
        }
        return nullptr;
    }
};
inline Account &account() {
    static Account &a = *new Account;
    return a;
}

inline std::string withoutCountry(std::string s) {
    for (const char *part : {"?countryCode=US&", "&countryCode=US", "?countryCode=US"}) {
        s = text::replaceAll(s, part, std::string_view(part).ends_with('&') ? "?" : "");
    }
    return s;
}
/// Path and query, or the whole address for another host.
inline std::string shownUrl(const std::string &url) { return withoutCountry(text::replaceAll(url, "https://api.tidal.com", "")); }

inline std::string jsonText(const std::string &s) { return writeJson(Json::string(s)); }
inline std::string trackJson(const std::string &id) {
    const auto isrc = account().isrcs.find(id);
    return "{\"id\":" + id + ",\"title\":\"T" + id + "\",\"duration\":1" + (isrc == account().isrcs.end() ? "" : ",\"isrc\":" + jsonText(isrc->second)) + "}";
}

/// One page of `all`, whose entries are JSON.
inline std::string pageJson(const std::vector<std::string> &all, const std::string &query) {
    std::size_t limit = 1000, offset = 0;
    for (const auto &[name, value] : url::parseQuery(query)) {
        if (name == "limit") limit = static_cast<std::size_t>(std::stoi(*value));
        if (name == "offset") offset = static_cast<std::size_t>(std::stoi(*value));
    }
    std::vector<std::string> some;
    for (std::size_t i = offset; i < std::min(all.size(), offset + limit); ++i) some.push_back(all[i]);
    return "{\"totalNumberOfItems\":" + std::to_string(all.size()) + ",\"items\":[" + text::join(some, ",") + "]}";
}
inline std::string tracksJson(const std::vector<std::string> &ids, const std::string &query) {
    std::vector<std::string> all;
    for (const std::string &id : ids) all.push_back("{\"item\":" + trackJson(id) + "}");
    return pageJson(all, query);
}

inline Answer ownAnswer(const HttpRequest &request) {
    Account &a = account();
    const std::string url = shownUrl(request.url);
    const std::size_t mark = url.find('?');
    const std::string path = url.substr(0, mark), query = mark == std::string::npos ? "" : url.substr(mark + 1);
    const std::vector<std::string_view> parts = text::split(path, "/");  // "", "v1", ...
    const std::string body(request.body.begin(), request.body.end());
    const auto field = [&](std::string_view from, std::string_view wanted) {
        for (const auto &[name, value] : url::parseQuery(from)) {
            if (name == wanted) return value.value_or("");
        }
        return std::string();
    };

    if (path == "/v1/users/1/playlists" && request.method == "GET") {
        std::vector<std::string> all;
        for (const RemoteList &l : a.lists) all.push_back("{\"uuid\":" + jsonText(l.uuid) + ",\"title\":" + jsonText(l.title) + "}");
        return {.body = pageJson(all, query)};
    }
    if (path == "/v1/users/1/playlists") {
        const std::string uuid = "new-" + std::to_string(++a.created), title = field(body, "title");
        a.lists.push_back({uuid, title, {}});
        return {.status = 201, .body = "{\"uuid\":" + jsonText(uuid) + ",\"title\":" + jsonText(title) + "}"};
    }
    if (path == "/v1/users/1/favorites/tracks") return {.body = tracksJson(a.favorites, query)};
    if (path == "/v1/users/1/favorites/albums") {
        std::vector<std::string> all;
        for (const RemoteAlbum &l : a.albums) all.push_back("{\"item\":{\"id\":" + l.id + ",\"title\":" + jsonText(l.title) + "}}");
        return {.body = pageJson(all, query)};
    }
    if (path == "/v2/my-collection/playlists/folders") {
        const std::string parent = field(query, "folderId");
        std::vector<std::string> all;
        for (const RemoteFolder &f : a.folders) {
            if (f.parent == parent) all.push_back("{\"itemType\":\"FOLDER\",\"data\":{\"id\":" + jsonText(f.id) + ",\"name\":" + jsonText(f.name) + "}}");
            if (f.id != parent) continue;
            for (const std::string &uuid : f.uuids) all.push_back("{\"itemType\":\"PLAYLIST\",\"data\":{\"uuid\":" + jsonText(uuid) + "}}");
        }
        return {.body = "{\"items\":[" + text::join(all, ",") + "],\"cursor\":null}"};
    }
    if (parts.size() == 5 && parts[2] == "albums" && parts[4] == "tracks") {
        for (const RemoteAlbum &l : a.albums) {
            if (l.id == parts[3]) return {.body = tracksJson(l.tracks, query)};
        }
    }
    if (parts.size() == 4 && parts[2] == "tracks") return {.body = trackJson(std::string(parts[3]))};
    if (parts.size() >= 4 && parts[2] == "playlists") {
        RemoteList *const list = a.find(std::string(parts[3]));
        if (!list) return {.status = 404};
        const std::string etag = "\"v" + std::to_string(list->version) + "\"";
        if (parts.size() == 4) return {.body = "{\"uuid\":" + jsonText(list->uuid) + "}", .headers = {{"ETag", etag}}};
        if (parts[4] == "tracks") return {.body = tracksJson(list->tracks, query)};
        if (parts[4] == "items" && request.method == "POST") {
            if (header(request.headers, "If-None-Match") != etag) return {.status = 412};
            const std::string added = field(body, "trackIds");
            for (const std::string_view id : text::split(added, ",")) list->tracks.emplace_back(id);
            ++list->version;
            return {.body = "{\"lastUpdated\":1}"};
        }
    }
    if (path == "https://openapi.tidal.com/v2/tracks") {
        std::vector<std::string> all;
        for (const auto &[id, isrc] : a.isrcs) {
            if (isrc == field(query, "filter[isrc]")) all.push_back("{\"id\":\"" + id + "\",\"type\":\"tracks\"}");
        }
        return {.body = "{\"data\":[" + text::join(all, ",") + "]}"};
    }
    return {.status = 404};
}

struct SyncServer final : HttpClient {
    static std::string keyOf(const HttpRequest &request) { return request.method + " " + player::withoutQuery(shownUrl(request.url)); }

    void send(HttpRequest request, CancelToken cancel, HttpDone done) override {
        std::string said = request.method + " " + shownUrl(request.url);
        if (!request.body.empty()) said += " " + std::string(request.body.begin(), request.body.end());
        for (const auto &[name, value] : request.headers) {
            if (name == "If-None-Match") said += ", " + name + " " + value;
        }
        line(said);
        const std::string key = keyOf(request);
        account().waiting.push_back({key, std::move(request), std::move(cancel), std::move(done)});
    }
    Result<HttpResponse> sendAndWait(HttpRequest, const std::function<bool()> &) override { return Error{ErrorKind::Failed, 0, "not asked for"}; }

    /// The answer, on a thread that isn't the main one.
    static void answer(const Waiting &waiting) {
        Account &a = account();
        if (const auto found = a.before.find(waiting.key); found != a.before.end()) {
            const auto run = std::move(found->second);
            a.before.erase(found);
            run();
        }
        std::optional<Answer> chosen;
        if (const auto found = a.instead.find(waiting.key); found != a.instead.end() && !found->second.empty()) {
            chosen = found->second.front();
            if (found->second.size() > 1 || !a.always.contains(waiting.key)) found->second.pop_front();
        }
        Result<HttpResponse> result = Error{ErrorKind::Cancelled, 0, "cancelled"};
        std::string said = "cancelled";
        if (!waiting.cancel.cancelled() && !a.isClosed) {
            if (!chosen) chosen = ownAnswer(waiting.request);
            if (chosen->networkError.empty()) {
                HttpResponse response = FakeHttp::text(chosen->status, chosen->body);
                response.headers = chosen->headers;
                result = response;
                said = std::to_string(chosen->status);
            } else {
                result = Error{ErrorKind::Failed, -1005, chosen->networkError};
                said = "no connection";
            }
        }
        line("< " + said + " " + waiting.key);
        executor()->post(Priority::Utility, [result, done = waiting.done, twice = a.answersTwice] {
            done(result);
            if (twice) done(result);
        });
    }
};

}
JL_COMPONENT_END
