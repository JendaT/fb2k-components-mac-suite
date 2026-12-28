#include "fb2k/SdkServices.h"
#include <algorithm>
#include <atomic>
#include <cstring>
#include <set>
#include <utility>
JL_BEGIN
namespace fb2kx {
namespace {
// Before the start and late in the shutdown there is no store: get() would end the process then. Its calls may throw, and
// what they throw needn't be a std::exception.
template <class T, class F> T asked(T fallback, F f) {
    try {
        const auto store = fb2k::configStore::tryGet();
        if (store.is_valid()) return f(*store);
    } catch (...) {}
    return fallback;
}

class SdkSettings final : public SettingsStore {
public:
    std::int64_t getInt(const std::string& key, std::int64_t fallback) override { return asked(fallback, [&](auto& s) { return static_cast<std::int64_t>(s.getConfigInt(key.c_str(), fallback)); }); }
    double getFloat(const std::string& key, double fallback) override { return asked(fallback, [&](auto& s) { return s.getConfigFloat(key.c_str(), fallback); }); }
    bool getBool(const std::string& key, bool fallback) override { return getInt(key, fallback ? 1 : 0) != 0; }
    std::string getString(const std::string& key, const std::string& fallback) override {
        return asked(fallback, [&](auto& s) { const fb2k::stringRef v = s.getConfigString(key.c_str(), nullptr); return v.is_valid() ? std::string(v->c_str()) : fallback; });
    }
    Bytes getBlob(const std::string& key) override {
        return asked(Bytes(), [&](auto& s) {
            const fb2k::memBlockRef v = s.getConfigBlob(key.c_str(), fb2k::memBlock::empty());
            return v.is_valid() && v->size() > 0 ? Bytes(v->begin(), v->end()) : Bytes();
        });
    }
    void setInt(const std::string& key, std::int64_t v) override { told(key, [&](auto& s) { s.setConfigInt(key.c_str(), v); }); }
    void setFloat(const std::string& key, double v) override { told(key, [&](auto& s) { s.setConfigFloat(key.c_str(), v); }); }
    void setBool(const std::string& key, bool v) override { setInt(key, v ? 1 : 0); }
    void setString(const std::string& key, const std::string& v) override { told(key, [&](auto& s) { s.setConfigString(key.c_str(), v.c_str()); }); }
    void setBlob(const std::string& key, ByteView v) override { told(key, [&](auto& s) { s.setConfigBlob(key.c_str(), static_cast<const void*>(v.data()), v.size()); }); }
    void erase(const std::string& key) override {                  // the store has a table for each type
        std::string why;                                           // of the last that failed: the others are deleted all the same
        for (const auto call : {&fb2k::configStore::deleteConfigInt, &fb2k::configStore::deleteConfigString, &fb2k::configStore::deleteConfigFloat, &fb2k::configStore::deleteConfigBlob})
            if (std::string bad = attempted([&](auto& s) { (s.*call)(key.c_str()); }); !bad.empty()) why = std::move(bad);
        if (!why.empty() && failed_) failed_(key, why);
    }
    std::vector<std::string> keys(const std::string& prefix) override {
        const std::size_t dot = prefix.rfind('.');
        if (dot == std::string::npos) return {};
        return asked(std::vector<std::string>(), [&](auto& s) {
            std::set<std::string> found;                           // sorted, and once although two types may have the name
            const fb2k::arrayRef all = s.listDomainValues(prefix.substr(0, dot).c_str(), true);
            for (std::size_t i = 0; all.is_valid() && i < all->count(); ++i) {
                fb2k::string::ptr name;
                const auto item = all->itemAt(i);
                if (item.is_valid() && item->service_query_t(name) && std::string_view(name->c_str()).starts_with(prefix)) found.emplace(name->c_str());
            }
            return std::vector<std::string>(found.begin(), found.end());
        });
    }
    void transaction(const std::function<void()>& body) override {
        const fb2k::objRef scope = asked(fb2k::objRef(), [](auto& s) { return s.acquireTransactionScope(); });
        body();
    }
    void flush() override { asked(0, [](auto& s) { s.commitBlocking(); return 0; }); }

