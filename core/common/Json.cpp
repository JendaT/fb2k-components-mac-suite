#include "common/Json.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include <algorithm>
#include <cmath>
#include <iterator>

JL_BEGIN
namespace {
// Below this size, comparing every pair of keys is faster than sorting.
constexpr std::size_t kFewKeys = 16;

bool isDigit(char c) { return c >= '0' && c <= '9'; }

using KeyIndex = std::vector<const Json::Member*>;

// Sorted by key; of equal keys, the first in the object comes first.
KeyIndex indexOf(std::span<const Json::Member> members) {
    KeyIndex index;
    index.reserve(members.size());
    for (const auto& m : members) index.push_back(&m);
    std::sort(index.begin(), index.end(), [](const Json::Member* a, const Json::Member* b) {
        const int order = a->key.compare(b->key);
        return order ? order < 0 : a < b;
    });
    return index;
}

void removeRepeatedKeys(std::vector<Json::Member>& members, std::size_t from) {
    const auto start = members.begin() + static_cast<std::ptrdiff_t>(from);
    const auto count = members.size() - from;
    if (count < 2) return;
    if (count <= kFewKeys) {
        auto end = start + 1;
        for (auto it = end; it != members.end(); ++it) {
            if (std::any_of(start, end, [&](const Json::Member& m) { return m.key == it->key; })) continue;
            if (it != end) *end = std::move(*it);
            ++end;
        }
        members.erase(end, members.end());
        return;
    }
    const KeyIndex index = indexOf(std::span(members).subspan(from));
    std::vector<bool> repeated;
    for (std::size_t i = 1; i < index.size(); ++i) {
        if (index[i]->key != index[i - 1]->key) continue;
        repeated.resize(count);
        repeated[static_cast<std::size_t>(index[i] - &*start)] = true;
    }
    if (repeated.empty()) return;
    auto end = start;
    for (std::size_t i = 0; i < count; ++i) {
        if (repeated[i]) continue;
        const auto it = start + static_cast<std::ptrdiff_t>(i);
        if (it != end) *end = std::move(*it);
        ++end;
    }
    members.erase(end, members.end());
}

// Whether nobody else can see the contents any more.
template <class T> bool isSole(const std::shared_ptr<T>& p) {
    if (p.use_count() != 1) return false;
    // use_count alone doesn't order the last other owner's reads; counting up and down does. A fence would too, but
    // ThreadSanitizer doesn't know fences and would report races that aren't there.
    std::shared_ptr<T>(p).reset();
    return true;
}

// A number that Foundation keeps as a decimal, as plain digits. Nothing if it would read it as a double.
std::optional<std::string> decimalText(std::string_view text) {
    const bool negative = text.starts_with('-');
    if (negative) text.remove_prefix(1);
    const std::size_t e = text.find_first_of("eE");
    const std::string_view mantissa = text.substr(0, e);
    const std::size_t point = mantissa.find('.');
    std::string digits(mantissa.substr(0, point));
    std::int64_t before = static_cast<std::int64_t>(digits.size());
    if (point != std::string_view::npos) digits += mantissa.substr(point + 1);
    const std::size_t counted = digits.size() - (digits[0] == '0');
    if (counted <= 17) return std::nullopt;
    if (e != std::string_view::npos) {
        std::string_view exponent = text.substr(e + 1);
        if (exponent.starts_with('+')) exponent.remove_prefix(1);
        const auto shift = num::parseInt(exponent);
        if (!shift || *shift < -1000 || *shift > 1000) return std::nullopt;
        const std::int64_t last = *shift + before - static_cast<std::int64_t>(digits.size());   // the last digit's power of ten
        if (last < -128 || last > 127) return std::nullopt;
        before += *shift;
    }
    if (before < 1) digits.insert(0, static_cast<std::size_t>(1 - before), '0');
    before = std::max<std::int64_t>(before, 1);
    const auto whole = static_cast<std::size_t>(before);
    if (digits.size() < whole) digits.append(whole - digits.size(), '0');
    std::string fraction = digits.substr(whole);
    fraction.erase(fraction.find_last_not_of('0') + 1);
    digits.resize(whole);
    digits.erase(0, std::min(digits.find_first_not_of('0'), digits.size() - 1));
    if (!fraction.empty()) digits.append(1, '.').append(fraction);
    if (negative && digits != "0") digits.insert(0, 1, '-');
    return digits;
}

bool isInteger(std::string_view text) { return text.find_first_of(".eE") == std::string_view::npos; }
}

