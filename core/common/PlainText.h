#pragma once
#include "common/Base.h"
JL_BEGIN
// Text from web services that comes with bits of HTML in it. Not an HTML parser: what these leave is shown as text and
// never as HTML.
namespace text {
// "&amp;", "&lt;", "&gt;", "&quot;", "&#39;" and "&nbsp;" (a plain space), nothing else. One after another in this order,
// so "&amp;lt;" becomes "<".
std::string decodeEntities(std::string_view s);
// Without every "<...>" that has something in it. "<>" and a "<" that is never closed stay.
std::string stripTags(std::string_view s);
// Decoded first, so a tag that was written as "&lt;b&gt;" goes too.
std::string plainFromHtml(std::string_view s);
}
JL_END
