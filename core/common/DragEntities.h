#pragma once
#include "common/Base.h"
#include "common/Json.h"
#include <algorithm>

// The entity list a drag between JL components carries, so a drop keeps the drag's order and each track's exact
// subsong, and can expand a container where it sits. The keys, the reading rules and the limits are described in
// shared/jl_pasteboard.h, which has the list as property lists on the Mac's pasteboard; here it is Json.
//
// The rules are templates over a tree of values, so both forms have one implementation. A component that isn't on the
// core yet gets them through shared/jl_pasteboard.h and has no core library to link: only the Json form is in the .cpp.
//
// A tree gives:
//   Value, Text                       cheap to copy; a Value tests false when it is absent
//   isText, isNumber, isArray, isObject(value)
//   wholeOf, realOf(number)           as -[NSNumber longLongValue] and doubleValue: a bool is 0 or 1
//   count(array), at(array, index), field(object, Key)
//   everyField(object, test)          test(value) for each until one fails; false too for a key that isn't text
//   textOf(value), sameText(a, b), startsWith(text, ascii), isLonger(text, length)
JL_COMPONENT_BEGIN(drag)

// Entities read, and locations once containers are expanded.
inline constexpr std::size_t kMaxEntities = 1000000;

enum class Key { Version, Drag, Ordinal, Source, Kind, Identifier, Location, Subsong, Contents };
inline constexpr std::string_view keyName(Key key) {
    constexpr std::string_view names[] = {"v", "drag", "ord", "src", "kind", "id", "loc", "sub", "locs"};
    return names[static_cast<int>(key)];
}

template <class Tree> bool hasSchemePrefix(const typename Tree::Text& location, std::string_view prefix) {
    return Tree::isLonger(location, prefix.size()) && Tree::startsWith(location, prefix);
}

// A location on this computer.
template <class Tree> bool isLocalLocation(const typename Tree::Text& location) {
    return hasSchemePrefix<Tree>(location, "file://") || hasSchemePrefix<Tree>(location, "mac-volume://");
}

// A foobar2000 location of a scheme a drop takes, in lower case as foobar2000 writes them, with something after "://".
template <class Tree> bool isAllowedLocation(const typename Tree::Text& location) {
    if (isLocalLocation<Tree>(location)) return true;
    for (std::string_view prefix : {"tidal://", "soundcloud://", "mixcloud://", "http://", "https://"}) {
        if (hasSchemePrefix<Tree>(location, prefix)) return true;
    }
    return false;
}

// One entity's keys, in this order: id when there is one; loc and sub when there is a location (sub also without one
// when it isn't 0); locs when there are contents. put(key, value) stores a value of the Entity's own types.
template <class Number, class Entity, class Text, class Put>
void writeEntity(const Number& version, const Text& dragId, const Entity& entity, Put&& put) {
    put(Key::Version, version);
    put(Key::Drag, dragId);
    put(Key::Ordinal, entity.ordinal);
    put(Key::Source, entity.source);
    put(Key::Kind, entity.kind);
    if (entity.identifier) put(Key::Identifier, entity.identifier);
    if (entity.location) put(Key::Location, entity.location);
    if (entity.location || entity.subsong != 0) put(Key::Subsong, entity.subsong);
    if (entity.contents) put(Key::Contents, entity.contents);
}