// ---- Value

Json::Json(Json&& other) noexcept : v_(std::move(other.v_)) { other.v_.emplace<std::monostate>(); }
Json& Json::operator=(Json other) noexcept {
    v_.swap(other.v_);
    return *this;
}
Json::~Json() {
    if (std::holds_alternative<ArrayRef>(v_) || std::holds_alternative<ObjectRef>(v_)) release();
}

// Takes nested containers out before their parent goes, so that destructors don't call each other to any depth.
void Json::release() noexcept {
    std::vector<Json> pending;
    const auto take = [&](Json& child) {
        if (std::holds_alternative<ArrayRef>(child.v_) || std::holds_alternative<ObjectRef>(child.v_)) pending.push_back(std::move(child));
    };
    const auto open = [&](Value& v) {
        if (const auto* a = std::get_if<ArrayRef>(&v)) {
            if (isSole(*a)) for (Json& child : **a) take(child);
        } else if (const auto* o = std::get_if<ObjectRef>(&v)) {
            if (isSole(*o)) for (Member& m : **o) take(m.value);
        }
        v.emplace<std::monostate>();
    };
    open(v_);
    while (!pending.empty()) {
        Value v = std::move(pending.back().v_);
        pending.back().v_.emplace<std::monostate>();
        pending.pop_back();
        open(v);
    }
}

Json Json::boolean(bool v) { return Json(Value(std::in_place_type<bool>, v)); }
Json Json::integer(std::int64_t v) { return Json(Value(std::in_place_type<std::int64_t>, v)); }
Json Json::number(double v) { return Json(Value(std::in_place_type<double>, v)); }
Json Json::decimal(double v, int decimals) {
    if (!std::isfinite(v)) return number(v);
    std::string text = num::fixed(v, decimals);
    if (!isInteger(text)) text.erase(text.find_last_not_of('0') + 1);
    if (text.ends_with('.')) text.pop_back();
    if (text == "-0") text = "0";
    const double rounded = num::parseDouble(text).value_or(v);
    return Json(Value(ReadDouble{rounded, std::move(text)}));
}
Json Json::string(std::string v) { return Json(Value(std::in_place_type<std::string>, std::move(v))); }
Json Json::array() { return array(Array()); }
Json Json::array(Array v) { return Json(Value(std::make_shared<Array>(std::move(v)))); }
Json Json::object() { return object(Object()); }
Json Json::object(Object v) {
    removeRepeatedKeys(v, 0);
    return Json(Value(std::make_shared<Object>(std::move(v))));
}

Json::Type Json::type() const {
    static constexpr Type kTypes[] = {Type::Null, Type::Bool, Type::Int, Type::Int, Type::UInt, Type::Double, Type::Double,
                                      Type::String, Type::Array, Type::Object};
    static_assert(std::size(kTypes) == std::variant_size_v<Value>);
    return kTypes[v_.index()];
}

std::optional<bool> Json::asBool() const {
    if (const auto* v = std::get_if<bool>(&v_)) return *v;
    return std::nullopt;
}
std::optional<std::int64_t> Json::asInt() const {
    if (const auto* v = std::get_if<std::int64_t>(&v_)) return *v;
    if (std::holds_alternative<NegativeZero>(v_)) return 0;
    return std::nullopt;
}
std::optional<double> Json::asDouble() const {
    if (const auto* v = std::get_if<double>(&v_)) return *v;
    if (const auto* v = std::get_if<ReadDouble>(&v_)) return v->value;
    if (const auto* v = std::get_if<std::uint64_t>(&v_)) return static_cast<double>(*v);
    if (const auto v = asInt()) return static_cast<double>(*v);
    return std::nullopt;
}
const std::string* Json::asString() const { return std::get_if<std::string>(&v_); }
const Json::Array* Json::asArray() const {
    const auto* v = std::get_if<ArrayRef>(&v_);
    return v ? v->get() : nullptr;
}
const Json::Object* Json::asObject() const {
    const auto* v = std::get_if<ObjectRef>(&v_);
    return v ? v->get() : nullptr;
}

