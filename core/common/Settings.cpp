#include "common/Settings.h"
#include "common/Numbers.h"
#include <cmath>
#include <map>
#include <mutex>
JL_BEGIN
namespace {
class MemorySettings final : public SettingsStore {
public:
    std::int64_t getInt(const std::string& key, std::int64_t fallback) override { return get(key, fallback); }
    double getFloat(const std::string& key, double fallback) override { return get(key, fallback); }
    bool getBool(const std::string& key, bool fallback) override { return get<std::int64_t>(key, fallback ? 1 : 0) != 0; }
    std::string getString(const std::string& key, const std::string& fallback) override { return get(key, fallback); }
    Bytes getBlob(const std::string& key) override { return get(key, Bytes()); }
    void setInt(const std::string& key, std::int64_t v) override { set(key, v); }
    void setFloat(const std::string& key, double v) override { set(key, v); }
    void setBool(const std::string& key, bool v) override { set(key, std::int64_t{v ? 1 : 0}); }
    void setString(const std::string& key, const std::string& v) override { set(key, v); }
    void setBlob(const std::string& key, ByteView v) override { set(key, Bytes(v.begin(), v.end())); }
    void erase(const std::string& key) override { const std::lock_guard l(mutex_); values_.erase(key); }
    std::vector<std::string> keys(const std::string& prefix) override {
        std::vector<std::string> out;
        if (prefix.find('.') == std::string::npos) return out;     // as the real one
        const std::lock_guard l(mutex_);
        for (auto i = values_.lower_bound(prefix); i != values_.end() && i->first.starts_with(prefix); ++i) out.push_back(i->first);
        return out;
    }
    void transaction(const std::function<void()>& body) override { body(); }
    void flush() override {}
    Presence presence(const std::string& key) override { const std::lock_guard l(mutex_); return values_.contains(key) ? Presence::Present : Presence::Absent; }
private:
    template <class T> T get(const std::string& key, const T& fallback) {
        const std::lock_guard l(mutex_);
        const auto i = values_.find(key);
        const T* v = i == values_.end() ? nullptr : std::get_if<T>(&i->second);
        return v ? *v : fallback;
    }
    template <class T> void set(const std::string& key, T v) { const std::lock_guard l(mutex_); values_.insert_or_assign(key, std::move(v)); }

    std::mutex mutex_;
    std::map<std::string, std::variant<std::int64_t, double, std::string, Bytes>> values_;
};

bool isOffered(const SettingRow& row, double v) {
    for (const auto& [number, name] : row.choices)
        if (static_cast<double>(number) == v) return true;
    return false;
}
double clamped(const SettingRow& row, double v) { return v < row.low ? row.low : v > row.high ? row.high : v; }
}

std::unique_ptr<SettingsStore> makeMemorySettings() { return std::make_unique<MemorySettings>(); }

double storedSetting(const SettingRow& row, SettingsStore& store) {
    const double v = row.read ? row.read(store)
        : row.key.empty() ? row.fallback
        : row.decimals > 0 ? store.getFloat(row.key, row.fallback)
        : static_cast<double>(store.getInt(row.key, num::toInt64(row.fallback)));
    switch (row.kind) {
        case SettingRow::Kind::Toggle: return v != 0 ? 1 : 0;
        case SettingRow::Kind::Colour: return static_cast<double>(static_cast<std::uint32_t>(num::toInt64(v)));
        default: return v;
    }
}

double settingValue(const SettingRow& row, SettingsStore& store) {
    const double v = storedSetting(row, store);
    switch (row.kind) {
        case SettingRow::Kind::Choice: return isOffered(row, v) || row.choices.empty() ? v : static_cast<double>(row.choices.front().first);
        case SettingRow::Kind::Slider:
        case SettingRow::Kind::Integer: return clamped(row, v);
        default: return v;
    }
}

bool offersChoice(const SettingRow& row, SettingsStore& store, std::int64_t choice) {
    return isOffered(row, static_cast<double>(choice)) && (!row.offers || row.offers(store, choice));
}

bool changeSetting(const SettingRow& row, SettingsStore& store, double value) {
    if (std::isnan(value)) return false;
    double v = value;
    switch (row.kind) {
        case SettingRow::Kind::Toggle: v = value != 0 ? 1 : 0; break;
        case SettingRow::Kind::Slider: {
            const double step = row.step > 0 ? row.step : 1;
            v = clamped(row, (row.wholeSteps ? std::trunc(value / step) : std::round(value / step)) * step);
            break;
        }
        case SettingRow::Kind::Choice: 
            if (!isOffered(row, v) || (!offersChoice(row, store, num::toInt64(v)) && v != settingValue(row, store))) return false;
            break;
        case SettingRow::Kind::Integer: if (v != std::trunc(v) || (!row.accepts && v != clamped(row, v))) return false; break;
        default: break;
    }
    if (row.accepts && !row.accepts(store, v)) return false;
    if (row.write) row.write(store, v);
    else if (row.key.empty()) return true;
    else if (row.decimals > 0) store.setFloat(row.key, v);
    else store.setInt(row.key, num::toInt64(v));
    return true;
}

namespace {
std::string textOf(const SettingRow& row, SettingsStore& store, double (*value)(const SettingRow&, SettingsStore&)) {
    if (row.note && row.enabled && !row.enabled(store)) return row.note(store);
    const double v = value(row, store);
    return row.format ? row.format(v) : num::fixed(v, row.decimals) + row.unit;
}
}
std::string settingText(const SettingRow& row, SettingsStore& store) { return textOf(row, store, settingValue); }
std::string storedSettingText(const SettingRow& row, SettingsStore& store) { return textOf(row, store, storedSetting); }
JL_END
