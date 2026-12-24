#pragma once
#include "common/Base.h"
JL_BEGIN
namespace path {
// Text only: never touches the disk. Style is an argument, so Windows rules are tested on the Mac.
enum class Style { Posix, Windows };
#if defined(_WIN32)
inline constexpr Style kNative = Style::Windows;
#else
inline constexpr Style kNative = Style::Posix;
#endif
std::string root(std::string_view p, Style s = kNative);            // "/", "C:\", "\\server\share\", or empty
bool isAbsolute(std::string_view p, Style s = kNative);
std::string normalize(std::string_view p, Style s = kNative);       // ".", "..", doubled separators
std::string join(std::string_view base, std::string_view child, Style s = kNative);
std::string_view fileName(std::string_view p, Style s = kNative);
std::string_view stem(std::string_view p, Style s = kNative);
std::string_view extension(std::string_view p, Style s = kNative);  // no dot
std::string parent(std::string_view p, Style s = kNative);
std::vector<std::string_view> components(std::string_view p, Style s = kNative);
bool isWithin(std::string_view p, std::string_view folder, Style s = kNative);   // whole components
struct NameRules { char replacement = '_'; std::size_t maxBytes = 255; bool windowsReserved = false; };   // CON, trailing dot
std::string safeFileName(std::string_view name, const NameRules& rules);
// foobar2000 locations: "file://" + a plain path, not a URL, no percent escapes
std::optional<std::string> fromFb2k(std::string_view location);
std::string toFb2k(std::string_view p);
}
JL_END