std::optional<std::int64_t> Json::numberAsInt() const {
    if (const auto v = asBool()) return *v ? 1 : 0;
    if (const auto v = asInt()) return v;
    if (const auto* v = std::get_if<std::uint64_t>(&v_)) return static_cast<std::int64_t>(*v);
    if (const auto v = asDouble()) return num::toInt64(*v);
    return std::nullopt;
}
std::optional<double> Json::numberAsDouble() const {
    if (const auto v = asBool()) return *v ? 1 : 0;
    return asDouble();
}
std::optional<std::string> Json::numberString() const {
    if (const auto v = asBool()) return *v ? "1" : "0";
    if (const auto v = asInt()) return std::to_string(*v);
    if (const auto* v = std::get_if<std::uint64_t>(&v_)) return std::to_string(*v);
    if (const auto* v = std::get_if<ReadDouble>(&v_)) {
        if (auto text = decimalText(v->text)) return text;
    }
    if (const auto v = asDouble()) return num::significant(*v, 16);
    return std::nullopt;
}

const Json* Json::find(std::string_view key) const {
    if (const Object* o = asObject()) {
        for (const Member& m : *o) if (m.key == key) return &m.value;
    }
    return nullptr;
}
std::string Json::stringOr(std::string_view key, std::string_view fallback) const {
    const Json* v = find(key);
    const std::string* s = v ? v->asString() : nullptr;
    return s ? *s : std::string(fallback);
}
std::int64_t Json::intOr(std::string_view key, std::int64_t fallback) const {
    const Json* v = find(key);
    return v ? v->asInt().value_or(fallback) : fallback;
}

Json::Object& Json::ownObject() {
    auto* o = std::get_if<ObjectRef>(&v_);
    if (!o) {
        *this = object();
        o = std::get_if<ObjectRef>(&v_);
    } else if (!isSole(*o)) {
        *o = std::make_shared<Object>(**o);
    }
    return **o;
}
void Json::set(std::string key, Json value) {
    Object& o = ownObject();
    for (Member& m : o) {
        if (m.key != key) continue;
        m.value = std::move(value);
        return;
    }
    o.push_back({std::move(key), std::move(value)});
}
bool Json::erase(std::string_view key) {
    const Json* v = find(key);
    if (!v) return false;
    // The place outlives the copy that ownObject may make.
    const Object& shared = *asObject();
    const auto at = std::find_if(shared.begin(), shared.end(), [&](const Member& m) { return &m.value == v; }) - shared.begin();
    Object& o = ownObject();
    o.erase(o.begin() + at);
    return true;
}
void Json::push(Json value) {
    auto* a = std::get_if<ArrayRef>(&v_);
    if (!a) {
        *this = array();
        a = std::get_if<ArrayRef>(&v_);
    } else if (!isSole(*a)) {
        *a = std::make_shared<Array>(**a);
    }
    (*a)->push_back(std::move(value));
}

bool operator==(const Json& a, const Json& b) {
    using Type = Json::Type;
    const auto sameNumber = [](const Json& x, const Json& y) {
        const Type s = x.type(), t = y.type();
        if (s == t) {
            if (s == Type::Int) return x.asInt() == y.asInt();
            if (s == Type::UInt) return *std::get_if<std::uint64_t>(&x.v_) == *std::get_if<std::uint64_t>(&y.v_);
            // Integers that a double can't tell apart.
            const auto* p = std::get_if<Json::ReadDouble>(&x.v_);
            const auto* q = std::get_if<Json::ReadDouble>(&y.v_);
            if (p && q && isInteger(p->text) && isInteger(q->text)) return p->text == q->text;
            return x.asDouble() == y.asDouble();
        }
        if (s != Type::Double && t != Type::Double) return false;
        const Json& whole = s == Type::Double ? y : x;
        const double d = *(s == Type::Double ? x : y).asDouble();
        if (d != std::trunc(d)) return false;
        if (whole.type() == Type::Int) return d >= -0x1p63 && d < 0x1p63 && static_cast<std::int64_t>(d) == *whole.asInt();
        return d >= 0x1p63 && d < 0x1p64 && static_cast<std::uint64_t>(d) == *std::get_if<std::uint64_t>(&whole.v_);
    };
    std::vector<std::pair<const Json*, const Json*>> pending;
    const auto same = [&](const Json& x, const Json& y) {      // containers are put off
        if (x.isNumber() && y.isNumber()) return sameNumber(x, y);
        if (x.type() != y.type()) return false;
        switch (x.type()) {
        case Type::Bool: return x.asBool() == y.asBool();
        case Type::String: return *x.asString() == *y.asString();
        case Type::Array:
            if (x.asArray()->size() != y.asArray()->size()) return false;
            if (x.asArray() != y.asArray()) pending.emplace_back(&x, &y);
            return true;
        case Type::Object:
            if (x.asObject()->size() != y.asObject()->size()) return false;
            if (x.asObject() != y.asObject()) pending.emplace_back(&x, &y);
            return true;
        default: return true;
        }
    };
    if (!same(a, b)) return false;
    while (!pending.empty()) {
        const auto [x, y] = pending.back();
        pending.pop_back();
        if (const Json::Array* p = x->asArray()) {
            const Json::Array& q = *y->asArray();
            for (std::size_t i = 0; i < p->size(); ++i) if (!same((*p)[i], q[i])) return false;
            continue;
        }
        const Json::Object& p = *x->asObject();
        const Json::Object& q = *y->asObject();
        KeyIndex index;
        for (std::size_t i = 0; i < p.size(); ++i) {
            const Json* other = nullptr;
            if (q[i].key == p[i].key) {
                other = &q[i].value;
            } else if (q.size() <= kFewKeys) {
                other = y->find(p[i].key);
            } else {
                if (index.empty()) index = indexOf(q);
                const auto it = std::lower_bound(index.begin(), index.end(), p[i].key,
                                                 [](const Json::Member* m, const std::string& key) { return m->key < key; });
                if (it != index.end() && (*it)->key == p[i].key) other = &(*it)->value;
            }
            if (!other || !same(p[i].value, *other)) return false;
        }
    }
    return true;
}

