#include "common/LinkPaths.h"

#include "common/Text.h"

JL_COMPONENT_BEGIN(link_paths)
inline namespace v1 {
namespace {

std::string composed(const std::string &name) {
    // normalize would replace the bytes that aren't UTF-8, and two such names could then look the same.
    return text::isValidUtf8(name) ? text::normalize(name, text::Form::Composed) : name;
}

bool sameShare(const std::string &a, const std::string &b) {
    if (!text::isValidUtf8(a) || !text::isValidUtf8(b)) return text::equalsAsciiCase(a, b);
    return text::equalFolded(a, b, text::FoldCase);
}

}  // namespace

const NameRules &nameRules() {
    static constexpr NameRules rules{composed, sameShare};
    return rules;
}

std::string texts::status(const LinkTarget &link) {
    switch (link.state) {
        case LinkState::NotSet: break;
        case LinkState::NotOnThisMac: return std::string(kStatusNotOnThisMac);
        case LinkState::NotALink: return std::string(kStatusNotALink);
        case LinkState::PointsTo: return "Points to " + (text::isValidUtf8(link.target) ? link.target : "?") + ".";
    }
    return std::string(kStatusNotSet);
}

}  // namespace v1
JL_COMPONENT_END
