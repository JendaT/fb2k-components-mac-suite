//
//  RowDecorators.cpp
//  foo_simplaylist_mac
//

#include "RowDecorators.h"

#include "SDKGuard.h"
#include "common/ShutdownGate.h"
#include "common/Text.h"

#include <atomic>
#include <exception>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

RowDecorationData dataOf(const jl_row_decoration &row) {
    return {row.bg_tint, row.icon, row.icon_color, row.tooltip.c_str(), row.strikethrough};
}

// With nothing to read. A byte order mark is as good as nothing: a menu would show an item without a name.
bool isBlank(const std::string &title) { return title.empty() || title == "\xEF\xBB\xBF"; }

uintptr_t keyOf(const metadb_handle_ptr &track) { return reinterpret_cast<uintptr_t>(track.get_ptr()); }

// call, with what it throws said. False if it threw.
template <class Call>
bool asked(const std::string &provider, const char *what, const Call &call) {
    try {
        call();
        return true;
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[SimPlaylist] decorator provider " << provider.c_str() << "threw in " << what << "(): " << e.what();
    } catch (...) {
        console::error((std::string("[SimPlaylist] decorator provider threw in ") + what + "()").c_str());
    }
    return false;
}

}  // namespace

// Unregistering doesn't wait for a call that is on its way (jl_decorator_api.h), so this outlives its owner: a few bytes
// that are never freed for each panel closed.
class RowDecorators::Listener final : public jl_decoration_invalidate_callback {
public:
    Listener(const Host &host, RowDecorators *owner) : m_executor(host.executor), m_gate(host.gate), m_owner(owner) {}

    void on_decorations_invalidated(metadb_handle_list_cref affected) override {
        if (!m_owner.load()) return;
        m_executor.postMain([this, tracks = std::make_shared<const metadb_handle_list>(affected)] {
            RowDecorators *owner = m_owner.load();
            if (m_gate.isShuttingDown() || !owner) return;
            if (tracks->get_count() == 0) {
                owner->m_host.answers.invalidateAll();
                owner->m_host.answers.clearGroups();
                owner->m_requests.answersChanged();
                owner->m_host.changed();
            } else {
                owner->forget(*tracks);
            }
        });
    }
    // Main.
    void leave() { m_owner.store(nullptr); }

private:
    Executor &m_executor;
    QuitGate &m_gate;
    std::atomic<RowDecorators *> m_owner;  // followed on main alone
};

namespace {

// What a batch has from the host, which goes with the batch's place in the gate. The hops to main have none of it.
struct Batch {
    std::vector<jl_row_decorator_provider::ptr> providers;
    metadb_handle_list tracks;
};
using HeldBatch = GateHeld<Batch, QuitGate>;

}  // namespace

std::unique_ptr<RowDecorators> RowDecorators::make(Host host) {
    Providers providers;
    for (auto provider : jl_row_decorator_provider::enumerate()) providers.push_back(provider);
    if (providers.empty()) return nullptr;
    return std::unique_ptr<RowDecorators>(new RowDecorators(std::move(host), std::move(providers)));
}

RowDecorators::RowDecorators(Host host, Providers providers)
    : m_host(std::move(host)),
      m_lane(m_host.executor.makeLane("com.foobar2000.simplaylist.decorations", Priority::UserInitiated)),
      m_providers(std::move(providers)),
      m_listener(new Listener(m_host, this)) {
    for (auto &provider : m_providers) {
        runGuarded("Decorator provider register", [&] { provider->register_invalidate_callback(m_listener); });
    }
    FB2K_console_formatter() << "[SimPlaylist] " << (unsigned)m_providers.size() << " row decorator provider(s) registered";
}

void RowDecorators::shutdown() {
    m_listener->leave();
    for (auto &provider : m_providers) {
        runGuarded("Decorator provider unregister", [&] { provider->unregister_invalidate_callback(m_listener); });
    }
    m_providers.clear();
    m_kept.clear();
    m_menuTracks.remove_all();
}

void RowDecorators::prepareTracks(const std::vector<IndexRange> &places, size_t playlist) {
    // A draw during teardown doesn't get to call the playlist manager or queue a batch.
    if (m_host.gate.isShuttingDown()) return;
    if (m_providers.empty() || places.empty()) return;

    DecorationAnswers &answers = m_host.answers;
    if (answers.entryCount() > kMaxDecoratedHandles) {
        answers.invalidateAll();
        answers.clearBindings();
        m_kept.clear();
        m_requests.answersChanged();
        // The rows on screen would stay undecorated until the next scroll.
        m_host.changed();
    }

    auto manager = playlist_manager::get();
    const size_t count = manager->playlist_get_item_count(playlist);
    metadb_handle_list batch;
    std::vector<uintptr_t> keys;
    for (const IndexRange &range : places) {
        for (size_t place = range.begin; place < range.end && place < count; place++) {
            std::optional<uintptr_t> key = answers.handle((int64_t)place);
            if (!key) {
                metadb_handle_ptr track;
                if (!manager->playlist_get_item_handle(track, playlist, place)) continue;
                key = keyOf(track);
                m_kept[*key] = track;
                answers.bind((int64_t)place, *key);
            }
            if (answers.hasEntry(*key)) continue;
            const auto kept = m_kept.find(*key);
            if (kept == m_kept.end() || !m_requests.ask(*key)) continue;
            batch.add_item(kept->second);
            keys.push_back(*key);
        }
    }
    if (keys.empty()) return;

    auto done = m_life.guard([this, keys = std::move(keys), askedAt = m_requests.generation()](const FirstAnswers &found) {
        // A stale answer is dropped, as its keys may be nobody's by now; the redraw asks for these rows again.
        if (m_requests.answered(keys, askedAt)) {
            for (size_t i = 0; i < keys.size(); i++) m_host.answers.set(keys[i], found.merged()[i]);
        }
        m_host.changed();
    });
    auto held = std::make_shared<HeldBatch>(m_host.gate, Batch{m_providers, std::move(batch)});
    m_lane->post([&executor = m_host.executor, &gate = m_host.gate, held = std::move(held), done = std::move(done)] {
        // Batches still queued at quit stop here, and on_quit's wait covers all of them.
        if (gate.isShuttingDown()) return;
        const metadb_handle_list &tracks = held->value().tracks;
        const size_t count = tracks.get_count();
        FirstAnswers found(count);
        for (auto &provider : held->value().providers) {
            if (gate.isShuttingDown()) return;
            pfc::list_t<jl_row_decoration> rows;
            if (!asked("", "decorate", [&] { provider->decorate(tracks, rows); })) continue;
            if (rows.get_count() != count) {
                FB2K_console_formatter() << "[SimPlaylist] decorator provider returned " << (unsigned)rows.get_count()
                                         << " decorations for " << (unsigned)count << " items; batch skipped";
                continue;
            }
            for (size_t i = 0; i < count; i++) found.add(i, rows[i].pending, dataOf(rows[i]));
        }
        executor.postMain([&gate, found = std::move(found), done]() mutable {
            // A hop queued before on_quit runs after it. The panels are on their way out.
            if (!gate.isShuttingDown()) done(found);
        });
    });
}