// ---- Reading

class JsonReader {
public:
    JsonReader(std::string_view text, const JsonReadOptions& options) : s_(text), options_(options) {}

    Result<Json> read() {
        if (s_.size() > options_.maxBytes) return Error{ErrorKind::TooLarge, 0, "the JSON text is too long"};
        if (s_.starts_with("\xEF\xBB\xBF")) at_ = 3;
        Json root;
        if (!document(root)) return Error{ErrorKind::Malformed, 0, message()};
        return root;
    }

private:
    // Members and elements of the open containers lie on two common stacks; a closed one takes its own from the top.
    struct Open { bool object; std::size_t from; };

    bool fail(const char* what) {
        if (!what_) what_ = what;
        return false;
    }
    std::string message() const {
        const std::string_view before = s_.substr(0, std::min(at_, s_.size()));
        const auto line = std::count(before.begin(), before.end(), '\n') + 1;
        const std::size_t start = before.rfind('\n') + 1;      // npos + 1 is 0
        return std::string(what_) + " (line " + std::to_string(line) + ", byte " + std::to_string(before.size() - start + 1) + ")";
    }
    char peek() const { return at_ < s_.size() ? s_[at_] : '\0'; }
    bool take(char c) {
        if (at_ >= s_.size() || s_[at_] != c) return false;
        ++at_;
        return true;
    }
    void skipSpace() {
        while (at_ < s_.size() && (s_[at_] == ' ' || s_[at_] == '\n' || s_[at_] == '\r' || s_[at_] == '\t')) ++at_;
    }

    bool document(Json& root) {
        skipSpace();
        if (at_ == s_.size()) return fail("no JSON in the text");
        if (!options_.allowFragment && peek() != '[' && peek() != '{') return fail("neither an array nor an object");
        for (;;) {
            // A value is due here.
            Json value;
            if (peek() == '[' || peek() == '{') {
                if (options_.maxDepth < 0 || open_.size() > static_cast<std::size_t>(options_.maxDepth)) return fail("nested too deeply");
                const bool object = s_[at_++] == '{';
                open_.push_back({object, object ? members_.size() : elements_.size()});
                skipSpace();
                if (!take(object ? '}' : ']')) {
                    if (object && !key()) return false;
                    continue;
                }
                value = close();
            } else {
                if (options_.maxDepth < 0 || open_.size() > static_cast<std::size_t>(options_.maxDepth)) return fail("nested too deeply");
                if (!scalar(value)) return false;
            }
            // Hands the value over, and closes what ends after it.
            for (;;) {
                skipSpace();
                if (open_.empty()) {
                    if (at_ != s_.size()) return fail("text after the end");
                    root = std::move(value);
                    return true;
                }
                const bool object = open_.back().object;
                const char end = object ? '}' : ']';
                if (object) members_.back().value = std::move(value);
                else elements_.push_back(std::move(value));
                const bool comma = take(',');
                if (comma) skipSpace();
                if (take(end)) {
                    value = close();
                    continue;
                }
                if (at_ == s_.size()) return fail("the text ends too early");
                if (!comma) return fail(object ? "neither a comma nor } after a member" : "neither a comma nor ] after an element");
                if (object && !key()) return false;
                break;
            }
        }
    }

