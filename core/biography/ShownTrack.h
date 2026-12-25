#pragma once
#include "common/Base.h"
JL_COMPONENT_BEGIN(biography)
// Which track the panel follows, and whose biography that asks for.

// The item of the active playlist: the one with the focus if it is selected, else the first selected one. Nothing: the
// playing track counts. Without a focus the selection isn't looked at.
std::optional<std::size_t> shownItem(std::size_t count, std::optional<std::size_t> focus, const std::function<bool(std::size_t)>& selected);

// The first value of the first tag that has any text. Empty if there is none, or if it is no UTF-8. tag may give null.
std::string artistOf(const std::function<const char*(const char* name)>& tag);
JL_COMPONENT_END
