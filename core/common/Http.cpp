#include "common/Http.h"
#include "common/Text.h"
#include "common/Url.h"
#include <algorithm>
JL_BEGIN
namespace {
constexpr int kMaxRedirects = 20;

// RFC 9110: what a method and a header name may consist of.
bool isToken(std::string_view s) {
    return !s.empty() && std::ranges::all_of(s, [](char c) {
        return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || std::string_view("!#$%&'*+-.^_`|~").find(c) != std::string_view::npos;
    });
}
bool isHttp(const url::Parts& p) { return (text::equalsAsciiCase(p.scheme, "http") || text::equalsAsciiCase(p.scheme, "https")) && !p.host.empty(); }
int portOf(const url::Parts& p) { return p.port.value_or(text::equalsAsciiCase(p.scheme, "https") ? 443 : 80); }

// Whether what was meant for the first may be told to the second.
bool isSameServer(const url::Parts& a, const url::Parts& b) {
    if (!text::equalsAsciiCase(a.host, b.host)) return false;
    if (text::equalsAsciiCase(a.scheme, b.scheme)) return portOf(a) == portOf(b);
    return text::equalsAsciiCase(a.scheme, "http") && portOf(a) == 80 && portOf(b) == 443;
}
void drop(Headers& headers, std::initializer_list<std::string_view> names) {
    std::erase_if(headers, [&](const auto& h) { return std::ranges::any_of(names, [&](std::string_view n) { return text::equalsAsciiCase(h.first, n); }); });
}
// One line for each name. The systems would do it each in its own way, and for cookies wrongly.
Headers joined(const Headers& headers) {
    Headers out;
    for (const auto& [name, value] : headers) {
        const auto same = std::ranges::find_if(out, [&](const auto& h) { return text::equalsAsciiCase(h.first, name); });
        if (same == out.end()) { out.emplace_back(name, value); continue; }
        if (!same->second.empty() && !value.empty()) same->second += text::equalsAsciiCase(name, "Cookie") ? "; " : ", ";
        same->second += value;
    }
    return out;
}
}

std::string_view header(const Headers& h, std::string_view name) {
    for (const auto& [n, v] : h)
        if (text::equalsAsciiCase(n, name)) return v;
    return {};
}

std::string shownAddress(std::string_view url) {                  // of what is no address too, so nothing is parsed
    url = url.substr(0, url.find_first_of("?#"));
    const std::size_t scheme = url.find("://");
    if (scheme == std::string_view::npos) return std::string(url);
    const std::size_t host = scheme + 3, path = std::min(url.find_first_of("/\\", host), url.size());
    const std::size_t user = url.substr(0, path).rfind('@');
    return std::string(url.substr(0, host)) + std::string(url.substr(user != std::string_view::npos && user >= host ? user + 1 : host));
}
std::string_view failureReason(const Error& e) {
    const std::string_view m = e.message;
    const std::size_t scheme = m.find("://");
    if (scheme == std::string_view::npos || m.substr(0, scheme).find(' ') != std::string_view::npos) return m;
    const std::size_t end = m.find(": ", scheme);                 // an address has no space in it
    return end == std::string_view::npos ? std::string_view() : m.substr(end + 2);
}

Result<std::string> checkRequest(const HttpRequest& r) {
    const auto malformed = [](std::string what) { return Error{ErrorKind::Malformed, 0, std::move(what)}; };
    if (!isToken(r.method)) return malformed("not a method");
    for (const auto& [name, value] : r.headers) {
        if (!isToken(name)) return malformed("not a header name");
        if (value.find_first_of(std::string_view("\r\n\0", 3)) != std::string::npos || !text::isValidUtf8(value)) return malformed("not a header value: " + name);
    }
    std::optional<std::string> clean = url::cleanLikeNSURL(r.url);
    const auto parts = clean ? url::split(*clean) : std::nullopt;
    if (!parts || !isHttp(*parts)) return malformed("not an http address");
    return std::move(*clean);
}

RedirectChain::RedirectChain(const HttpRequest& first, std::string url) : first_(std::move(url)), headers_(joined(first.headers)), onRedirect_(first.onRedirect) {}

RedirectChain::Step RedirectChain::next(const std::string& url, bool dropsBody) {
    if (++steps_ > kMaxRedirects) return Step::TooMany;
    const auto from = url::split(first_), to = url::split(url);
    if (!from || !to || !isHttp(*to)) return Step::Refused;
    if (!isSameServer(*from, *to)) drop(headers_, {"Authorization", "Cookie", "Proxy-Authorization"});
    if (dropsBody) drop(headers_, {"Content-Type", "Content-Length", "Content-Encoding", "Transfer-Encoding"});
    if (!onRedirect_) return Step::Follow;
    Redirect r{url, headers_, true};
    onRedirect_(r);
    if (!r.follow || !std::ranges::all_of(r.headers, [](const auto& h) { return isToken(h.first) && h.second.find_first_of(std::string_view("\r\n\0", 3)) == std::string::npos; }))
        return Step::Refused;
    headers_ = joined(r.headers);
    return Step::Follow;
}

std::optional<std::string> redirectedMethod(int status, std::string_view method) {
    switch (status) {
        case 301: case 302: return std::string(method == "POST" ? "GET" : method);
        case 303: return "GET";
        case 307: case 308: return std::string(method);
        default: return std::nullopt;
    }
}
JL_END
