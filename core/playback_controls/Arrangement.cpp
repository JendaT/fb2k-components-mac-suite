#include "playback_controls/Arrangement.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(playback_controls)

namespace {
constexpr std::string_view kFormat = "jl.playback-controls.arrangement";
constexpr double kVersion = 1;

template <class E> using Names = std::span<const std::pair<std::string_view, E>>;

constexpr std::pair<std::string_view, ItemType> kTypes[] = {
    {"previous", ItemType::Previous}, {"stop", ItemType::Stop}, {"play-pause", ItemType::PlayPause}, {"next", ItemType::Next},
    {"random", ItemType::Random}, {"jump-back", ItemType::JumpBack}, {"jump-forward", ItemType::JumpForward},
    {"stop-after-current", ItemType::StopAfterCurrent}, {"mute", ItemType::Mute}, {"volume", ItemType::Volume},
    {"seek", ItemType::Seek}, {"time", ItemType::Time}, {"text", ItemType::Text}, {"art", ItemType::Art},
    {"order", ItemType::Order}, {"selector", ItemType::Selector}, {"command", ItemType::Command}, {"space", ItemType::Space},
    {"divider", ItemType::Divider}, {"group", ItemType::Group}};
constexpr std::pair<std::string_view, ItemSize> kSizes[] = {
    {"small", ItemSize::Small}, {"medium", ItemSize::Medium}, {"large", ItemSize::Large}, {"extra", ItemSize::Extra}};
constexpr std::pair<std::string_view, Keep> kKeeps[] = {
    {"low", Keep::Low}, {"normal", Keep::Normal}, {"high", Keep::High}, {"always", Keep::Always}};
constexpr std::pair<std::string_view, TimeShown> kTimes[] = {
    {"elapsed", TimeShown::Elapsed}, {"remaining", TimeShown::Remaining}, {"total", TimeShown::Total},
    {"elapsed-total", TimeShown::ElapsedTotal}, {"custom", TimeShown::Custom}};
constexpr std::pair<std::string_view, Face> kFaces[] = {{"icon", Face::Icon}, {"text", Face::Text}, {"both", Face::Both}};
constexpr std::pair<std::string_view, bool> kMenus[] = {{"main", false}, {"context", true}};
constexpr std::pair<std::string_view, bool> kTargets[] = {{"playing", false}, {"selection", true}};
constexpr const char* kZones[] = {"left", "centre", "right"};

// Each take removes a field from `rest` if its value can be used. What can't stays there and so in the file.
template <class E> void take(Json& rest, const char* key, Names<E> names, E& out) {
    const Json* v = rest.find(key);
    const std::string* s = v ? v->asString() : nullptr;
    if (!s) return;
    for (const auto& [name, value] : names) {
        if (name != *s) continue;
        out = value;
        rest.erase(key);
        return;
    }
}
void take(Json& rest, const char* key, bool& out) {
    const Json* v = rest.find(key);
    const std::optional<bool> b = v ? v->asBool() : std::nullopt;
    if (!b) return;
    out = *b;
    rest.erase(key);
}
void take(Json& rest, const char* key, double low, double high, double& out) {
    const Json* v = rest.find(key);
    const std::optional<double> number = v ? v->asDouble() : std::nullopt;
    if (!number || std::isnan(*number)) return;
    out = std::clamp(*number, low, high);
    rest.erase(key);
}
bool take(Json& rest, const char* key, std::string& out) {
    const Json* v = rest.find(key);
    const std::string* s = v ? v->asString() : nullptr;
    if (!s) return false;
    out = *s;
    rest.erase(key);
    return true;
}
void take(Json& rest, const char* key, std::optional<Uuid>& out) {
    const Json* v = rest.find(key);
    const std::string* s = v ? v->asString() : nullptr;
    const std::optional<Uuid> id = s ? Uuid::parse(*s) : std::nullopt;
    if (!id) return;
    out = id;
    rest.erase(key);
}

template <class E> void put(Json& to, const char* key, Names<E> names, E value) {
    for (const auto& [name, v] : names) {
        if (v == value) return to.set(key, Json::string(std::string(name)));
    }
}
void put(Json& to, const char* key, const std::string& s) {
    if (!s.empty()) to.set(key, Json::string(s));
}
void put(Json& to, const char* key, const std::optional<Uuid>& id) {
    if (id) to.set(key, Json::string(id->text(false)));
}
void putRest(Json& to, const Json& rest) {
    const Json::Object* members = rest.asObject();
    if (!members) return;
    for (const Json::Member& m : *members) {
        if (!to.find(m.key)) to.set(m.key, m.value);
    }
}

class Reader {
public:
    std::size_t count = 0;

