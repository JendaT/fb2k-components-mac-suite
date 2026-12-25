#include "common/PlainText.h"
#include "common/tests/Check.h"

using namespace jl;

TEST(entities) {
    CHECK_EQ(text::decodeEntities("a &amp; b &lt;i&gt; &quot;c&quot; it&#39;s&nbsp;d"), "a & b <i> \"c\" it's d");
    CHECK_EQ(text::decodeEntities("&amp;lt; &amp;amp; &AMP; &copy; &#38; &amp"), "< &amp; &AMP; &copy; &#38; &amp");
    CHECK_EQ(text::decodeEntities("&&amp;amp;"), "&&amp;");
    CHECK_EQ(text::decodeEntities("&lt;\xCC\x81"), "&lt;\xCC\x81");           // the accent belongs to the ";"
    CHECK_EQ(text::decodeEntities(""), "");
}

TEST(tags) {
    CHECK_EQ(text::stripTags("a<b>c</b>d<br/>\n<a href=\"x\ny\">z</a>"), "acd\nz");
    CHECK_EQ(text::stripTags("1 < 2"), "1 < 2");
    CHECK_EQ(text::stripTags("<>x<>"), "<>x<>");
    CHECK_EQ(text::stripTags("<<b>x>"), "x>");
    CHECK_EQ(text::stripTags("<><b>x<b"), "<>x<b");
    CHECK_EQ(text::stripTags(">x<"), ">x<");
    CHECK_EQ(text::plainFromHtml("&lt;script&gt;x&lt;/script&gt; &amp;lt;b&amp;gt;y"), "x y");
}
