#include "playback_controls/ButtonOrder.h"
#include "common/Numbers.h"
#include <algorithm>

JL_COMPONENT_BEGIN(playback_controls)

ButtonOrder::ButtonOrder(bool compact) : compact_(compact) { set({0, 1, 2, 3, 4, 5}); }

void ButtonOrder::set(std::vector<std::int64_t> saved) {
    asRead_.reset();
    saved_ = std::move(saved);
    shown_.clear();
    for (const std::int64_t number : saved_) {
        if (number < 0 || number >= kButtonCount) continue;
        const Button button = static_cast<Button>(number);
        if (compact_ && (button == Button::Stop || button == Button::TrackInfo)) continue;
        std::erase(shown_, button);
        shown_.push_back(button);
    }
}

bool ButtonOrder::read(std::string_view json) {
    const Result<Json> parsed = parseJson(json);
    const Json::Array* items = parsed ? parsed.value().asArray() : nullptr;
    if (!items) return false;
    std::vector<std::int64_t> numbers;
    Json::Array kept;
    for (const Json& item : *items) {
        const std::string* text = item.asString();
        const std::optional<std::int64_t> number = text ? num::leadingInt(*text) : item.numberAsInt();
        if (!number) return false;
        numbers.push_back(*number);
        kept.push_back(item.type() == Json::Type::Double ? Json::number(*item.asDouble()) : item);   // 1.0 is saved as 1
    }
    set(std::move(numbers));
    asRead_ = Json::array(std::move(kept));
    return true;
}

std::string ButtonOrder::json() const {
    if (asRead_) return writeJson(*asRead_);
    Json list = Json::array();
    for (const std::int64_t number : saved_) list.push(Json::integer(number));
    return writeJson(list);
}

std::optional<std::size_t> ButtonOrder::move(std::int64_t from, std::int64_t to) {
    const std::int64_t count = static_cast<std::int64_t>(shown_.size());
    if (from < 0 || from >= count) return std::nullopt;
    std::int64_t place = std::clamp<std::int64_t>(to, 0, count);
    if (place > from) place--;                                 // the item itself is no longer before it

    const Button button = shown_[static_cast<std::size_t>(from)];
    shown_.erase(shown_.begin() + static_cast<std::ptrdiff_t>(from));
    shown_.insert(shown_.begin() + static_cast<std::ptrdiff_t>(place), button);
    asRead_.reset();
    saved_.clear();
    for (const Button b : shown_) saved_.push_back(static_cast<std::int64_t>(b));
    return static_cast<std::size_t>(place);
}

JL_COMPONENT_END