    void items(Json& rest, const char* key, std::vector<Item>& out, bool inGroup = false) {
        const Json* v = rest.find(key);
        const Json::Array* list = v ? v->asArray() : nullptr;
        if (!list) return;
        for (const Json& each : *list) {
            if (count > kMaxItems) return;                     // refused anyway
            out.push_back(item(each, inGroup));
        }
        rest.erase(key);
    }

private:
    Item item(const Json& json, bool inGroup) {
        const std::string type = json.stringOr("type");
        const auto known = std::find_if(std::begin(kTypes), std::end(kTypes), [&](const auto& t) { return t.first == type; });
        const bool usable = known != std::end(kTypes) && !(inGroup && known->second == ItemType::Group);
        Item i(usable ? known->second : ItemType::Unknown);
        i.id = static_cast<ItemId>(++count);
        i.rest = json;
        if (!usable) return i;

        Json& rest = i.rest;
        rest.erase("type");
        take<ItemSize>(rest, "size", kSizes, i.size);
        take<Keep>(rest, "keep", kKeeps, i.keep);
        switch (i.type) {
            case ItemType::PlayPause: take(rest, "disc", i.disc); break;
            case ItemType::JumpBack:
            case ItemType::JumpForward: {
                double seconds = i.seconds;
                take(rest, "seconds", 1, 600, seconds);
                i.seconds = static_cast<int>(std::lround(seconds));
                break;
            }
            case ItemType::Volume: take(rest, "width", 60, 400, i.width); break;
            case ItemType::Space:
                take(rest, "width", 2, 200, i.width);
                take(rest, "flexible", i.flexible);
                break;
            case ItemType::Time:
                take<TimeShown>(rest, "show", kTimes, i.show);
                take(rest, "format", i.format);
                break;
            case ItemType::Text: {
                take(rest, "top", i.top);
                std::string bottom;
                if (take(rest, "bottom", bottom)) i.bottom = std::move(bottom);
                break;
            }
            case ItemType::Selector:
                take(rest, "source", i.source);
                take(rest, "name", i.name);
                take(rest, "symbol", i.symbol);
                take<Face>(rest, "face", kFaces, i.face);
                break;
            case ItemType::Command:
                take<bool>(rest, "menu", kMenus, i.context);
                take<bool>(rest, "target", kTargets, i.selection);
                take(rest, "command", i.command);
                take(rest, "sub", i.sub);
                take(rest, "path", i.path);
                take(rest, "label", i.label);
                take(rest, "symbol", i.symbol);
                take<Face>(rest, "face", kFaces, i.face);
                break;
            case ItemType::Group:
                take(rest, "background", i.background);
                items(rest, "items", i.children, true);
                break;
            default: break;
        }
        return i;
    }
};

Json listOf(const std::vector<Item>& items);

Json jsonOf(const Item& i) {
    if (i.type == ItemType::Unknown) return i.rest;
    const Item usual(i.type);
    Json j = Json::object();
    put<ItemType>(j, "type", kTypes, i.type);
    if (i.size != usual.size) put<ItemSize>(j, "size", kSizes, i.size);
    if (i.keep != usual.keep) put<Keep>(j, "keep", kKeeps, i.keep);
    if (i.disc) j.set("disc", Json::boolean(true));
    if (i.seconds != usual.seconds) j.set("seconds", Json::integer(i.seconds));
    if (i.width != usual.width) j.set("width", Json::number(i.width));
    if (i.flexible) j.set("flexible", Json::boolean(true));
    if (i.show != usual.show) put<TimeShown>(j, "show", kTimes, i.show);
    put(j, "format", i.format);
    put(j, "top", i.top);
    if (i.bottom) j.set("bottom", Json::string(*i.bottom));
    put(j, "source", i.source);
    put(j, "name", i.name);
    if (i.type == ItemType::Command) {
        put<bool>(j, "menu", kMenus, i.context);
        put<bool>(j, "target", kTargets, i.selection);
    }
    put(j, "command", i.command);
    put(j, "sub", i.sub);
    put(j, "path", i.path);
    put(j, "label", i.label);
    put(j, "symbol", i.symbol);
    if (i.face != usual.face) put<Face>(j, "face", kFaces, i.face);
    if (i.background) j.set("background", Json::boolean(true));
    if (i.type == ItemType::Group) j.set("items", listOf(i.children));
    putRest(j, i.rest);
    return j;
}

Json listOf(const std::vector<Item>& items) {
    Json list = Json::array();
    for (const Item& i : items) list.push(jsonOf(i));
    return list;
}

Json jsonOf(const Arrangement& a) {
    Json j = Json::object();
    j.set("format", Json::string(std::string(kFormat)));
    j.set("version", Json::number(kVersion));
    j.set("id", Json::string(a.id));
    j.set("name", Json::string(a.name));
    j.set("spacing", Json::number(a.spacing));
    j.set("margins", Json::boolean(a.margins));
    j.set("rowGap", Json::number(a.rowGap));
    if (!a.lead.empty()) j.set("lead", listOf(a.lead));
    Json rows = Json::array();
    for (const Row& row : a.rows) {
        Json r = Json::object();
        for (std::size_t z = 0; z < row.zones.size(); z++) {
            if (!row.zones[z].empty()) r.set(kZones[z], listOf(row.zones[z]));
        }
        putRest(r, row.rest);
        rows.push(std::move(r));
    }
    j.set("rows", std::move(rows));
    if (!a.trail.empty()) j.set("trail", listOf(a.trail));
    putRest(j, a.rest);
    return j;
}

Error malformed(const char* why) { return {.kind = ErrorKind::Malformed, .message = why}; }
Error tooLarge(const char* why) { return {.kind = ErrorKind::TooLarge, .message = why}; }
}

