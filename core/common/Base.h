#pragma once
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <variant>
#include <vector>
// Every core header opens its namespace with these. The Mac loader merges weak symbols across bundles, so nothing in jl may be exported.
#if defined(_WIN32)
#define JL_HIDDEN
#else
#define JL_HIDDEN __attribute__((visibility("hidden")))
#endif
#define JL_BEGIN namespace jl JL_HIDDEN {
#define JL_END }
#define JL_COMPONENT_BEGIN(name) namespace jl JL_HIDDEN { namespace name JL_HIDDEN {
#define JL_COMPONENT_END } }

JL_BEGIN
using Bytes = std::vector<std::uint8_t>;
using ByteView = std::span<const std::uint8_t>;
using SharedBytes = std::shared_ptr<const Bytes>;      // stands in for a retained NSData

enum class ErrorKind { None, Cancelled, NotFound, Exists, Denied, NoSpace, Unreachable, Timeout, TooLarge, Malformed, Failed };
struct Error { ErrorKind kind = ErrorKind::None; int code = 0; std::string message; };   // code: errno, HTTP status or HRESULT, for the log only

template <class T> class Result {                       // std::expected is C++23
public:
    Result(T value) : v_(std::in_place_index<0>, std::move(value)) {}
    Result(Error error) : v_(std::in_place_index<1>, std::move(error)) {}
    explicit operator bool() const { return v_.index() == 0; }
    T& value() { return *std::get_if<0>(&v_); }         // caller has checked
    const T& value() const { return *std::get_if<0>(&v_); }
    const Error& error() const { return *std::get_if<1>(&v_); }
private:
    std::variant<T, Error> v_;
};
using Status = Result<std::monostate>;
JL_END
