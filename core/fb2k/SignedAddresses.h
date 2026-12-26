#pragma once
#include "common/Url.h"
#include <SDK/foobar2000.h>
#include <stdexcept>
#include <string>
JL_BEGIN
// The messages of decoders that were given a signed address. foobar2000 shows them, and they may name the address.
namespace fb2kx {
// Not for the log or for foobar2000
inline std::string rawMessageOf(const std::exception& e) { return e.what() ? e.what() : "(no message)"; }
inline std::string messageOf(const std::exception& e) { return url::withoutSignatures(rawMessageOf(e)); }

// e again, which is being handled. One whose message holds a signed address goes on as another of the kinds that
// foobar2000 tells apart.
[[noreturn]] inline void rethrow(const std::exception& e) {
    const std::string message = messageOf(e);
    if (message == rawMessageOf(e)) throw;
    if (dynamic_cast<const exception_io_unsupported_format*>(&e)) pfc::throw_exception_with_message<exception_io_unsupported_format>(message.c_str());
    if (dynamic_cast<const exception_io_data*>(&e)) pfc::throw_exception_with_message<exception_io_data>(message.c_str());
    if (dynamic_cast<const exception_io_not_found*>(&e)) pfc::throw_exception_with_message<exception_io_not_found>(message.c_str());
    if (dynamic_cast<const exception_io*>(&e)) pfc::throw_exception_with_message<exception_io>(message.c_str());
    throw std::runtime_error(message);
}
template <class F> auto withoutSecrets(F call) {
    try {
        return call();
    } catch (const std::exception& e) {
        rethrow(e);
    }
}
}
JL_END
