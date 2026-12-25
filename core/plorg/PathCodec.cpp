//
//  PathCodec.cpp
//  foo_plorg
//

#include "plorg/PathCodec.h"

#include "common/Text.h"
#include "plorg/PlainSearch.h"

#include <utility>

JL_COMPONENT_BEGIN(plorg)

std::string escapeComponent(std::string_view component) {
    return replaced(component, "\u00BB", "\u00BB\u00BB");
}

std::string unescapeComponent(std::string_view component) {
    return replaced(component, "\u00BB\u00BB", "\u00BB");
}

std::string encodedName(std::span<const std::string> components) {
    std::vector<std::string> escaped;
    for (const std::string &component : components) {
        if (!component.empty()) escaped.push_back(escapeComponent(component));
    }
    return text::join(escaped, kPathSeparator);
}

std::vector<std::string> splitEncodedName(std::string_view name) {
    std::vector<std::string> parts = splitAt(name, kPathSeparator);
    for (std::string &part : parts) part = unescapeComponent(part);
    return parts;
}

JL_COMPONENT_END
