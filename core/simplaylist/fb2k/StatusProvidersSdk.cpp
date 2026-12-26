//
//  StatusProvidersSdk.cpp
//

#include "StatusProvidersSdk.h"

#include "SDKGuard.h"

#include <string_view>
#include <type_traits>

JL_COMPONENT_BEGIN(simplaylist)

// --- C1: the Core model's mirror types (D1) carry the header's values ---

static_assert(std::is_same_v<std::underlying_type_t<jl_status_state>, uint32_t>, "jl_status_state is a uint32_t");
static_assert(static_cast<uint32_t>(status::State::Queued) == jl_status_queued, "State::Queued");
static_assert(static_cast<uint32_t>(status::State::Running) == jl_status_running, "State::Running");
static_assert(static_cast<uint32_t>(status::State::Succeeded) == jl_status_succeeded, "State::Succeeded");
static_assert(static_cast<uint32_t>(status::State::Failed) == jl_status_failed, "State::Failed");

static_assert(std::is_same_v<std::underlying_type_t<jl_icon_id>, uint32_t>, "jl_icon_id is a uint32_t");
static_assert(static_cast<uint32_t>(status::Icon::None) == jl_icon_none, "Icon::None");
static_assert(static_cast<uint32_t>(status::Icon::CircleOpen) == jl_icon_circle_open, "Icon::CircleOpen");
static_assert(static_cast<uint32_t>(status::Icon::CircleLeftHalf) == jl_icon_circle_left_half, "Icon::CircleLeftHalf");
static_assert(static_cast<uint32_t>(status::Icon::CircleRightHalf) == jl_icon_circle_right_half, "Icon::CircleRightHalf");
static_assert(static_cast<uint32_t>(status::Icon::CircleFilled) == jl_icon_circle_filled, "Icon::CircleFilled");
static_assert(static_cast<uint32_t>(status::Icon::Warning) == jl_icon_warning, "Icon::Warning");
static_assert(static_cast<uint32_t>(status::Icon::Cross) == jl_icon_cross, "Icon::Cross");
static_assert(static_cast<uint32_t>(status::Icon::Check) == jl_icon_check, "Icon::Check");
static_assert(static_cast<uint32_t>(status::Icon::ArrowRight) == jl_icon_arrow_right, "Icon::ArrowRight");
static_assert(status::kKnownIconCount == static_cast<uint32_t>(jl_icon_arrow_right) + 1,
              "kKnownIconCount: the icons the header has, None included");

// The raw values lineFrom and itemFrom take hold the header's fields with nothing lost.
static_assert(std::is_same_v<decltype(jl_status_line::done), uint32_t> &&
                  std::is_same_v<decltype(jl_status_line::total), uint32_t>,
              "jl_status_line's progress");
static_assert(std::is_same_v<decltype(jl_status_item::id), uint64_t> &&
                  std::is_same_v<decltype(jl_status_item::done), uint32_t> &&
                  std::is_same_v<decltype(jl_status_item::total), uint32_t> &&
                  std::is_same_v<decltype(jl_status_item::started_ms), int64_t> &&
                  std::is_same_v<decltype(jl_status_item::ended_ms), int64_t>,
              "jl_status_item's numbers");

// The one callback every provider is given (D2). Made when they are found and never freed: unregister_status_callback
// doesn't synchronize with a call in flight, so a provider may call it after the host has unregistered it (the header's
// contract, as with shared/jl_decorator_api.h's invalidate callback).
class StatusCallbackAdapter final : public jl_status_callback {
public:
    explicit StatusCallbackAdapter(std::function<void()> changed) : m_changed(std::move(changed)) {}
    void on_status_changed() override { m_changed(); }

private:
    const std::function<void()> m_changed;
};

size_t StatusProvidersSdk::find(std::function<void()> changed) {
    guarded("Status provider enumeration", [&] {
        for (auto provider : jl_status_provider::enumerate()) m_providers.push_back(provider);
    });
    if (m_providers.empty()) return 0;
    m_adapter = new StatusCallbackAdapter(std::move(changed));
    for (const jl_status_provider::ptr &provider : m_providers) {
        guarded("Status provider register", [&] { provider->register_status_callback(m_adapter); });
    }
    FB2K_console_formatter() << "[SimPlaylist] " << (unsigned)m_providers.size() << " status provider(s) registered";
    return m_providers.size();
}

bool StatusProvidersSdk::line(size_t index, status::Line &out) {
    jl_status_line raw;
    bool answered = false;
    const bool ran = guarded("Status provider status_line", [&] { answered = m_providers[index]->status_line(raw); });
    if (!ran || !answered) return false;
    status::RawLine line;
    line.text = std::string_view(raw.text.c_str(), raw.text.length());
    line.done = raw.done;
    line.total = raw.total;
    line.icon = static_cast<uint32_t>(raw.icon);
    line.state = static_cast<uint32_t>(raw.state);
    out = status::lineFrom(line);
    return true;
}

std::vector<status::Item> StatusProvidersSdk::items(size_t index) {
    std::vector<status::Item> items;
    pfc::list_t<jl_status_item> raw;
    if (!guarded("Status provider status_items", [&] { m_providers[index]->status_items(raw); })) return items;
    items.reserve(raw.get_count());
    for (t_size i = 0; i < raw.get_count(); i++) {
        const jl_status_item &source = raw[i];
        status::RawItem item;
        item.id = source.id;
        item.title = std::string_view(source.title.c_str(), source.title.length());
        item.detail = std::string_view(source.detail.c_str(), source.detail.length());
        item.state = static_cast<uint32_t>(source.state);
        item.done = source.done;
        item.total = source.total;
        item.startedMs = source.started_ms;
        item.endedMs = source.ended_ms;
        items.push_back(status::itemFrom(item));
    }
    return items;
}

void StatusProvidersSdk::takeBack() {
    if (!m_adapter) return;
    for (const jl_status_provider::ptr &provider : m_providers) {
        guarded("Status provider unregister", [&] { provider->unregister_status_callback(m_adapter); });
    }
}

void StatusProvidersSdk::forget() {
    takeBack();
    m_providers.clear();
}

bool StatusProvidersSdk::guarded(const char *what, const std::function<void()> &body) {
    return runGuarded(what, body);
}

JL_COMPONENT_END