    Json close() {
        const Open o = open_.back();
        open_.pop_back();
        const auto from = static_cast<std::ptrdiff_t>(o.from);
        const auto cut = [from](auto& stack) {
            using List = std::remove_reference_t<decltype(stack)>;
            auto list = std::make_shared<List>(std::make_move_iterator(stack.begin() + from), std::make_move_iterator(stack.end()));
            stack.erase(stack.begin() + from, stack.end());
            return list;
        };
        if (!o.object) return Json(Json::Value(cut(elements_)));
        removeRepeatedKeys(members_, o.from);
        return Json(Json::Value(cut(members_)));
    }

    // Up to where the member's value begins.
    bool key() {
        if (peek() != '"') return fail(at_ == s_.size() ? "the text ends too early" : "no key in quotes");
        members_.emplace_back();
        if (!string(members_.back().key)) return false;
        skipSpace();
        if (!take(':')) return fail("no colon after a key");
        skipSpace();
        return true;
    }

    bool scalar(Json& to) {
        const char c = peek();
        if (c == '"') {
            std::string text;
            if (!string(text)) return false;
            to = Json::string(std::move(text));
            return true;
        }
        if (c == '-' || isDigit(c)) return number(to);
        if (word("true")) to = Json::boolean(true);
        else if (word("false")) to = Json::boolean(false);
        else if (!word("null")) return fail(at_ == s_.size() ? "the text ends too early" : "not a value");
        return true;
    }
    bool word(std::string_view w) {
        if (!s_.substr(at_).starts_with(w)) return false;
        at_ += w.size();
        return true;
    }

    bool digits() {
        const std::size_t from = at_;
        while (at_ < s_.size() && isDigit(s_[at_])) ++at_;
        return at_ > from;
    }
    bool number(Json& to) {
        const std::size_t from = at_;
        const bool negative = take('-');
        const std::size_t first = at_;
        if (!digits()) return fail("a minus without digits");
        if (s_[first] == '0' && at_ - first > 1) return fail("a number with a leading zero");
        bool whole = true;
        if (take('.')) {
            whole = false;
            if (!digits()) return fail("no digits after the decimal point");
        }
        if (take('e') || take('E')) {
            whole = false;
            if (!take('+')) take('-');
            if (!digits()) return fail("no digits in an exponent");
        }
        const std::string_view text = s_.substr(from, at_ - from);
        if (whole) {
            if (text == "-0") {
                to = Json(Json::Value(Json::NegativeZero()));
                return true;
            }
            if (const auto v = num::parseInt(text)) {
                to = Json::integer(*v);
                return true;
            }
            if (const auto v = negative ? std::nullopt : num::parseUInt(text)) {
                to = Json(Json::Value(*v));
                return true;
            }
        }
        const auto v = num::parseDouble(text);
        if (!v) return fail("a number that is too large");
        to = Json(Json::Value(Json::ReadDouble{*v, std::string(text)}));
        return true;
    }

    bool string(std::string& to) {
        const std::size_t from = ++at_;
        std::size_t copied = from;
        bool ascii = true;
        for (;; ++at_) {
            if (at_ >= s_.size()) return fail("a string without its end");
            const auto c = static_cast<unsigned char>(s_[at_]);
            if (c == '"') break;
            if (c < 0x20) return fail("a control character in a string");
            if (c >= 0x80) ascii = false;
            if (c != '\\') continue;
            to.append(s_, copied, at_ - copied);
            ++at_;
            if (!escape(to)) return false;
            copied = at_ + 1;
        }
        // Escapes are ASCII, so the raw text is valid exactly if its other parts are.
        if (!ascii && !text::isValidUtf8(s_.substr(from, at_ - from))) return fail("a string that isn't valid UTF-8");
        to.append(s_, copied, at_ - copied);
        ++at_;
        return true;
    }
    // From the character after the backslash to the last one of the escape.
    bool escape(std::string& to) {
        switch (peek()) {
        case '"': to += '"'; return true;
        case '\\': to += '\\'; return true;
        case '/': to += '/'; return true;
        case 'b': to += '\b'; return true;
        case 'f': to += '\f'; return true;
        case 'n': to += '\n'; return true;
        case 'r': to += '\r'; return true;
        case 't': to += '\t'; return true;
        case 'u': break;
        default: return fail("an unknown escape in a string");
        }
        char16_t units[2] = {};
        if (!unit(units[0])) return false;
        std::size_t count = 1;
        if ((units[0] & 0xFC00) == 0xDC00) return fail("half a surrogate pair in a string");
        if ((units[0] & 0xFC00) == 0xD800) {
            if (s_.substr(at_ + 1, 2) != "\\u") return fail("half a surrogate pair in a string");
            at_ += 2;
            if (!unit(units[1])) return false;
            if ((units[1] & 0xFC00) != 0xDC00) return fail("half a surrogate pair in a string");
            count = 2;
        }
        if (units[0] < 0x80) to += static_cast<char>(units[0]);
        else to += text::fromUtf16({units, count});
        return true;
    }
    bool unit(char16_t& to) {
        unsigned v = 0;
        for (int i = 0; i < 4; ++i) {
            ++at_;
            const char c = text::lowerAscii(peek());
            if (isDigit(c)) v = v << 4 | static_cast<unsigned>(c - '0');
            else if (c >= 'a' && c <= 'f') v = v << 4 | static_cast<unsigned>(c - 'a' + 10);
            else return fail("an escape without four hex digits");
        }
        to = static_cast<char16_t>(v);
        return true;
    }

