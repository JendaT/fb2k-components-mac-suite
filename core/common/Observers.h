#pragma once
#include "common/Base.h"
#include <algorithm>
JL_BEGIN
// Main thread. A callback may add or remove observers, itself included.
template <class... Args> class ObserverList {
public:
    using Callback = std::function<void(Args...)>;
    class Token { public: Token() = default; Token(Token&& o) noexcept = default; Token& operator=(Token&& o) noexcept { if (this != &o) { reset(); life_ = std::move(o.life_); } return *this; } ~Token() { reset(); } void reset() { if (life_) { *life_ = false; life_.reset(); } }
    private: friend class ObserverList; explicit Token(std::shared_ptr<bool> l) : life_(std::move(l)) {} std::shared_ptr<bool> life_; };
    [[nodiscard]] Token add(Callback cb) { auto life = std::make_shared<bool>(true); items_.push_back({life, std::make_shared<Callback>(std::move(cb))}); return Token(life); }
    void notify(Args... args) {
        std::erase_if(items_, [](const Item& i) { return !*i.life; });
        auto now = items_;                                         // added during the call: told next time
        for (auto& i : now) if (*i.life) (*i.callback)(args...);
    }
private:
    struct Item { std::shared_ptr<bool> life; std::shared_ptr<Callback> callback; };
    std::vector<Item> items_;
};
JL_END