Keep defaultKeep(ItemType type) {
    switch (type) {
        case ItemType::PlayPause: return Keep::Always;
        case ItemType::Previous:
        case ItemType::Next: return Keep::High;
        case ItemType::Selector:
        case ItemType::Command:
        case ItemType::Art: return Keep::Low;
        default: return Keep::Normal;
    }
}

Item::Item(ItemType t)
    : type(t), keep(defaultKeep(t)), width(t == ItemType::Volume ? 100 : t == ItemType::Space ? 12 : 0),
      face(t == ItemType::Selector ? Face::Text : Face::Icon) {}

Result<Arrangement> readArrangement(std::string_view text) {
    if (text.size() > kMaxTextBytes) return tooLarge("more than 64 KB");
    Result<Json> parsed = parseJson(text);
    if (!parsed) return parsed.error();
    Json& rest = parsed.value();
    if (rest.stringOr("format") != kFormat) return malformed("not an arrangement");
    const Json* version = rest.find("version");
    const std::optional<double> number = version ? version->asDouble() : std::nullopt;
    if (!number || *number < kVersion) return malformed("no version");
    if (*number > kVersion) return malformed("made by a newer version");
    const Json* list = rest.find("rows");
    const Json::Array* rows = list ? list->asArray() : nullptr;
    if (!rows || rows->empty()) return malformed("no rows");
    if (rows->size() > kMaxRows) return tooLarge("more than 3 rows");

    Arrangement a;
    Reader reader;
    reader.items(rest, "lead", a.lead);
    for (const Json& each : *rows) {
        if (!each.asObject()) return malformed("a row that is none");
        Row row;
        row.rest = each;
        for (std::size_t z = 0; z < row.zones.size(); z++) reader.items(row.rest, kZones[z], row.zones[z]);
        a.rows.push_back(std::move(row));
    }
    reader.items(rest, "trail", a.trail);
    if (reader.count > kMaxItems) return tooLarge("more than 64 items");

    for (const char* key : {"format", "version", "rows"}) rest.erase(key);
    take(rest, "id", a.id);
    take(rest, "name", a.name);
    take(rest, "spacing", 0, 40, a.spacing);
    take(rest, "margins", a.margins);
    take(rest, "rowGap", 0, 40, a.rowGap);
    a.rest = std::move(rest);
    return a;
}

std::string writeArrangement(const Arrangement& a) { return writeJson(jsonOf(a), {.escapeSlashes = false}); }

bool sameContent(const Arrangement& a, const Arrangement& b) {
    Json x = jsonOf(a), y = jsonOf(b);
    for (Json* j : {&x, &y}) {
        j->erase("id");
        j->erase("name");
    }
    return x == y;
}

JL_COMPONENT_END