    std::string_view s_;
    const JsonReadOptions& options_;
    std::size_t at_ = 0;
    const char* what_ = nullptr;
    std::vector<Open> open_;
    Json::Object members_;
    Json::Array elements_;
};

Result<Json> parseJson(std::string_view text, const JsonReadOptions& options) { return JsonReader(text, options).read(); }

// ---- Order of keys

namespace {
// Foundation sorts keys with the root locale's collation: punctuation in this order, then numbers, then letters.
constexpr std::string_view kPunctuation = "\t\n\v\f\r _-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$";

// First bytes of a character's weight. Other control characters have none.
enum Weight : unsigned char { OtherSymbol = 0x60, Number = 0x70, LatinLetter = 0x80, OtherLetter = 0xC0 };

bool isAscii(std::string_view s) {
    return std::none_of(s.begin(), s.end(), [](char c) { return static_cast<unsigned char>(c) >= 0x80; });
}
unsigned char asciiWeight(char c) {
    const char lower = text::lowerAscii(c);
    if (lower >= 'a' && lower <= 'z') return static_cast<unsigned char>(LatinLetter + (lower - 'a'));
    if (isDigit(c)) return Number;
    return static_cast<unsigned char>(kPunctuation.find(c) + 1);   // npos + 1 is 0
}

struct SortKey {
    std::string letters, accents;                      // first and second level
    std::string_view text;
    const Json::Member* member;
};

void addCode(std::string& to, char32_t c) {
    for (const int shift : {16, 8, 0}) to += static_cast<char>(c >> shift & 0xFF);
}

std::vector<char32_t> codePoints(std::string_view s) {
    std::vector<char32_t> out;
    const std::u16string units = text::toUtf16(s).value_or(std::u16string());
    for (std::size_t i = 0; i < units.size(); ++i) {
        char32_t c = units[i];
        if ((c & 0xFC00) == 0xD800) c = 0x10000 + ((c & 0x3FF) << 10) + (units[++i] & 0x3FFu);
        out.push_back(c);
    }
    return out;
}

bool isMark(char32_t c) {
    return (c >= 0x300 && c < 0x370) || (c >= 0x1AB0 && c < 0x1B00) || (c >= 0x1DC0 && c < 0x1E00) || (c >= 0x20D0 && c < 0x2100)
        || (c >= 0xFE20 && c < 0xFE30) || c == 0x3099 || c == 0x309A;
}
bool isSymbol(char32_t c) {
    return (c >= 0x80 && c < 0xC0 && c != 0xAA && c != 0xB5 && c != 0xBA) || c == 0xD7 || c == 0xF7 || (c >= 0x2000 && c < 0x2C00)
        || (c >= 0x3000 && c < 0x3040) || c >= 0x1F000;
}
// Korean comes before Japanese and Chinese there, and Katakana is Hiragana in another form.
char32_t scriptOrder(char32_t c) {
    if (c >= 0x30A1 && c <= 0x30F6) c -= 0x60;
    return c >= 0xAC00 && c < 0xD7B0 ? c - 0xAC00 + 0x100000 : c >= 0x3040 && c < 0xF900 ? c + 0x110000 : c;
}

// Letters of one case that sort as others, some with an accent.
constexpr char32_t kStroke = 0x338;
struct Alias { char32_t from; const char* to; char32_t accent; };
constexpr Alias kAliases[] = {{0xDF, "ss", 0}, {0xE6, "ae", 0xE6}, {0xF8, "o", kStroke}, {0x111, "d", kStroke},
                              {0x127, "h", kStroke}, {0x142, "l", kStroke}, {0x153, "oe", 0x153}, {0x167, "t", kStroke}};

class SortKeyBuilder {
public:
    explicit SortKeyBuilder(SortKey& key) : key_(key) {}
    void add(char c) {
        const unsigned char weight = asciiWeight(c);
        if (!weight) return;
        if (weight == Number) {
            if (!inNumber_) number_ = key_.letters.size();
            if (!inNumber_) key_.letters += {static_cast<char>(Number), 0, 0, 0};
            inNumber_ = true;
            // By value: without leading zeros, the longer one is the larger one.
            if (c != '0' || key_.letters.size() > number_ + 4) key_.letters += c;
            const std::size_t length = key_.letters.size() - number_ - 4;
            for (std::size_t i = 0; i < 3; ++i) key_.letters[number_ + 1 + i] = static_cast<char>(length >> (8 * (2 - i)) & 0xFF);
        } else {
            inNumber_ = false;
            key_.letters += static_cast<char>(weight);
        }
        ++plain_;
    }
    void add(char32_t c) {
        if (c < 0x80) return add(static_cast<char>(c));
        if (isMark(c)) return accent(c);
        inNumber_ = false;
        for (const Alias& alias : kAliases) {
            if (alias.from != c) continue;
            for (const char* p = alias.to; *p; ++p) add(*p);
            if (alias.accent) accent(alias.accent);
            return;
        }
        key_.letters += static_cast<char>(isSymbol(c) ? OtherSymbol : OtherLetter);
        addCode(key_.letters, scriptOrder(c) & 0xFFFFFF);
        ++plain_;
    }
private:
    void accent(char32_t c) {
        key_.accents.append(plain_, 1);                // characters without one since the last
        plain_ = 0;
        key_.accents += 2;
        addCode(key_.accents, c);
    }
    SortKey& key_;
    std::size_t number_ = 0, plain_ = 0;
    bool inNumber_ = false;
};

SortKey sortKey(const Json::Member& m) {
    SortKey key{{}, {}, m.key, &m};
    SortKeyBuilder builder(key);
    if (isAscii(m.key)) {
        for (const char c : m.key) builder.add(c);
    } else {
        const std::string valid = text::replaceInvalidUtf8(m.key);
        for (const char32_t c : codePoints(text::fold(text::normalize(valid, text::Form::Decomposed), text::FoldCase))) builder.add(c);
    }
    return key;
}

// For keys that differ only in case, leading zeros or control characters: the first difference decides.
bool lastResort(std::string_view a, std::string_view b) {
    const auto [p, q] = std::mismatch(a.begin(), a.end(), b.begin(), b.end());
    if (p == a.end() || q == b.end()) return p == a.end() && q != b.end();
    const auto c = static_cast<unsigned char>(*p), d = static_cast<unsigned char>(*q);
    if (c >= 0x80 && d >= 0x80) {
        // Whole characters, of which only the first bytes may be the same.
        auto at = static_cast<std::size_t>(p - a.begin());
        while (at > 0 && (static_cast<unsigned char>(a[at]) & 0xC0) == 0x80) --at;
        const auto isCapital = [at](std::string_view s) {
            const std::string_view one = s.substr(at, text::nextCharacter(s, at) - at);
            return text::lower(one) != one;
        };
        const bool first = isCapital(a), second = isCapital(b);
        return first != second ? second : c < d;
    }
    if (c >= 0x80 || d >= 0x80) return c < d;
    if ((*p == '0') != (*q == '0')) return *q == '0';      // fewer zeros first
    const unsigned char v = asciiWeight(*p), w = asciiWeight(*q);
    if (v != w) return v < w;
    return v >= LatinLetter ? *p > *q : *p < *q;           // small letters first
}

bool sortsBefore(const SortKey& a, const SortKey& b) {
    if (const int order = a.letters.compare(b.letters)) return order < 0;
    if (const int order = a.accents.compare(b.accents)) return order < 0;
    return lastResort(a.text, b.text);
}
}

