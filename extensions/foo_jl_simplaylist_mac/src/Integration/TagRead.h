//
//  TagRead.h
//  foo_simplaylist_mac
//
//  core/simplaylist/fb2k/TagRead.h, with the genres' keys that Local's table compares.
//

#pragma once

#include "simplaylist/SearchFold.h"
#include "simplaylist/fb2k/TagRead.h"
#include "../Core/CoreNames.h"

namespace simplaylist {

inline TagFacts tagFactsOf(const TagTexts &texts) {
    return jl::simplaylist::tagFactsOf(texts, [](const std::string &genre) { return tagKey(genre); });
}

}  // namespace simplaylist
