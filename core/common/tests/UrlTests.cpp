#include "common/tests/UrlCases.h"

using namespace jl;
using path::Style;
using Text = std::optional<std::string>;

TEST(recordedFoundationAnswers) {
    const std::vector<urlcases::Case> cases = urlcases::load();
    CHECK(cases.size() > 300);
    for (const urlcases::Case& c : cases) urlcases::check(c);
}

TEST(encodeSets) {
    using enum url::Allowed;
    std::string ascii;
    for (int c = 0; c < 128; ++c) ascii += static_cast<char>(c);
    const auto kept = [&](url::Allowed set) {
        std::string out;
        for (const char c : ascii)
            if (url::encode(std::string_view(&c, 1), set).size() == 1 && !(c >= '0' && c <= '9')
                && !(c >= 'A' && c <= 'Z') && !(c >= 'a' && c <= 'z')) out += c;
        return out;
    };
    CHECK_EQ(kept(Unreserved), "-._~");
    CHECK_EQ(kept(QueryValue), "!$'()*+,-./:;?@_~");
    CHECK_EQ(kept(FormValue), "!$'()*,-./:;?@_~");
    CHECK_EQ(kept(Path), "!$&'()*+,-./;=@_~");
    CHECK_EQ(kept(PathSegment), "!$&'()*+,-.;=@_~");
    CHECK_EQ(url::encode("a:b/c:\xC3\xA9", Path), "a%3Ab/c:%C3%A9");         // a ":" after the first "/" ends no scheme
    CHECK_EQ(url::encode("a:b/c:d", PathSegment), "a%3Ab%2Fc%3Ad");
    CHECK_EQ(url::encode("[::1]", Host), "[::1]");
    CHECK_EQ(url::encode("a&b+c?d/e=f", Query, "&+?/"), "a%26b%2Bc%3Fd%2Fe=f");
    CHECK_EQ(url::encode("a-b_c.d~", Unreserved, "-._~"), "a%2Db%5Fc%2Ed%7E");
}

TEST(decode) {
    CHECK_EQ(url::decode("a%20b%C3%a9+"), Text("a b\xC3\xA9+"));
    CHECK_EQ(url::decode("%00"), Text(std::string(1, '\0')));
    CHECK_EQ(url::decode(""), Text(""));
    for (const char* bad : {"%", "%4", "%zz", "a%2", "%FF", "%C3", "%C3x", "%ED%A0%80", "%C0%80", "%F0%80%80%80", "%F4%90%80%80", "\xFF"})
        CHECK(!url::decode(bad));
}

TEST(splitParts) {
    const auto p = url::split("https://u:p@h.example:8080/a%20b;c?q=1#f");
    CHECK(p);
    CHECK_EQ(p->scheme, "https");
    CHECK_EQ(p->user, "u:p");
    CHECK_EQ(p->host, "h.example");
    CHECK_EQ(*p->port, 8080);
    CHECK_EQ(p->path, "/a%20b;c");
    CHECK_EQ(p->query, "q=1");
    CHECK_EQ(p->fragment, "f");
    CHECK(p->hasHost && p->hasQuery && p->hasFragment);
    CHECK_EQ(url::split("http://[::1]:80/")->host, "[::1]");
    CHECK(!url::split("http://\xFF/"));
    CHECK(!url::splitLikeNSURL("http://h/\xFF"));
}

// Where RFC 3986 and NSURL disagree.
TEST(splitFollowsTheRfc) {
    CHECK(url::split("http://u:p:q@h/"));
    CHECK(url::split("http://[fe80::1%25en0]/"));
    CHECK(url::split("http://[v1.a:b]/"));
    for (const char* bad : {"http://[x]/", "http://[]/", "http://[1.2.3.4]/", "http://[::1%25]/", "http://[v.a]/", "http://[v1.]/",
                            ":x", "://h/", "1a:b", "@a:b"}) CHECK(!url::split(bad));
    CHECK(!url::splitLikeNSURL(":x"));
}

