#pragma once
#include "common/Base.h"
JL_COMPONENT_BEGIN(biography)
// How well a service's artist fits the name that was asked for. The higher, the better. WithoutArticle is never certain:
// Field and The Field are two artists. A name within another doesn't fit.
enum class NameMatch { None, WithoutArticle, Folded, Exact };
NameMatch matchNames(std::string_view returned, std::string_view asked);

// The same for all spellings of a name: without case, marks, width, punctuation and spaces, and with "&" as "and". A name of
// nothing but signs keeps them, so only an empty name has an empty key.
std::string nameKey(std::string_view name);

// The artists of a credit that is no name itself, in order: cut at "feat.", "ft.", "featuring" and "with", and only if there is
// none of them at "&", "x", "vs.", ",", "/", ";" and "presents". A part may be cut again. One part: there is nothing to cut.
std::vector<std::string> creditParts(std::string_view credit);

bool isNobody(std::string_view name);                              // Various Artists, VA, Various, Unknown Artist, [unknown], or no name
JL_COMPONENT_END
