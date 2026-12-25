//
//  SearchFold.mm
//  foo_simplaylist_mac
//
//  See SearchFold.h.
//

#include "SearchFold.h"
#include "common/Text.h"
#include "simplaylist/HostText.h"
#include "simplaylist/TagValues.h"
#include "CoreNames.h"

#include <optional>

namespace {

// The text folded by these flags, in NFC when asked.
std::string folded(std::string_view utf8, unsigned flags, bool composed) {
    if (isAsciiText(utf8)) return jl::text::lowerAscii(utf8);  // most tags
    const std::optional<std::string> text = readHostText(utf8);
    if (!text) return jl::text::lowerAscii(utf8);
    const std::string out = jl::text::fold(*text, flags);
    return composed ? jl::text::normalize(out, jl::text::Form::Composed) : out;
}

}  // namespace

std::string searchFold(std::string_view utf8) {
    return folded(utf8, jl::text::FoldCase | jl::text::FoldDiacritics | jl::text::FoldWidth, false);
}

std::string tagKey(std::string_view utf8) {
    return folded(TagValues::trimmed(utf8), jl::text::FoldCase, true);
}