// Reads the items' values in their order: add each, then finish. Over the cap (one item's array, the entities met, or
// the locations once expanded) the whole drag is refused: no location, and every entity met counted as rejected.
// The values have to outlive the reader unless a Value owns what it stands for.
template <class Tree> class EntityReader {
public:
    using Value = typename Tree::Value;
    using Text = typename Tree::Text;
    struct Drop {
        std::vector<Text> locations;
        std::vector<std::uint32_t> subsongs;           // index-aligned
        bool allLocal = false;                         // at least one location, and every one isLocalLocation
        std::size_t rejected = 0;
    };

    EntityReader(std::size_t itemCount, std::size_t cap) : cap_(cap), urls_(itemCount) {}

    // An item that declares the type; an absent root is data that couldn't be read. false: over the cap, finish now.
    bool add(std::size_t item, const Value& root) {
        if (!root || !Tree::isArray(root)) {
            refusedValues_++;
            return true;
        }
        const std::size_t count = Tree::count(root);
        met_ += count;
        if (met_ > cap_) {
            refused_ = true;
            return false;
        }
        for (std::size_t i = 0; i < count; i++) {
            if (!gather(item, Tree::at(root, i))) rejected_++;
        }
        return true;
    }

    // urlOf(item) gives an item's URL as a location, or nothing: asked at most once per item, and only for an entity
    // that has neither a location nor contents, because it may run the drag source's code.
    template <class UrlOf> Drop finish(UrlOf&& urlOf) {
        if (refused_) return refuseAll();
        // The first of each ordinal, in ordinal order.
        std::stable_sort(gathered_.begin(), gathered_.end(),
                         [](const Gathered& a, const Gathered& b) { return a.ordinal < b.ordinal; });
        gathered_.erase(std::unique(gathered_.begin(), gathered_.end(),
                                    [](const Gathered& a, const Gathered& b) { return a.ordinal == b.ordinal; }),
                        gathered_.end());
        Drop drop;
        drop.locations.reserve(gathered_.size());
        drop.subsongs.reserve(gathered_.size());
        bool allLocal = true;
        const auto take = [&](const Text& location, std::uint32_t subsong) {
            if (!isAllowedLocation<Tree>(location)) {
                rejected_++;
                return;
            }
            allLocal = allLocal && isLocalLocation<Tree>(location);
            drop.locations.push_back(location);
            drop.subsongs.push_back(subsong);
        };
        for (const Gathered& one : gathered_) {
            if (one.contents) {                        // expanded in its place; its own location isn't used
                const std::size_t count = Tree::count(one.contents);
                if (drop.locations.size() + count > cap_) return refuseAll();
                for (std::size_t i = 0; i < count; i++) {
                    const Value content = Tree::at(one.contents, i);
                    if (!Tree::isObject(content)) {
                        rejected_++;
                        continue;
                    }
                    const Value location = Tree::field(content, Key::Location);
                    const std::optional<std::uint32_t> subsong = subsongOf(content);
                    if (!location || !Tree::isText(location) || !subsong) {
                        rejected_++;
                        continue;
                    }
                    take(Tree::textOf(location), *subsong);
                }
                continue;
            }
            if (drop.locations.size() + 1 > cap_) return refuseAll();
            if (one.location) {
                take(Tree::textOf(one.location), one.subsong);
                continue;
            }
            Url& url = urls_[one.item];
            if (!url.read) {
                url.location = urlOf(one.item);
                url.read = true;
            }
            if (url.location) {
                take(*url.location, one.subsong);
            } else {
                rejected_++;
            }
        }
        drop.allLocal = !drop.locations.empty() && allLocal;
        drop.rejected = refusedValues_ + rejected_;
        return drop;
    }

private:
    struct Gathered {
        std::int64_t ordinal = 0;
        std::size_t item = 0;
        Value location{}, contents{};
        std::uint32_t subsong = 0;
    };
    struct Url { bool read = false; std::optional<Text> location; };

    Drop refuseAll() const {
        Drop drop;
        drop.rejected = refusedValues_ + met_;
        return drop;
    }

    // Only text and numbers, in arrays and objects, at most depth containers deep, no array longer than the cap.
    bool isPlain(const Value& value, int depth) const {
        if (Tree::isText(value) || Tree::isNumber(value)) return true;
        if (depth <= 0) return false;
        if (Tree::isArray(value)) {
            const std::size_t count = Tree::count(value);
            if (count > cap_) return false;
            for (std::size_t i = 0; i < count; i++) {
                if (!isPlain(Tree::at(value, i), depth - 1)) return false;
            }
            return true;
        }
        return Tree::isObject(value) &&
               Tree::everyField(value, [&](const Value& field) { return isPlain(field, depth - 1); });
    }

    // A whole number from low to high, or nothing.
    static std::optional<std::int64_t> wholeNumber(const Value& value, std::int64_t low, std::int64_t high) {
        if (!value || !Tree::isNumber(value)) return std::nullopt;
        const std::int64_t whole = Tree::wholeOf(value);
        if (static_cast<double>(whole) != Tree::realOf(value) || whole < low || whole > high) return std::nullopt;
        return whole;
    }

    // Absent is 0.
    static std::optional<std::uint32_t> subsongOf(const Value& entry) {
        const Value subsong = Tree::field(entry, Key::Subsong);
        if (!subsong) return 0u;
        const std::optional<std::int64_t> whole = wholeNumber(subsong, 0, UINT32_MAX);
        if (!whole) return std::nullopt;
        return static_cast<std::uint32_t>(*whole);
    }

    static bool isTextField(const Value& entry, Key key) {
        const Value value = Tree::field(entry, key);
        return value && Tree::isText(value);
    }

    bool gather(std::size_t item, const Value& entry) {
        if (!Tree::isObject(entry) || !isPlain(entry, 3)) return false;
        const std::optional<std::int64_t> ordinal = wholeNumber(Tree::field(entry, Key::Ordinal), 0, INT64_MAX);
        const std::optional<std::uint32_t> subsong = subsongOf(entry);
        const Value identifier = Tree::field(entry, Key::Identifier);
        const Value location = Tree::field(entry, Key::Location);
        const Value contents = Tree::field(entry, Key::Contents);
        if (!wholeNumber(Tree::field(entry, Key::Version), 1, INT32_MAX) || !ordinal || !subsong ||
            !isTextField(entry, Key::Drag) || !isTextField(entry, Key::Source) || !isTextField(entry, Key::Kind) ||
            (identifier && !Tree::isText(identifier)) || (location && !Tree::isText(location)) ||
            (contents && !Tree::isArray(contents))) {
            return false;
        }
        // The first drag met is kept, another one's entities are left out.
        const Text drag = Tree::textOf(Tree::field(entry, Key::Drag));
        if (!dragId_) dragId_ = drag;
        if (!Tree::sameText(*dragId_, drag)) return false;
        gathered_.push_back({*ordinal, item, location, contents, *subsong});
        return true;
    }

    std::size_t cap_;
    std::vector<Url> urls_;                            // by item
    std::vector<Gathered> gathered_;
    std::optional<Text> dragId_;
    std::size_t refusedValues_ = 0;                    // items whose value isn't an array
    std::size_t met_ = 0;                              // entities met
    std::size_t rejected_ = 0;                         // entities and container entries left out
    bool refused_ = false;
};

