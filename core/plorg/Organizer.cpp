//
//  Organizer.cpp
//  foo_plorg
//

#include "plorg/Organizer.h"

#include "common/Text.h"
#include "plorg/PathCodec.h"
#include "plorg/PlainSearch.h"
#include "plorg/PlorgSettings.h"

#include <algorithm>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

bool Organizer::encodingEnabled() const {
    return settings->getBool(settings::kPathEncodedNames, settings::kDefaultPathEncodedNames);
}

std::optional<size_t> Organizer::find(const NodePtr &playlist) const {
    const auto name = playlist ? tree.foobarName(*playlist) : std::nullopt;
    return name ? playlists->find(*name) : std::nullopt;
}

Result<std::string> Organizer::text(const std::string &path) const {
    const Result<Bytes> data = files->read(path);
    if (!data) return data.error();
    auto out = text::decodeLikeNSString({reinterpret_cast<const char *>(data.value().data()), data.value().size()});
    if (!out) return Error{ErrorKind::Malformed, 0, "The file isn't UTF-8 text."};
    return *std::move(out);
}

Status Organizer::save(const std::string &path, std::string_view text) const {
    return files->write(path, {reinterpret_cast<const uint8_t *>(text.data()), text.size()});
}

std::string leafName(const PlaylistNode &node) {
    return node.isFolder() ? node.name : std::string(afterLast(node.name, kPathSeparator));
}

std::vector<PlaylistNode *> foldersAbove(const PlaylistNode &node) {
    std::vector<PlaylistNode *> out;
    for (PlaylistNode *folder = node.parent(); folder; folder = folder->parent()) out.push_back(folder);
    std::ranges::reverse(out);
    return out;
}

JL_COMPONENT_END