void RowDecorators::prepareGroup(int64_t group, const std::string &header, IndexRange places, size_t playlist) {
    if (m_host.gate.isShuttingDown()) return;
    if (m_providers.empty()) return;
    if (m_host.answers.isGroupResolved(group) || m_requests.isAskingGroup(group)) return;

    auto manager = playlist_manager::get();
    const size_t count = manager->playlist_get_item_count(playlist);
    metadb_handle_list members;
    for (size_t place = places.begin; place < places.end && place < count && members.get_count() < kMaxGroupMembersAsked; place++) {
        metadb_handle_ptr track;
        if (manager->playlist_get_item_handle(track, playlist, place)) members.add_item(track);
    }
    if (members.get_count() == 0) return;
    m_requests.askGroup(group);

    auto done = m_life.guard([this, group, askedAt = m_requests.generation()](const std::optional<GroupDecorationData> &found) {
        if (!m_requests.groupAnswered(group, askedAt)) {
            // The number may be another group's now. The next draw asks again.
            m_host.changed();
            return;
        }
        m_host.answers.setGroup(group, found);
        if (found) m_host.changed();
    });
    auto held = std::make_shared<HeldBatch>(m_host.gate, Batch{m_providers, std::move(members)});
    m_lane->post([&executor = m_host.executor, &gate = m_host.gate, header, held = std::move(held), done = std::move(done)] {
        if (gate.isShuttingDown()) return;
        const metadb_handle_list &tracks = held->value().tracks;
        jl_group_key key;
        key.header_text = header.c_str();
        key.first_member = tracks[0];
        std::optional<GroupDecorationData> found;
        for (auto &provider : held->value().providers) {
            if (gate.isShuttingDown()) return;
            jl_group_decoration decoration;
            bool decorated = false;
            asked("", "decorate_group", [&] { decorated = provider->decorate_group(key, tracks, decoration); });
            if (!decorated) continue;
            found = GroupDecorationData{decoration.badge_text.c_str(), decoration.badge_color, decoration.icon};
            break;
        }
        executor.postMain([&gate, found = std::move(found), done]() mutable {
            if (!gate.isShuttingDown()) done(found);
        });
    });
}

void RowDecorators::mappingChanged() {
    m_host.answers.clearBindings();
    m_host.answers.invalidateAll();
    m_kept.clear();
    m_requests.groupsChanged();
}

void RowDecorators::groupsChanged() {
    m_host.answers.clearGroups();
    m_requests.groupsChanged();
}

void RowDecorators::tagsChanged(metadb_handle_list_cref tracks) {
    if (tracks.get_count() > 0) forget(tracks);
}

void RowDecorators::forget(metadb_handle_list_cref tracks) {
    std::vector<uintptr_t> keys;
    keys.reserve(tracks.get_count());
    for (size_t i = 0; i < tracks.get_count(); i++) keys.push_back(keyOf(tracks[i]));
    m_host.answers.invalidate(keys.data(), keys.size());
    m_host.answers.clearGroups();
    m_requests.answersChanged();
    m_host.changed();
}

std::vector<DecoratorAction> RowDecorators::actions(metadb_handle_list_cref tracks) {
    m_menuTracks.remove_all();
    std::vector<DecoratorAction> all;
    if (tracks.get_count() == 0) return all;
    for (size_t p = 0; p < m_providers.size(); p++) {
        pfc::list_t<jl_context_action> offered;
        if (!asked(std::to_string(p) + " ", "context_actions", [&] { m_providers[p]->context_actions(tracks, offered); })) continue;
        for (size_t i = 0; i < offered.get_count(); i++) {
            const std::string title = offered[i].title.c_str();
            if (isBlank(title) || !text::isValidUtf8(title)) continue;
            all.push_back({title, p, offered[i].action_id, offered[i].enabled});
        }
    }
    if (!all.empty()) m_menuTracks = tracks;
    return all;
}

void RowDecorators::run(size_t provider, uint32_t action) {
    if (provider >= m_providers.size()) return;
    asked("", "execute_context_action", [&] { m_providers[provider]->execute_context_action(action, m_menuTracks); });
    // One command a menu, so the tracks go now. After a menu that was cancelled they stay until the next: its closing may
    // come before its command.
    m_menuTracks.remove_all();
}

JL_COMPONENT_END