TEST(composeKeepsEmptyParts) {
    for (const char* s : {"file:///a", "http://h?", "http://h#", "http://h/?#", "//h/p", "a/b", "", "mailto:a@b", "http://", "http:a",
                          "http://u:p@h:1/x?y#z", "////x"}) CHECK_EQ(url::compose(*url::split(s)), s);
    url::Parts p;
    p.scheme = "https";
    p.host = "h";
    p.path = "a";
    p.query = "b=c";
    CHECK_EQ(url::compose(p), "https://h/a?b=c");
    url::Parts slashes;
    slashes.path = "//not-a-host";
    CHECK_EQ(url::compose(slashes), "/.//not-a-host");
}

TEST(hostNames) {
    CHECK_EQ(url::cleanLikeNSURL("http://b\xC3\xBC" "cher.example/"), Text("http://xn--bcher-kva.example/"));
    CHECK_EQ(url::cleanLikeNSURL("tidal://\xC5\x99/"), Text("tidal://%C5%99/"));
    CHECK_EQ(url::cleanLikeNSURL("http://\xE5\xB5\xB9\xE7\xA2\x95/"), Text("http://xn--bpt861d/"));
    // A name has at most 63 bytes, the whole host 253.
    const auto accepted = [](const std::string& host) { return url::cleanLikeNSURL("http://" + host + "/").has_value(); };
    const std::string label(61, 'a');
    CHECK(accepted("\xC3\xBC" + std::string(55, 'a')));
    CHECK(!accepted("\xC3\xBC" + std::string(56, 'a')));
    const std::string three = label + "." + label + "." + label + ".";    // 186 bytes, "\xC3\xBC" makes 7 more
    CHECK(accepted(three + "\xC3\xBC." + std::string(59, 'a')));
    CHECK(!accepted(three + "\xC3\xBC." + std::string(60, 'a')));
    CHECK(!url::cleanLikeNSURL("http://\xD7\x90/"));                       // Hebrew: refused, NSURL has xn--4db
    CHECK(!url::cleanLikeNSURL("http://e\xCC\x81/"));                      // a combining accent: the same
}

TEST(query) {
    const url::Query q = url::parseQuery("a=1&b&c=&a=%26%3D+x&%zz");
    CHECK_EQ(q.size(), 5);
    CHECK_EQ(q[3].second, Text("%26%3D+x"));                               // "%zz" is invalid, so nothing is decoded
    CHECK_EQ(url::parseQuery("a=%26%3D+x")[0].second, Text("&=+x"));
    CHECK(url::parseQuery("").empty());
    CHECK_EQ(url::composeQuery({{"filter[id]", "1,2"}, {"n", std::nullopt}, {"q", "a&b=c+d"}}), "filter%5Bid%5D=1,2&n&q=a%26b%3Dc+d");
    CHECK_EQ(url::composeQuery({{"q", "c+d"}}, url::Allowed::FormValue), "q=c%2Bd");
    CHECK_EQ(url::composeQuery({}), "");
}

