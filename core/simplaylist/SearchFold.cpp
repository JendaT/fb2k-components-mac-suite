//
//  SearchFold.cpp
//  foo_simplaylist_mac
//
//  See SearchFold.h.
//

#include "SearchFold.h"
#include "HostText.h"
#include "TagValues.h"
#include "common/Text.h"

#include <optional>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

// The text folded by these flags, in NFC when asked.
std::string folded(std::string_view utf8, unsigned flags, bool composed) {
    if (isAsciiText(utf8)) return text::lowerAscii(utf8);  // most tags
    const std::optional<std::string> read = readHostText(utf8);
    if (!read) return text::lowerAscii(utf8);
    const std::string out = text::fold(*read, flags);
    return composed ? text::normalize(out, text::Form::Composed) : out;
}

}  // namespace

std::string searchFold(std::string_view utf8) {
    return folded(utf8, text::FoldCase | text::FoldDiacritics | text::FoldWidth, false);
}

std::string tagKey(std::string_view utf8) {
    return folded(TagValues::trimmed(utf8), text::FoldCase, true);
}

JL_COMPONENT_END
