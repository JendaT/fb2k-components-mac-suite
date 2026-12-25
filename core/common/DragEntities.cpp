#include "common/DragEntities.h"

#include "common/Codec.h"
#include "common/Url.h"

JL_COMPONENT_BEGIN(drag)
namespace {

struct JsonTree {
    using Value = const Json*;
    using Text = std::string_view;                     // into the items, which the caller keeps
    static bool isText(Value v) { return v->asString() != nullptr; }
    static bool isNumber(Value v) { return v->isNumber() || v->type() == Json::Type::Bool; }
    static bool isArray(Value v) { return v->asArray() != nullptr; }
    static bool isObject(Value v) { return v->asObject() != nullptr; }
    static std::int64_t wholeOf(Value v) { return v->numberAsInt().value_or(0); }
    static double realOf(Value v) { return v->numberAsDouble().value_or(0); }
    static std::size_t count(Value v) { return v->asArray()->size(); }
    static Value at(Value v, std::size_t i) { return &(*v->asArray())[i]; }
    static Value field(Value v, Key key) { return v->find(keyName(key)); }
    template <class Test> static bool everyField(Value v, Test&& test) {
        for (const Json::Member& member : *v->asObject()) {
            if (!test(&member.value)) return false;
        }
        return true;
    }
    static Text textOf(Value v) { return *v->asString(); }
    static bool sameText(Text a, Text b) { return a == b; }
    static bool startsWith(Text text, std::string_view prefix) { return text.starts_with(prefix); }
    static bool isLonger(Text text, std::size_t length) { return text.size() > length; }
};

} // namespace

std::string newDragId() { return Uuid::random().text(true); }

Json entitiesJson(int version, const std::string& dragId, const std::vector<Entity>& entities) {
    struct Put {
        Json& entry;
        void set(Key key, Json value) const { entry.set(std::string(keyName(key)), std::move(value)); }
        void operator()(Key key, int v) const { set(key, Json::integer(v)); }
        void operator()(Key key, std::uint32_t v) const { set(key, Json::integer(v)); }
        void operator()(Key key, std::uint64_t v) const { set(key, Json::integer(static_cast<std::int64_t>(v))); }
        void operator()(Key key, const std::string& v) const { set(key, Json::string(v)); }
        void operator()(Key key, const std::optional<std::string>& v) const { set(key, Json::string(*v)); }
        void operator()(Key key, const std::optional<std::vector<Content>>& v) const {
            Json list = Json::array();
            for (const Content& content : *v) {
                Json one = Json::object();
                one.set(std::string(keyName(Key::Location)), Json::string(content.location));
                one.set(std::string(keyName(Key::Subsong)), Json::integer(content.subsong));
                list.push(std::move(one));
            }
            set(key, std::move(list));
        }
    };
    Json list = Json::array();
    for (const Entity& entity : entities) {
        Json entry = Json::object();
        writeEntity(version, dragId, entity, Put{entry});
        list.push(std::move(entry));
    }
    return list;
}

std::optional<OrderedDrop> readEntities(const std::vector<DragItem>& items, std::size_t cap) {
    if (std::none_of(items.begin(), items.end(), [](const DragItem& item) { return item.entities.has_value(); })) {
        return std::nullopt;
    }
    std::vector<std::string> urls(items.size());       // what the views of a location taken from a URL point into
    EntityReader<JsonTree> reader(items.size(), cap);
    for (std::size_t i = 0; i < items.size(); i++) {
        if (items[i].entities && !reader.add(i, &*items[i].entities)) break;
    }
    const auto read = reader.finish([&](std::size_t i) -> std::optional<std::string_view> {
        std::optional<std::string> location = items[i].url ? locationOfUrl(items[i].url()) : std::nullopt;
        if (!location) return std::nullopt;
        urls[i] = std::move(*location);
        return urls[i];
    });
    return OrderedDrop{{read.locations.begin(), read.locations.end()}, read.subsongs, read.allLocal, read.rejected};
}

bool isAllowedLocation(std::string_view location) { return isAllowedLocation<JsonTree>(location); }
bool isLocalLocation(std::string_view location) { return isLocalLocation<JsonTree>(location); }

std::optional<std::string> locationOfUrl(const std::string& url) {
    if (url.empty()) return std::nullopt;
    if (!url.starts_with("file:")) return url;
    const std::optional<std::string> path = url::pathOfFileUrl(url);
    if (!path || path->empty()) return std::nullopt;
    return "file://" + *path;
}

JL_COMPONENT_END