// ---- Writing

class JsonWriter {
public:
    explicit JsonWriter(const JsonWriteOptions& options) : options_(options) {}

    std::string write(const Json& root) {
        value(root);
        while (!open_.empty()) {
            Open& o = open_.back();
            if (o.next == o.count) {
                const bool object = !o.elements;
                const bool empty = o.count == 0;
                open_.pop_back();
                if (options_.pretty && empty) out_ += '\n';    // Foundation leaves a blank line inside
                newLine();
                out_ += object ? '}' : ']';
                continue;
            }
            if (o.next) out_ += ',';
            newLine();
            const std::size_t i = o.next++;
            if (o.elements) {
                value(o.elements[i]);
            } else {
                const Json::Member& m = o.sorted.empty() ? o.members[i] : *o.sorted[i];
                string(m.key);
                out_ += options_.pretty ? " : " : ":";
                value(m.value);                                // may move open_, and o with it
            }
        }
        return std::move(out_);
    }

private:
    struct Open {
        const Json* elements;
        const Json::Member* members;
        std::size_t count, next;
        KeyIndex sorted;
    };

    void newLine() {
        if (!options_.pretty) return;
        out_ += '\n';
        out_.append(2 * open_.size(), ' ');
    }

    void value(const Json& v) {
        switch (v.type()) {
        case Json::Type::Null: out_ += "null"; break;
        case Json::Type::Bool: out_ += *v.asBool() ? "true" : "false"; break;
        case Json::Type::Int:
            if (std::holds_alternative<Json::NegativeZero>(v.v_)) out_ += "-0";
            else out_ += std::to_string(*v.asInt());
            break;
        case Json::Type::UInt: out_ += std::to_string(*std::get_if<std::uint64_t>(&v.v_)); break;
        case Json::Type::Double:
            if (const auto* read = std::get_if<Json::ReadDouble>(&v.v_)) out_ += read->text;
            else if (const double d = *v.asDouble(); std::isfinite(d)) out_ += num::significant(d, 17);
            else out_ += "null";
            break;
        case Json::Type::String: string(*v.asString()); break;
        case Json::Type::Array: {
            const Json::Array& a = *v.asArray();
            static const Json kNone;                           // an empty vector's data may be null
            out_ += '[';
            open_.push_back({a.empty() ? &kNone : a.data(), nullptr, a.size(), 0, {}});
            break;
        }
        case Json::Type::Object: {
            const Json::Object& o = *v.asObject();
            out_ += '{';
            open_.push_back({nullptr, o.data(), o.size(), 0, sorted(o)});
            break;
        }
        }
    }

