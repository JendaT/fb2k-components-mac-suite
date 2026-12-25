#include "biography/WikipediaReply.h"
#include "biography/ReplyValues.h"
#include "common/Text.h"
JL_COMPONENT_BEGIN(biography)
std::optional<std::string> englishTitle(const Json& reply) {
    const Json* entities = reply.find("entities");
    if (!entities || !entities->asObject()) return std::nullopt;
    for (const auto& [id, entity] : *entities->asObject()) {       // one, under the id that was asked for
        const Json* links = entity.find("sitelinks");
        const Json* english = links ? links->find("enwiki") : nullptr;
        const std::string* title = english ? textIn(*english, "title") : nullptr;
        if (title && !title->empty()) return *title;
    }
    return std::nullopt;
}

std::optional<std::string> articleSummary(const Json& reply) {
    if (const std::string* type = textIn(reply, "type"); type && *type == "disambiguation") return std::nullopt;
    const std::string* extract = textIn(reply, "extract");
    const std::string_view text = extract ? text::trim(*extract) : std::string_view();
    return text.empty() ? std::nullopt : std::optional(std::string(text));
}
JL_COMPONENT_END