TEST(resolveExamplesOfTheRfc) {
    const std::pair<const char*, const char*> cases[] = {
        {"g:h", "g:h"}, {"g", "http://a/b/c/g"}, {"./g", "http://a/b/c/g"}, {"g/", "http://a/b/c/g/"}, {"/g", "http://a/g"},
        {"//g", "http://g"}, {"?y", "http://a/b/c/d;p?y"}, {"g?y", "http://a/b/c/g?y"}, {"#s", "http://a/b/c/d;p?q#s"},
        {"g#s", "http://a/b/c/g#s"}, {"g?y#s", "http://a/b/c/g?y#s"}, {";x", "http://a/b/c/;x"}, {"g;x", "http://a/b/c/g;x"},
        {"g;x?y#s", "http://a/b/c/g;x?y#s"}, {"", "http://a/b/c/d;p?q"}, {".", "http://a/b/c/"}, {"./", "http://a/b/c/"},
        {"..", "http://a/b/"}, {"../", "http://a/b/"}, {"../g", "http://a/b/g"}, {"../..", "http://a/"}, {"../../", "http://a/"},
        {"../../g", "http://a/g"}, {"../../../g", "http://a/g"}, {"../../../../g", "http://a/g"}, {"/./g", "http://a/g"},
        {"/../g", "http://a/g"}, {"g.", "http://a/b/c/g."}, {".g", "http://a/b/c/.g"}, {"g..", "http://a/b/c/g.."},
        {"..g", "http://a/b/c/..g"}, {"./../g", "http://a/b/g"}, {"./g/.", "http://a/b/c/g/"}, {"g/./h", "http://a/b/c/g/h"},
        {"g/../h", "http://a/b/c/h"}, {"g;x=1/./y", "http://a/b/c/g;x=1/y"}, {"g;x=1/../y", "http://a/b/c/y"},
        {"g?y/./x", "http://a/b/c/g?y/./x"}, {"g?y/../x", "http://a/b/c/g?y/../x"}, {"g#s/./x", "http://a/b/c/g#s/./x"},
        {"g#s/../x", "http://a/b/c/g#s/../x"}, {"http:g", "http:g"}};
    for (const auto& [reference, expected] : cases) CHECK_EQ(url::resolve("http://a/b/c/d;p?q", reference), Text(expected));
    CHECK(!url::resolve("/a/b", "c"));                                     // the base has no scheme
    CHECK(!url::resolve("http://a", "http://h h/"));
    CHECK_EQ(url::resolve("http://a/b#f", ""), Text("http://a/b"));        // NSURL keeps the fragment of the base
    CHECK_EQ(url::resolve("s:/a/b", "..//g"), Text("s:/.//g"));            // "g" doesn't become a host
}

// What NSURLSession requested for these Location headers.
TEST(resolveRedirects) {
    const std::pair<const char*, const char*> cases[] = {
        {"/ok/\xE9?x", "https://a/ok/%E9?x"}, {"/ok/\xC3\xA9\xE9?x=\xFF", "https://a/ok/%C3%A9%E9?x=%FF"},
        {"/ok/\xC3\xA9 b|c?t=\xC3\xA9", "https://a/ok/%C3%A9%20b%7Cc?t=%C3%A9"}, {"/ok/%zz?\xE9%zz", "https://a/ok/%25zz?%E9%25zz"},
        {"ok/\xE9#f\xE9", "https://a/ok/%E9#f%E9"}, {"/ok/\xED\xA0\x80\xE9", "https://a/ok/%ED%A0%80%E9"}, {"?ok=\xE9", "https://a/r?ok=%E9"}};
    for (const auto& [location, expected] : cases) CHECK_EQ(url::resolve("https://a/r", location), Text(expected));
}