// ---- The Json form

struct Content { std::string location; std::uint32_t subsong = 0; };

// One dragged thing. A track has a location (and its subsong); a container has its contents in order, or neither, to be
// resolved by the reader from its item's URL.
struct Entity {
    std::string source, kind;
    std::optional<std::string> identifier, location;
    std::uint32_t subsong = 0;
    std::uint64_t ordinal = 0;
    std::optional<std::vector<Content>> contents;
};

// The random id all entities of one drag carry.
std::string newDragId();
Json entitiesJson(int version, const std::string& dragId, const std::vector<Entity>& entities);

struct DragItem {
    std::optional<Json> entities;                      // nullopt: not offered; null: offered, but not readable
    std::function<std::string()> url;                  // its URL as text, "" for none; may be empty
};
struct OrderedDrop {
    std::vector<std::string> locations;
    std::vector<std::uint32_t> subsongs;               // index-aligned
    bool allLocal = false;                             // at least one, and all local: they can be added as they are
    std::size_t rejected = 0;                          // entities, container entries and items' values left out
};
// nullopt when no item offers entities. Otherwise what was read, which may be no location at all.
std::optional<OrderedDrop> readEntities(const std::vector<DragItem>& items, std::size_t cap = kMaxEntities);

bool isAllowedLocation(std::string_view location);
bool isLocalLocation(std::string_view location);
// A URL as a location: as it is, except a file URL, which becomes "file://" and its path unescaped. nullopt for none.
std::optional<std::string> locationOfUrl(const std::string& url);

JL_COMPONENT_END
