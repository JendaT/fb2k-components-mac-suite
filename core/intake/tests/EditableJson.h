#pragma once
#include <cstdint>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "intake/IntakeJson.h"

// A JSON value that a test changes in place, by key and by index: a reply with one part of it different.
class Editable {
public:
    Editable(jl::Json value = {}) {
        if (const jl::Json::Array* list = value.asArray()) {
            kind_ = Kind::Array;
            for (const jl::Json& item : *list) items_.push_back(item);
        } else if (const jl::Json::Object* members = value.asObject()) {
            kind_ = Kind::Object;
            for (const jl::Json::Member& m : *members) { keys_.push_back(m.key); items_.push_back(m.value); }
        } else {
            scalar_ = std::move(value);
        }
    }
    Editable(std::nullptr_t) {}
    Editable(const char* text) : scalar_(jl::Json::string(text)) {}
    Editable(std::string text) : scalar_(jl::Json::string(std::move(text))) {}
    Editable(bool v) : scalar_(jl::Json::boolean(v)) {}
    Editable(int v) : scalar_(jl::Json::integer(v)) {}

    // The member, made null when it is new.
    Editable& operator[](std::string_view key) {
        for (std::size_t i = 0; i < keys_.size(); ++i) if (keys_[i] == key) return items_[i];
        kind_ = Kind::Object;
        keys_.emplace_back(key);
        return items_.emplace_back();
    }
    Editable& operator[](const char* key) { return (*this)[std::string_view(key)]; }
    Editable& operator[](int index) { return items_.at(static_cast<std::size_t>(index)); }
    std::vector<Editable>& items() { return items_; }
    void add(Editable value) { items_.push_back(std::move(value)); }
    void remove(std::string_view key) {
        for (std::size_t i = 0; i < keys_.size(); ++i) {
            if (keys_[i] != key) continue;
            keys_.erase(keys_.begin() + static_cast<std::ptrdiff_t>(i));
            items_.erase(items_.begin() + static_cast<std::ptrdiff_t>(i));
            return;
        }
    }
    bool is(std::string_view text) const { return scalar_.asString() != nullptr && *scalar_.asString() == text; }

    operator jl::Json() const {
        if (kind_ == Kind::Scalar) return scalar_;
        if (kind_ == Kind::Array) return jl::Json::array(jl::Json::Array(items_.begin(), items_.end()));
        jl::Json out = jl::Json::object();
        for (std::size_t i = 0; i < keys_.size(); ++i) out.set(keys_[i], items_[i]);
        return out;
    }

private:
    enum class Kind { Scalar, Array, Object } kind_ = Kind::Scalar;
    jl::Json scalar_;
    std::vector<std::string> keys_;
    std::vector<Editable> items_;
};

// One value from its text: a string or number by itself too.
inline Editable jsonText(std::string_view text) {
    const jl::Json list = jl::intake::parseJsonValue("[" + std::string(text) + "]");
    const jl::Json::Array* items = list.asArray();
    return items != nullptr && items->size() == 1 ? Editable(items->front()) : Editable();
}
