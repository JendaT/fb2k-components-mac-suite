//
//  XMLCheck.h
//  foo_plorg_mac
//
//  A second opinion on the syntax of an edited collection, from a parser that
//  is not ours. Foundation only.
//

#pragma once

#include <string_view>

namespace plorg_link {

// NSXMLParser reads it to the end without a complaint.
bool acceptedByXMLParser(std::string_view xml);

} // namespace plorg_link