    KeyIndex sorted(const Json::Object& o) const {
        if (o.size() < 2 || options_.keys == JsonWriteOptions::Keys::AsStored) return {};
        if (options_.keys == JsonWriteOptions::Keys::Bytes) return indexOf(o);
        std::vector<SortKey> keys;
        keys.reserve(o.size());
        for (const Json::Member& m : o) keys.push_back(sortKey(m));
        std::sort(keys.begin(), keys.end(), sortsBefore);
        KeyIndex index;
        index.reserve(keys.size());
        for (const SortKey& key : keys) index.push_back(key.member);
        return index;
    }

    void string(std::string_view s) {
        std::string repaired;
        if (!isAscii(s) && !text::isValidUtf8(s)) s = repaired = text::replaceInvalidUtf8(s);
        out_ += '"';
        std::size_t copied = 0;
        for (std::size_t i = 0; i < s.size(); ++i) {
            const auto c = static_cast<unsigned char>(s[i]);
            if (c >= 0x20 && c != '"' && c != '\\' && (c != '/' || !options_.escapeSlashes)) continue;
            out_.append(s, copied, i - copied);
            copied = i + 1;
            out_ += '\\';
            switch (c) {
            case '\b': out_ += 'b'; break;
            case '\f': out_ += 'f'; break;
            case '\n': out_ += 'n'; break;
            case '\r': out_ += 'r'; break;
            case '\t': out_ += 't'; break;
            case '"': case '\\': case '/': out_ += static_cast<char>(c); break;
            default: out_.append(1, 'u').append(num::hex(c, 4));
            }
        }
        out_.append(s, copied);
        out_ += '"';
    }

    const JsonWriteOptions& options_;
    std::string out_;
    std::vector<Open> open_;
};

std::string writeJson(const Json& value, const JsonWriteOptions& options) { return JsonWriter(options).write(value); }
JL_END
