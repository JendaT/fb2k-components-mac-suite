#pragma once
#include "common/Base.h"
JL_BEGIN
// Behaves as NSJSONSerialization was measured to (simplaylist-core-1.md, "JSON").
class Json {
public:
    enum class Type { Null, Bool, Int, UInt, Double, String, Array, Object };
    struct Member;
    using Array = std::vector<Json>;
    using Object = std::vector<Member>;                // keeps the order of the text

    Json() = default;                                  // null
    static Json boolean(bool v);
    static Json integer(std::int64_t v);
    static Json number(double v);
    static Json string(std::string v);
    static Json array();
    static Json array(Array v);
    static Json object();
    static Json object(Object v);

    Type type() const { return type_; }
    bool isNumber() const { return type_ == Type::Int || type_ == Type::UInt || type_ == Type::Double; }
    // Strict: a bool is not a number, 1.0 is not an Int. nullopt on another type.
    std::optional<bool> asBool() const;
    std::optional<std::int64_t> asInt() const;
    std::optional<double> asDouble() const;            // Int, UInt, Double
    const std::string* asString() const;
    const Array* asArray() const;
    const Object* asObject() const;
    // As NSNumber does it: true is 1, a double truncates. For readers whose old code checked only for NSNumber.
    std::optional<std::int64_t> numberAsInt() const;
    std::optional<double> numberAsDouble() const;

    const Json* find(std::string_view key) const;      // nullptr if absent or not an object
    std::string stringOr(std::string_view key, std::string_view fallback = {}) const;
    std::int64_t intOr(std::string_view key, std::int64_t fallback) const;
    void set(std::string key, Json value);             // replaces in place, else appends
    bool erase(std::string_view key);
    void push(Json value);
    friend bool operator==(const Json&, const Json&);  // objects without regard to order

private:
    Type type_ = Type::Null;
    std::variant<std::monostate, bool, std::int64_t, std::uint64_t, double, std::string, std::shared_ptr<Array>, std::shared_ptr<Object>> v_;   // copy on write
    std::string numberText_;                           // as read, so an untouched number is written unchanged
};
struct Json::Member { std::string key; Json value; };

struct JsonReadOptions { std::size_t maxBytes = SIZE_MAX; int maxDepth = 512; bool allowFragment = false; };
Result<Json> parseJson(std::string_view text, const JsonReadOptions& options = {});

struct JsonWriteOptions {
    enum class Keys { AsStored, Bytes, Apple } keys = Keys::AsStored;   // Apple: case ignored, digit runs as numbers
    bool pretty = false;                                                // Apple's layout: "key" : value
    bool escapeSlashes = true;                                          // Foundation's default
};
std::string writeJson(const Json& value, const JsonWriteOptions& options = {});
JL_END
