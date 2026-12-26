#pragma once
#include <algorithm>
#include <mutex>
#include <stdexcept>
#include "common/Log.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

struct Lines final : jl::Log {
    void line(std::string_view text) override { std::lock_guard<std::mutex> lock(mutex); all.emplace_back(text); }
    bool has(std::string_view text) const { return std::find(all.begin(), all.end(), text) != all.end(); }
    std::mutex mutex;
    std::vector<std::string> all;
};

template <class F> bool raises(F body) {
    try { body(); } catch (const std::invalid_argument&) { return true; }
    return false;
}
