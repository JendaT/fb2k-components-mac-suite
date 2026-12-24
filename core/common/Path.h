#pragma once
#include "common/Base.h"
JL_BEGIN
namespace path {
// Text only: never touches the disk. Style is an argument, so Windows rules are tested on the Mac.
// Names, stems and extensions are what NSString finds. A function that returns a string drops doubled and trailing
// separators, and with Style::Windows writes "\" for "/". Views point into the argument.
enum class Style { Posix, Windows };
#if defined(_WIN32)
inline constexpr Style kNative = Style::Windows;
#else
inline constexpr Style kNative = Style::Posix;
#endif
std::string root(std::string_view p, Style s = kNative);            // "/", "C:\", "\\server\share\", empty for "C:a" and "\a" too
bool isAbsolute(std::string_view p, Style s = kNative);
// With Style::Windows, ".\C:a" keeps its dot: without it the name would be a drive.
std::string normalize(std::string_view p, Style s = kNative);       // resolves "." and ".." too; not in "\\?\", where they are names
// Appends child even if it starts with a separator or a drive. Its ".." stay.
std::string join(std::string_view base, std::string_view child, Style s = kNative);
std::string_view fileName(std::string_view p, Style s = kNative);   // a root's is the root
std::string_view stem(std::string_view p, Style s = kNative);
std::string_view extension(std::string_view p, Style s = kNative);  // no dot
std::string parent(std::string_view p, Style s = kNative);          // a root's is the root, a single name's is empty
std::vector<std::string_view> components(std::string_view p, Style s = kNative);   // the root is the first
// Resolves dots. By text alone "a" isn't known to be in "../a", so that is false.
bool isWithin(std::string_view p, std::string_view folder, Style s = kNative);   // whole components; the folder itself is in it
struct NameRules { char replacement = '_'; std::size_t maxBytes = 255; bool windowsReserved = false; };   // CON, trailing dot
// One name, never empty, "." or "..". The cut takes the end, extension included: add that afterwards.
std::string safeFileName(std::string_view name, const NameRules& rules);
// foobar2000 locations: "file://" + a plain path, not a URL, no percent escapes
std::optional<std::string> fromFb2k(std::string_view location);
std::string toFb2k(std::string_view p);
}
JL_END
