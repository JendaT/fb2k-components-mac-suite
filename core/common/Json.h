#pragma once
#include "common/Base.h"
JL_BEGIN
// Behaves as NSJSONSerialization was measured to (simplaylist-core-1.md, "JSON"), except that a number that was read
// is written with the text it had: Foundation turns 0.1 into 0.10000000000000001 and 1.0 into 1.
// Copies share their contents until one is changed, also across threads. Nesting never uses the stack.
class Json {
public:
    enum class Type { Null, Bool, Int, UInt, Double, String, Array, Object };
    struct Member;
    using Array = std::vector<Json>;
    using Object = std::vector<Member>;                // keeps the order of the text

    Json() = default;                                  // null
    Json(const Json&) = default;
    Json(Json&& other) noexcept;                       // leaves null behind
    Json& operator=(Json other) noexcept;
    ~Json();
    static Json boolean(bool v);
    static Json integer(std::int64_t v);
    static Json number(double v);                      // written with 17 digits, 32.0 as 32; not finite as null
    static Json decimal(double v, int decimals);       // rounded as "%.*f", without zeros at the end: 2412.3, -7.5, 0. As NSDecimalNumber
    static Json string(std::string v);
    static Json array();
    static Json array(Array v);
    static Json object();
    static Json object(Object v);                      // of equal keys the first stays

    // Int: written without fraction and exponent, and fits int64. UInt: the same from 2^63 on. Double: the rest.
    Type type() const;
    bool isNull() const { return type() == Type::Null; }
    bool isNumber() const { return type() == Type::Int || type() == Type::UInt || type() == Type::Double; }
    // Strict: a bool is not a number, 1.0 is not an Int. nullopt on another type.
    std::optional<bool> asBool() const;
    std::optional<std::int64_t> asInt() const;
    std::optional<double> asDouble() const;            // Int, UInt, Double. The nearest one; Foundation's is slightly off from 18 digits on
    const std::string* asString() const;
    const Array* asArray() const;
    const Object* asObject() const;
    // As NSNumber does it: true is 1, a double truncates and saturates, a UInt wraps to a negative number.
    // For readers whose old code checked only for NSNumber.
    std::optional<std::int64_t> numberAsInt() const;
    std::optional<double> numberAsDouble() const;
    std::optional<std::string> numberString() const;   // -stringValue, for ids: true and 1.0 are "1". Keeps all digits; Foundation cuts after about 38

    const Json* find(std::string_view key) const;      // nullptr if absent or not an object
    std::string stringOr(std::string_view key, std::string_view fallback = {}) const;
    std::int64_t intOr(std::string_view key, std::int64_t fallback) const;
    void set(std::string key, Json value);             // replaces in place, else appends; what isn't an object becomes one
    bool erase(std::string_view key);
    void push(Json value);                             // what isn't an array becomes one
    // Objects without regard to order, numbers by value: 1 equals 1.0, but not true as it does for NSNumber.
    friend bool operator==(const Json&, const Json&);

private:
    friend class JsonReader;
    friend class JsonWriter;
    struct NegativeZero {};                            // "-0" is an Int, whose text would get lost
    struct ReadDouble { double value; std::string text; };
    using ArrayRef = std::shared_ptr<Array>;           // copy on write
    using ObjectRef = std::shared_ptr<Object>;
    using Value = std::variant<std::monostate, bool, std::int64_t, NegativeZero, std::uint64_t, double, ReadDouble, std::string,
                               ArrayRef, ObjectRef>;
    explicit Json(Value v) : v_(std::move(v)) {}
    Object& ownObject();
    void release() noexcept;
    Value v_;
};
struct Json::Member { std::string key; Json value; };

struct JsonReadOptions {
    std::size_t maxBytes = SIZE_MAX;
    int maxDepth = 512;                                // arrays and objects around a value; Foundation's limit
    bool allowFragment = false;                        // text, number, bool or null at the top
};
// UTF-8 only. As Foundation, takes a byte order mark and a trailing comma, and of equal keys the first.
Result<Json> parseJson(std::string_view text, const JsonReadOptions& options = {});

struct JsonWriteOptions {
    // Apple: NSJSONWritingSortedKeys. Punctuation, numbers by value, letters without regard to case. Exactly the Mac's order
    // for keys of printable ASCII, with Czech accents too. Other letters and symbols mostly go by code point: always the same
    // order, but not the Mac's, above all with Ukrainian, Serbian, Turkish, Icelandic and Japanese long vowel marks.
    enum class Keys { AsStored, Bytes, Apple } keys = Keys::AsStored;
    bool pretty = false;                                                // Apple's layout: "key" : value
    bool escapeSlashes = true;                                          // Foundation's default
};
// Always valid UTF-8: what isn't valid in a string becomes U+FFFD.
std::string writeJson(const Json& value, const JsonWriteOptions& options = {});
JL_END