    void onFailedWrite(FailedWrite f) override { failed_ = std::move(f); }

    Presence presence(const std::string& key) override {
        return asked(Presence::Unreadable, [&](fb2k::configStore& s) {
            const char* k = key.c_str();
            const auto is = [](bool there) { return there ? Presence::Present : Presence::Absent; };
            if (s.getConfigString(k, nullptr).is_valid()) return Presence::Present;
            // Numbers and data have no "none": what gives two different fallbacks back isn't there.
            if (s.getConfigInt(k, 0) != 0 || s.getConfigInt(k, 1) != 1) return Presence::Present;
            if (s.getConfigFloat(k, 0) != 0 || s.getConfigFloat(k, 1) != 1) return Presence::Present;
            const auto given = [&](const char* fallback) {
                const fb2k::memBlockRef v = s.getConfigBlob(k, fb2k::memBlock::blockWithData(fallback, 1));
                return v.is_valid() && v->size() == 1 && std::memcmp(v->data(), fallback, 1) == 0;
            };
            return is(!given("a") || !given("b"));
        });
    }

private:
    // What went wrong, or nothing.
    template <class F> static std::string attempted(F f) {
        try {
            const auto store = fb2k::configStore::tryGet();
            if (!store.is_valid()) return "foobar2000's settings aren't open";
            f(*store);
            return {};
        } catch (const std::exception& e) {
            return std::string("exception: ") + e.what();          // never empty
        } catch (...) {
            return "unknown exception";
        }
    }
    template <class F> void told(const std::string& key, F f) {
        if (const std::string why = attempted(f); !why.empty() && failed_) failed_(key, why);
    }
    FailedWrite failed_;
};

class ConsoleLog final : public Log {
public:
    explicit ConsoleLog(const char* prefix) : prefix_(std::string(prefix) + ' ') {}
    void line(std::string_view text) override {
        try { console::print((prefix_ + std::string(text)).c_str()); } catch (...) {}
    }
    void error(std::string_view text) override {
        try { console::error((prefix_ + std::string(text)).c_str()); } catch (...) {}
    }
private:
    const std::string prefix_;
};

std::atomic<ForeignCatch> foreignCatch = nullptr;
}

std::shared_ptr<SettingsStore> makeSettingsStore() { return std::make_shared<SdkSettings>(); }
std::shared_ptr<Log> makeConsoleLog(const char* prefix) { return std::make_shared<ConsoleLog>(prefix); }

void setForeignCatch(ForeignCatch hook) { foreignCatch = hook; }
bool guarded(const char* where, const std::function<void()>& f) noexcept { bool aborted; return guarded(where, f, aborted); }
bool guarded(const char* where, const std::function<void()>& f, bool& aborted) noexcept {
    aborted = false;
    try {
        std::string what;
        try {
            const auto run = [](void* body) { (*static_cast<const std::function<void()>*>(body))(); };
            void* body = const_cast<std::function<void()>*>(&f);
            const ForeignCatch hook = foreignCatch;
            if (!hook) { run(body); return true; }
            if (hook(run, body, what)) return true;
        } catch (const exception_aborted&) {
            aborted = true;
            return false;
        } catch (const std::exception& e) {
            what = e.what();
        } catch (...) {
            what = "unknown exception";
        }
        console::print((std::string(where) + ": " + what).c_str());
    } catch (...) {}
    return false;
}

std::string evaluate(const titleformat_object::ptr& script, const metadb_handle_ptr& track) {
    if (script.is_empty() || track.is_empty()) return {};
    pfc::string8 out;
    track->format_title(nullptr, out, script, nullptr);
    return std::string(view(out));
}
std::string_view view(const pfc::string_base& s) { return {s.get_ptr(), s.length()}; }

Uuid fromGuid(const GUID& g) {
    Uuid u;
    for (int i = 0; i < 4; ++i) u.bytes[static_cast<std::size_t>(i)] = static_cast<std::uint8_t>(g.Data1 >> (24 - 8 * i));
    u.bytes[4] = static_cast<std::uint8_t>(g.Data2 >> 8); u.bytes[5] = static_cast<std::uint8_t>(g.Data2);
    u.bytes[6] = static_cast<std::uint8_t>(g.Data3 >> 8); u.bytes[7] = static_cast<std::uint8_t>(g.Data3);
    std::copy_n(g.Data4, 8, u.bytes.begin() + 8);
    return u;
}
GUID toGuid(const Uuid& u) {
    GUID g{};
    for (std::size_t i = 0; i < 4; ++i) g.Data1 = g.Data1 << 8 | u.bytes[i];
    g.Data2 = static_cast<decltype(g.Data2)>(u.bytes[4] << 8 | u.bytes[5]);
    g.Data3 = static_cast<decltype(g.Data3)>(u.bytes[6] << 8 | u.bytes[7]);
    std::copy_n(u.bytes.begin() + 8, 8, g.Data4);
    return g;
}

bool VisStreamPull::ensure() {
    if (stream_.is_valid()) return true;
    last_ = -1;
    const auto manager = visualisation_manager::tryGet();
    if (manager.is_empty()) return false;
    manager->create_stream(stream_, 0);
    if (stream_.is_empty()) return false;
    ++streams_;
    stream_->set_channel_mode(visualisation_stream_v2::channel_mode_default);
    stream_->request_backlog(options_.backlog);
    return true;
}
VisStreamPull::Pulled VisStreamPull::next(audio_chunk& into) {
    failed_ = continues_ = false;
    try {
        if (!ensure()) return Pulled::NoAudio;
        double now = 0;
        if (!stream_->get_absolute_time(now)) { last_ = -1; return Pulled::NotPlaying; }
        double from = last_ < 0 || now < last_ ? now - options_.firstWindow : last_;
        from = std::max({from, now - options_.maxWindow, 0.0});
        // Paused, or the clock hasn't moved: the end stays where it is, so that no sample is lost.
        if (now - from < 1e-4) return Pulled::NothingNew;
        const bool goesOn = std::exchange(complete_, false) && from == last_;
        const bool behind = stream_->get_chunk_absolute(into, from, now - from);
        const bool got = behind || stream_->get_chunk_absolute(into, now, now - from);
        last_ = now;
        if (!got || into.is_empty()) return Pulled::NoAudio;
        complete_ = behind;
        continues_ = goesOn && behind;
        return Pulled::Audio;
    } catch (...) {
        failed_ = true;
        complete_ = false;
        return Pulled::NoAudio;
    }
}
std::optional<double> VisStreamPull::now() {
    failed_ = false;
    double t = 0;
    try { if (ensure() && stream_->get_absolute_time(t)) return t; } catch (...) { failed_ = true; }
    return std::nullopt;
}
bool VisStreamPull::read(audio_chunk& into, double from, double length) {
    failed_ = false;
    if (from < 0) { length += from; from = 0; }
    try { return length > 0 && ensure() && stream_->get_chunk_absolute(into, from, length); } catch (...) { failed_ = true; return false; }
}
void VisStreamPull::wantBacklog(double seconds) {
    if (seconds <= options_.backlog) return;
    options_.backlog = seconds;
    try { if (stream_.is_valid()) stream_->request_backlog(seconds); } catch (...) {}
}
void VisStreamPull::hide() { if (options_.releaseWhenHidden) release(); }
void VisStreamPull::release() {
    last_ = -1;
    try { stream_.release(); } catch (...) {}
}

std::vector<float> stereo(const audio_chunk& chunk) {
    const std::size_t channels = chunk.get_channel_count(), frames = chunk.get_sample_count();
    const audio_sample* data = chunk.get_data();
    if (channels == 0 || !data) return {};
    std::vector<float> out(frames * 2);
    for (std::size_t i = 0; i < frames; ++i) {
        out[2 * i] = static_cast<float>(data[i * channels]);
        out[2 * i + 1] = static_cast<float>(data[i * channels + (channels > 1 ? 1 : 0)]);
    }
    return out;
}
}
JL_END
