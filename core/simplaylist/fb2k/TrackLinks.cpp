//
//  TrackLinks.cpp
//  foo_simplaylist_mac
//

#include "TrackLinks.h"

#include "TagRead.h"
#include "common/Text.h"
#include "simplaylist/SearchFold.h"
#include "simplaylist/SearchHost.h"
#include "simplaylist/TagValues.h"

#include <algorithm>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

using BrowserLinks::LinkKind;
using SourceRelations::Relation;

namespace {

titleformat_object::ptr compiled(const char *pattern) {
    titleformat_object::ptr script;
    titleformat_compiler::get()->compile_safe(script, pattern);
    return script;
}
std::string formatted(const metadb_handle_ptr &track, const titleformat_object::ptr &script) {
    pfc::string8 text;
    if (track.is_empty() || script.is_empty() || !track->format_title(nullptr, text, script, nullptr)) return {};
    return text.c_str();
}
// The track's title as the list has it: the file's name for one with no title.
std::string titleOf(const metadb_handle_ptr &track) {
    static const auto *const script = new titleformat_object::ptr(compiled("%title%"));
    return formatted(track, *script);
}
void setOrigin(BrowserLinks::Navigation &go, const metadb_handle_ptr &track) {
    if (track.is_empty()) return;
    go.location = track->get_path();
    go.subsong = track->get_subsong_index();
}

}  // namespace

LocalGroups::Fields linkFieldsOf(const metadb_handle_ptr &track) {
    static const auto *const script = new titleformat_object::ptr(compiled(LocalGroups::kScript));
    const std::string text = formatted(track, *script);
    return text.empty() ? LocalGroups::Fields{} : LocalGroups::split(text);
}

BrowserLinks::LinkTarget linkTargetOf(LinkKind kind, const std::string &value, const metadb_handle_ptr &track) {
    if (!BrowserLinks::tagKind(kind)) return BrowserLinks::linkTarget(kind, linkFieldsOf(track));
    const TagTexts texts = tagTextsOf(track);
    if (kind == LinkKind::Year) return BrowserLinks::yearTarget(texts.date);
    if (kind == LinkKind::Bpm) return BrowserLinks::bpmTarget(texts.bpm);
    const std::string key = tagKey(value);
    const std::vector<std::string> genres = TagValues::genresOf(texts.genres);
    const bool has = std::any_of(genres.begin(), genres.end(), [&](const std::string &genre) { return tagKey(genre) == key; });
    return has ? BrowserLinks::genreTarget(value, key) : BrowserLinks::LinkTarget{};
}

// A title that isn't UTF-8 leaves an item with none.
std::optional<std::string> goToTitleOf(LinkKind kind, const metadb_handle_ptr &track) {
    if (track.is_empty()) return std::nullopt;
    const std::string title = BrowserLinks::goToTitle(kind, BrowserLinks::linkTarget(kind, linkFieldsOf(track)).label);
    if (title.empty()) return std::nullopt;
    return text::decodeLikeNSString(title).value_or("");
}

std::vector<GoToTag> goToTagsOf(const metadb_handle_ptr &track) {
    std::vector<GoToTag> tags;
    if (track.is_empty()) return tags;
    const TagTexts texts = tagTextsOf(track);
    const auto add = [&](LinkKind kind, const BrowserLinks::LinkTarget &target, const std::string &value) {
        std::optional<std::string> title = text::decodeLikeNSString(BrowserLinks::goToTitle(kind, target.label));
        std::optional<std::string> held = text::decodeLikeNSString(value);
        if (title && !title->empty() && held) tags.push_back({std::move(*title), kind, std::move(*held)});
    };
    add(LinkKind::Year, BrowserLinks::yearTarget(texts.date), {});
    add(LinkKind::Bpm, BrowserLinks::bpmTarget(texts.bpm), {});
    std::vector<std::string> seen;
    for (const std::string &genre : TagValues::genresOf(texts.genres)) {
        const std::string key = tagKey(genre);
        if (std::find(seen.begin(), seen.end(), key) != seen.end()) continue;
        seen.push_back(key);
        add(LinkKind::Genre, BrowserLinks::genreTarget(genre, key), genre);
    }
    return tags;
}

std::vector<SourceMenuItem> sourceItemsOf(const search::TrackSource &source, const metadb_handle_ptr &track) {
    std::vector<SourceMenuItem> items;
    if (track.is_empty()) return items;
    const auto add = [&](Relation relation, const std::string &text, bool enabled) {
        std::optional<std::string> title = text::decodeLikeNSString(text);
        if (title && !title->empty() && source.answers(relation)) items.push_back({std::move(*title), source.provider, relation, enabled});
    };
    if (source.ready()) {
        const LocalGroups::Fields fields = linkFieldsOf(track);
        for (const LinkKind kind : {LinkKind::Album, LinkKind::Artist}) {
            add(*BrowserLinks::linkRelation(kind),
                BrowserLinks::sourceGoToTitle(kind, BrowserLinks::linkTarget(kind, fields).label, source.name), true);
        }
    }
    add(Relation::Radio, SourceRelations::radioTitle(source.name), source.state != SearchSession::SourceState::SignedOut);
    return items;
}

BrowserLinks::Navigation wayTo(LinkKind kind, const std::string &value, const metadb_handle_ptr &track) {
    BrowserLinks::Navigation go;
    go.kind = kind;
    go.target = linkTargetOf(kind, value, track);
    if (const auto tag = BrowserLinks::tagKind(kind)) go.tag = TagValues::Ref{*tag, go.target.key};
    setOrigin(go, track);
    return go;
}

// The Browser's label is the album's or artist's, as Local's link has it, or the radio's.
BrowserLinks::Navigation wayToSource(std::string provider, Relation relation, const metadb_handle_ptr &track, bool orLocal) {
    BrowserLinks::Navigation go;
    go.provider = std::move(provider);
    go.relation = relation;
    if (relation == Relation::Radio) {
        go.target.label = SourceRelations::radioLabel(titleOf(track));
    } else {
        go.kind = relation == Relation::Album ? LinkKind::Album : LinkKind::Artist;
        go.target = BrowserLinks::linkTarget(go.kind, linkFieldsOf(track));
        if (!orLocal) go.target.key.clear();
    }
    setOrigin(go, track);
    return go;
}

JL_COMPONENT_END