TEST(fileUrls) {
    CHECK_EQ(url::fileUrl("/a b/%41;c#d", Style::Posix), "file:///a%20b/%2541%3Bc%23d");
    CHECK_EQ(url::fileUrl("/\xC3\xA9", Style::Posix), "file:///%C3%A9");   // NSURL decomposes the letter
    CHECK_EQ(url::pathOfFileUrl("file:///a%20b/", Style::Posix), Text("/a b"));
    CHECK_EQ(url::pathOfFileUrl("FILE://host/a%2Fb%00", Style::Posix), Text("/a%2Fb%00"));
    CHECK_EQ(url::pathOfFileUrl("file:///", Style::Posix), Text("/"));
    for (const char* bad : {"/a", "http://h/a", "file:a", "file://", "file:///%FF"}) CHECK(!url::pathOfFileUrl(bad, Style::Posix));

    const std::pair<const char*, const char*> windows[] = {
        {R"(C:\a b\c;d.flac)", "file:///C:/a%20b/c%3Bd.flac"}, {R"(C:\)", "file:///C:/"}, {R"(\\server\share\a#b)", "file://server/share/a%23b"},
        {"\\\\\xC3\xBC\\s", "file://%C3%BC/s"},
        {R"(\\server@SSL\DavWWWRoot\a@b.flac)", "file://server%40SSL/DavWWWRoot/a@b.flac"}, {R"(\\server@SSL@8443\d\a)", "file://server%40SSL%408443/d/a"},
        {R"(\\c\s)", "file://c/s"}};
    for (const auto& [p, u] : windows) {
        CHECK_EQ(url::fileUrl(p, Style::Windows), u);
        CHECK_EQ(url::pathOfFileUrl(u, Style::Windows), Text(p));
    }
    CHECK_EQ(url::fileUrl(R"(\\?\C:\a)", Style::Windows), "file:///C:/a");
    CHECK_EQ(url::fileUrl(R"(\\?\UNC\server\share)", Style::Windows), "file://server/share");
    CHECK_EQ(url::pathOfFileUrl("file://localhost/C:/a/", Style::Windows), Text(R"(C:\a)"));
    CHECK_EQ(url::pathOfFileUrl("file:////server/share", Style::Windows), Text(R"(\\server\share)"));
    for (const char* drive : {"file://C:/a/b", "file:///C:/a/b", "file:///C%3A/a/b", "file:///C:\\a\\b", "file://C:\\a\\b"})
        CHECK_EQ(url::pathOfFileUrl(drive, Style::Windows), Text(R"(C:\a\b)"));
    CHECK_EQ(url::pathOfFileUrl("file://C:/", Style::Windows), Text(R"(C:\)"));
    CHECK_EQ(url::pathOfFileUrl("file:///C:/a%5C..%5Cb%2Fc", Style::Windows), Text(R"(C:\a%5C..%5Cb%2Fc)"));
    CHECK_EQ(url::pathOfFileUrl("file:///a%5Cb", Style::Posix), Text("/a\\b"));
    for (const char* bad : {"file:///a/b", "file:///", "file:///C:a", "file:///C:%5Ca", "file://u@h/s", "file://h:80/s", "file://C:80/s",
                            "file://localhost:80/C:/a", "file://C%3A/a", "file://h%5Cs/a", "file://h%2Fs/a", "file://h%00/a", "file://[::1]/s",
                            "file://%3F/C:/x", "file://./pipe/x", "file://%2E/pipe/x", "file:////./pipe/x", "file:////%3F/C:/x",
                            "file://localhost//./pipe/x", "file://///./pipe/x"}) CHECK(!url::pathOfFileUrl(bad, Style::Windows));
}

TEST(addresses) {
    const auto ip = url::parseIp("010.0.0.1");
    CHECK(ip && !ip->v6 && ip->bytes[0] == 10 && ip->bytes[3] == 1);
    const auto mapped = url::parseIp("::ffff:1.2.3.4");
    CHECK(mapped && mapped->v6 && mapped->bytes[10] == 0xFF && mapped->bytes[15] == 4);
    CHECK(!url::parseIp(std::string_view("10.0.0.1\0evil", 13)));
    CHECK(!url::parseIp(std::string_view("::1\0", 4)));
    CHECK(!url::parseIp("::1%lo0"));                                       // inet_pton on the Mac takes a zone
}

TEST(messagesWithSignedAddresses) {
    CHECK_EQ(url::withoutSignatures("HTTP 403 Forbidden"), "HTTP 403 Forbidden");
    CHECK_EQ(url::withoutSignatures("https://cdn.example/a.mp4?token=x.y~z&e=1"), "https://cdn.example/a.mp4");
    CHECK_EQ(url::withoutSignatures("https://cdn.example/a.mp4?token=x: HTTP 403"), "https://cdn.example/a.mp4 HTTP 403");
    CHECK_EQ(url::withoutSignatures("\"https://cdn.example/a.mp4?t=1\" and <https://cdn.example/b.mp4?t=2>\nend"),
             "\"https://cdn.example/a.mp4\" and <https://cdn.example/b.mp4>\nend");
    CHECK_EQ(url::withoutSignatures("GET /a.mp4?token=x?y failed"), "GET /a.mp4 failed");
    CHECK_EQ(url::withoutSignatures("https://cdn.example/a.mp4?bare"), "https://cdn.example/a.mp4");
    CHECK_EQ(url::withoutSignatures("Is it there? No. ???? ?x=1"), "Is it there? No. ???? ?x=1");
    CHECK_EQ(url::withoutSignatures("a?"), "a?");
    CHECK_EQ(url::withoutSignatures(""), "");
}
