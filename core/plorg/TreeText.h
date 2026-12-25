//
//  TreeText.h
//  foo_plorg
//
//  The tree as it is saved: the YAML of foo_plorg.yaml and of exported trees,
//  read and written by hand. A YAML library would read and write other files.
//

#pragma once

#include "common/Json.h"
#include "plorg/PlaylistNode.h"

#include <optional>
#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(plorg)

// Backslash and double quote.
std::string escapeQuoted(std::string_view s);
std::string unescapeQuoted(std::string_view s);

// The whole file: a comment, node_format ("%node_name%" if there is none), the tree.
std::string treeText(const Nodes &roots, const std::optional<std::string> &nodeFormat);

struct TreeFileContent {
    Nodes roots;  // empty: the file has no tree to use
    std::optional<std::string> nodeFormat;
};
TreeFileContent parseTreeFile(std::string_view text, const MakeNode &make = makeNode);

// The nodes alone, for an import. Reads files that were changed by hand a little
// differently: every line ends the folders that are not above it, not only one
// with a node.
Nodes parseNodeList(std::string_view text, const MakeNode &make = makeNode);

// "value" from a line like `- folder: "value"`, unescaped if it is in quotes.
std::optional<std::string> quotedValue(std::string_view line, std::string_view prefix);

// A node as versions before foo_plorg.yaml stored it in foobar2000's settings.
NodePtr nodeFromJson(const Json &value, const MakeNode &make = makeNode);

JL_COMPONENT_END
