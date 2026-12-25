//
//  TreeText.cpp
//  foo_plorg
//

#include "plorg/TreeText.h"

#include "common/Text.h"
#include "plorg/PlainSearch.h"

#include <algorithm>
#include <cstddef>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

namespace {

using Kind = PlaylistNode::Kind;

constexpr std::string_view kFolder = "- folder:", kPlaylist = "- playlist:", kFormat = "node_format:";

// Foundation's line ends, each one by itself: "\r\n" makes an empty line, which
// is skipped.
std::vector<std::string_view> lines(std::string_view s) {
    std::vector<std::string_view> out;
    size_t start = 0;
    for (size_t i = 0; i < s.size();) {
        const std::string_view rest = s.substr(i);
        size_t length = 0;
        if (rest[0] >= '\n' && rest[0] <= '\r') length = 1;
        else if (rest.starts_with("\u0085")) length = 2;
        else if (rest.starts_with("\u2028") || rest.starts_with("\u2029")) length = 3;
        if (length > 0) {
            out.push_back(s.substr(start, i - start));
            start = i + length;
        }
        i += length > 0 ? length : 1;
    }
    out.push_back(s.substr(start));
    return out;
}

std::string_view trimmed(std::string_view s) {
    return text::trim(s, text::TrimSet::Whitespace);
}

struct Line {
    int64_t indent;
    std::string_view text;
};

// Nothing for one that is empty or a comment.
std::optional<Line> parsedLine(std::string_view raw) {
    if (raw.empty() || raw.starts_with('#')) return std::nullopt;
    const std::string_view content = trimmed(raw);
    if (content.empty()) return std::nullopt;
    return Line{static_cast<int64_t>(std::min(raw.find_first_not_of(' '), raw.size())), content};
}

NodePtr parsedNode(std::string_view line, const MakeNode &make) {
    for (const auto &[prefix, kind] : {std::pair(kFolder, Kind::Folder), std::pair(kPlaylist, Kind::Playlist)}) {
        if (!line.starts_with(prefix)) continue;
        auto name = quotedValue(line, prefix);
        return name ? make(kind, *std::move(name)) : nullptr;
    }
    return nullptr;
}

// The folders above the line that is read.
class OpenFolders {
public:
    void closeFrom(int64_t indent) {
        while (!open_.empty() && open_.back().second >= indent) open_.pop_back();
    }
    void setExpanded(std::string_view line) {
        if (!open_.empty()) open_.back().first->expanded = contains(line, "true");
    }
    void add(const NodePtr &node, int64_t indent, Nodes &roots) {
        if (open_.empty()) roots.push_back(node);
        else open_.back().first->add(node);
        if (node->isFolder()) open_.emplace_back(node, indent);
    }

private:
    std::vector<std::pair<NodePtr, int64_t>> open_;
};

void write(std::string &out, const PlaylistNode &node, size_t indent) {
    const std::string spaces(indent, ' ');
    out += spaces + (node.isFolder() ? "- folder: \"" : "- playlist: \"") + escapeQuoted(node.name) + "\"\n";
    if (!node.isFolder()) return;
    if (node.expanded) out += spaces + "  expanded: true\n";
    if (node.children().empty()) return;
    out += spaces + "  items:\n";
    for (const NodePtr &child : node.children()) write(out, *child, indent + 2);
}

} // namespace

std::string escapeQuoted(std::string_view s) {
    return replaced(replaced(s, "\\", "\\\\"), "\"", "\\\"");
}

std::string unescapeQuoted(std::string_view s) {
    return replaced(replaced(s, "\\\"", "\""), "\\\\", "\\");
}

std::string treeText(const Nodes &roots, const std::optional<std::string> &nodeFormat) {
    std::string out = "# Playlist Organizer Configuration\n";
    out += "node_format: \"" + escapeQuoted(nodeFormat.value_or("%node_name%")) + "\"\n\n";
    out += roots.empty() ? "tree: []\n" : "tree:\n";
    for (const NodePtr &node : roots) write(out, *node, 1);
    return out;
}

TreeFileContent parseTreeFile(std::string_view text, const MakeNode &make) {
    TreeFileContent out;
    OpenFolders open;
    bool inTree = false;
    for (const std::string_view raw : lines(text)) {
        const auto line = parsedLine(raw);
        if (!line) continue;
        if (line->text.starts_with(kFormat)) {
            std::string_view value = trimmed(line->text.substr(kFormat.size()));
            if (value.size() >= 2 && value.starts_with('"') && value.ends_with('"')) value = value.substr(1, value.size() - 2);
            out.nodeFormat = unescapeQuoted(value);
        } else if (line->text.starts_with("tree:")) {
            inTree = true;
        } else if (inTree && line->text.starts_with("expanded:")) {
            open.setExpanded(line->text);
        } else if (const NodePtr node = inTree ? parsedNode(line->text, make) : nullptr) {
            open.closeFrom(line->indent);
            open.add(node, line->indent, out.roots);
        }
    }
    return out;
}

Nodes parseNodeList(std::string_view text, const MakeNode &make) {
    Nodes roots;
    OpenFolders open;
    bool inTree = false;
    for (const std::string_view raw : lines(text)) {
        const auto line = parsedLine(raw);
        if (!line) continue;
        if (line->text.starts_with("tree:")) {
            inTree = true;
            continue;
        }
        if (!inTree) continue;
        open.closeFrom(line->indent);
        if (line->text.starts_with("expanded:")) open.setExpanded(line->text);
        else if (const NodePtr node = parsedNode(line->text, make)) open.add(node, line->indent, roots);
    }
    return roots;
}

std::optional<std::string> quotedValue(std::string_view line, std::string_view prefix) {
    const auto found = text::find(line, prefix, 0);
    if (!found) return std::nullopt;
    const std::string_view value = trimmed(line.substr(found->at + found->length));
    if (value.size() < 2 || !value.starts_with('"') || !value.ends_with('"')) return std::string(value);
    return unescapeQuoted(value.substr(1, value.size() - 2));
}

NodePtr nodeFromJson(const Json &value, const MakeNode &make) {
    const auto textOf = [&](std::string_view key) {
        const Json *member = value.find(key);
        return member ? member->asString() : nullptr;
    };
    if (const std::string *folderName = textOf("folder")) {
        const NodePtr folder = make(Kind::Folder, *folderName);
        const Json *expanded = value.find("expanded"), *items = value.find("items");
        folder->expanded = expanded && expanded->numberAsDouble().value_or(0) != 0;
        if (const Json::Array *array = items ? items->asArray() : nullptr) {
            for (const Json &item : *array) {
                if (const NodePtr child = nodeFromJson(item, make)) folder->add(child);
            }
        }
        return folder;
    }
    const std::string *playlistName = textOf("playlist");
    return playlistName ? make(Kind::Playlist, *playlistName) : nullptr;
}

JL_COMPONENT_END
