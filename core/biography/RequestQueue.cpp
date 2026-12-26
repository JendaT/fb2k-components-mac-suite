#include "biography/RequestQueue.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include <algorithm>
#include <array>
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr Millis kLook{100};                                       // how often a waiting request looks whether it is cancelled

// "Sun, 06 Nov 1994 08:49:37 GMT", the one form that servers still send.
std::optional<WallTime> parseHttpDate(std::string_view s) {
    constexpr std::array<std::string_view, 12> months = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
    if (s.size() != 29 || !s.ends_with(" GMT")) return std::nullopt;
    const auto month = std::ranges::find(months, s.substr(8, 3));
    if (month == months.end()) return std::nullopt;
    const std::string number = std::to_string(month - months.begin() + 101).substr(1);
    return parseIso8601(std::string(s.substr(12, 4)) + "-" + number + "-" + std::string(s.substr(5, 2)) + "T" + std::string(s.substr(17, 8)) + "Z");
}
}

bool isBusy(const HttpResponse& response) { return response.status == 429 || response.status == 503; }

std::optional<Millis> retryAfter(const HttpResponse& response, WallTime now) {
    constexpr std::int64_t kDay = 24 * 60 * 60;
    const std::string_view said = text::trim(header(response.headers, "Retry-After"));
    if (said.empty()) return std::nullopt;
    if (std::ranges::all_of(said, [](char c) { return c >= '0' && c <= '9'; }))
        return std::chrono::seconds(said.size() > 6 ? kDay : std::min(num::leadingInt(said), kDay));
    const auto date = parseHttpDate(said);
    if (!date) return std::nullopt;
    return std::chrono::ceil<Millis>(std::clamp<WallTime::duration>(*date - now, WallTime::duration(0), std::chrono::seconds(kDay)));
}

Retry retry(const RetryRule& rule, int tries, const Result<HttpResponse>& answer, WallTime now) {
    const bool busy = answer && isBusy(answer.value());
    if (!busy && (answer || answer.error().kind != ErrorKind::Unreachable)) return {};
    Millis wait = std::min(rule.first * (1 << std::clamp(tries - 1, 0, 10)), rule.longest);
    const auto told = busy ? retryAfter(answer.value(), now) : std::nullopt;
    if (busy) wait = told.value_or(std::max(wait, rule.leastIfBusy));
    const bool again = tries < (told ? std::max(rule.tries, rule.triesIfTold) : rule.tries) && wait <= rule.longest;
    if (!busy && !again) return {};                                // the next one may find a connection
    return {std::min(wait, rule.longest), again};
}

RequestQueue::RequestQueue(std::shared_ptr<Lane> lane, std::shared_ptr<Clock> clock, RateLimit rate)
    : lane_(std::move(lane)), clock_(std::move(clock)), bucket_(rate.perSecond, rate.burst, now()) {}

void RequestQueue::post(CancelToken cancel, std::function<void(bool)> go) {
    lane_->post([self = shared_from_this(), cancel = std::move(cancel), go = std::move(go)]() mutable {
        self->waiting_.push_back({std::move(cancel), std::move(go)});
        if (self->waiting_.size() == 1) self->next();              // else the one before it goes on
    });
}

void RequestQueue::hold(Millis wait) {
    lane_->post([self = shared_from_this(), until = now() + wait] { self->heldUntil_ = std::max(self->heldUntil_, until); });
}

void RequestQueue::next() {
    while (!waiting_.empty()) {
        Waiting& first = waiting_.front();
        const bool cancelled = first.cancel.cancelled();
        const WallTime time = now();
        if (!cancelled && (time < heldUntil_ || !bucket_.tryTake(time))) {
            const Millis wait = std::max(bucket_.waitFor(time), std::chrono::ceil<Millis>(heldUntil_ - time));
            timer_ = lane_->after(std::clamp(wait, Millis(1), kLook), [self = shared_from_this()] { self->next(); });
            return;
        }
        const auto go = std::move(first.go);
        waiting_.pop_front();
        go(!cancelled);
    }
}
JL_COMPONENT_END
