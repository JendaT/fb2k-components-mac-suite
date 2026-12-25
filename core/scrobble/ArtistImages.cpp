//
//  ArtistImages.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/ArtistImages.h"

#include "common/Text.h"
#include "common/Url.h"
#include "scrobble/DecodedText.h"
#include "scrobble/LastFmApi.h"

JL_COMPONENT_BEGIN(scrobble)

static constexpr const char* kPageUrl = "https://www.last.fm/music/";
static constexpr const char* kPageUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)";
static constexpr Millis kPageTimeout{10000};

// The searches below find what these patterns do, ignoring ASCII case, first match only. "[^>]*" is greedy, so of
// several attributes in one tag the last one that fits counts.
//   header-new-background-image[^>]*style="[^"]*background-image:\s*url\(([^)]+)\)
//   <meta[^>]+property="og:image"[^>]+content="([^"]+)"
//   <meta[^>]+content="([^"]+)"[^>]+property="og:image"
//   "(https://lastfm\.freetls\.fastly\.net/i/u/avatar[^"]+)"
//   "(https://lastfm\.freetls\.fastly\.net/i/u/ar0/[^"]+)"
namespace {

constexpr std::size_t kNone = std::string_view::npos;

class Page {
public:
    explicit Page(std::string_view html) : html_(html), lower_(text::lowerAscii(html)) {}

    using Found = std::optional<std::string_view>;

    Found header() const {
        return firstOf("header-new-background-image", [&](std::size_t at) -> Found {
            const std::size_t tagEnd = until('>', at);
            for (std::size_t s = last("style=\"", at, tagEnd); s != kNone; s = lastBefore("style=\"", at, s)) {
                const std::size_t value = s + 7, valueEnd = until('"', value);
                for (std::size_t b = last("background-image:", value, valueEnd); b != kNone; b = lastBefore("background-image:", value, b)) {
                    const std::size_t u = skipSpace(b + 17);
                    if (!is("url(", u)) continue;
                    if (const Found f = upTo(')', u + 4)) return f;
                }
            }
            return std::nullopt;
        });
    }
    Found metaImage() const {
        return firstOf("<meta", [&](std::size_t at) -> Found {
            const std::size_t tagEnd = until('>', at);
            for (std::size_t p = last(kProperty, at + 1, tagEnd); p != kNone; p = lastBefore(kProperty, at + 1, p)) {
                const std::size_t after = p + kProperty.size() + 1;
                for (std::size_t c = last(kContent, after, tagEnd); c != kNone; c = lastBefore(kContent, after, c))
                    if (const Found f = upTo('"', c + kContent.size())) return f;
            }
            return std::nullopt;
        });
    }
    Found metaImageTurned() const {
        return firstOf("<meta", [&](std::size_t at) -> Found {
            const std::size_t tagEnd = until('>', at);
            for (std::size_t c = last(kContent, at + 1, tagEnd); c != kNone; c = lastBefore(kContent, at + 1, c)) {
                const Found f = upTo('"', c + kContent.size());
                if (!f) continue;
                const std::size_t after = c + kContent.size() + f->size() + 1;
                if (last(kProperty, after + 1, until('>', after)) != kNone) return f;
            }
            return std::nullopt;
        });
    }
    /// A whole quoted address that starts like this and goes on
    Found quoted(std::string_view start) const {
        return firstOf("\"" + std::string(start), [&](std::size_t at) -> Found {
            const Found rest = upTo('"', at);
            if (!rest) return std::nullopt;
            return html_.substr(at - start.size(), start.size() + rest->size());
        });
    }

private:
    static constexpr std::string_view kProperty = "property=\"og:image\"", kContent = "content=\"";

    /// What `match` gives behind the first place of `start` where it gives something
    template <class Match> Found firstOf(const std::string& start, Match match) const {
        for (std::size_t at = lower_.find(start); at != kNone; at = lower_.find(start, at + 1))
            if (const Found f = match(at + start.size())) return f;
        return std::nullopt;
    }
    std::size_t until(char c, std::size_t from) const {
        const std::size_t at = from < lower_.size() ? lower_.find(c, from) : kNone;
        return at == kNone ? lower_.size() : at;
    }
    /// The last place of `s` that starts at `from` or later and ends by `end`
    std::size_t last(std::string_view s, std::size_t from, std::size_t end) const {
        if (end < from + s.size()) return kNone;
        const std::size_t at = std::string_view(lower_).substr(from, end - from).rfind(s);
        return at == kNone ? kNone : from + at;
    }
    std::size_t lastBefore(std::string_view s, std::size_t from, std::size_t place) const { return last(s, from, place + s.size() - 1); }
    bool is(std::string_view s, std::size_t at) const { return at <= lower_.size() && std::string_view(lower_).substr(at).starts_with(s); }
    /// What stands before the next `end`, if there is an end and something before it
    Found upTo(char end, std::size_t from) const {
        const std::size_t at = until(end, from);
        if (at >= html_.size() || at == from) return std::nullopt;
        return html_.substr(from, at - from);
    }
    std::size_t skipSpace(std::size_t at) const {
        while (at < html_.size()) {
            const std::string_view rest = html_.substr(at);
            const std::size_t n = spaceLength(rest);
            if (n == 0) break;
            at += n;
        }
        return at;
    }
    /// Bytes of a white space character: ASCII, U+0085, U+00A0, U+1680, U+2000-200A, 2028, 2029, 202F, 205F, 3000
    static std::size_t spaceLength(std::string_view s) {
        const auto byte = [&](std::size_t i) { return i < s.size() ? static_cast<unsigned char>(s[i]) : 0u; };
        if (byte(0) == ' ' || (byte(0) >= '\t' && byte(0) <= '\r')) return 1;
        if (byte(0) == 0xC2) return byte(1) == 0x85 || byte(1) == 0xA0 ? 2 : 0;
        if (byte(0) == 0xE1) return byte(1) == 0x9A && byte(2) == 0x80 ? 3 : 0;
        if (byte(0) == 0xE3) return byte(1) == 0x80 && byte(2) == 0x80 ? 3 : 0;
        if (byte(0) != 0xE2) return 0;
        if (byte(1) == 0x80) return (byte(2) >= 0x80 && byte(2) <= 0x8A) || byte(2) == 0xA8 || byte(2) == 0xA9 || byte(2) == 0xAF ? 3 : 0;
        return byte(1) == 0x81 && byte(2) == 0x9F ? 3 : 0;
    }

    std::string_view html_;
    std::string lower_;
};

} // namespace

std::optional<std::string> artistImageIn(std::string_view html) {
    const Page page(html);
    const auto address = [](Page::Found found) -> std::optional<std::string> {
        if (!found) return std::nullopt;
        std::string a = text::replaceAll(text::trim(*found), "\\/", "/");
        // The grey star that stands for no picture
        if (a.find("2a96cbd8b46e442fc41c2b86b821562f") != std::string::npos) return std::nullopt;
        a = text::replaceAll(a, "avatar170s", "avatar300s");
        if (!a.empty() && !url::splitLikeNSURL(a)) return std::nullopt;
        return a;
    };
    if (auto a = address(page.header())) return a;
    if (auto a = address(page.metaImage())) return a;
    if (auto a = address(page.metaImageTurned())) return a;
    if (auto a = address(page.quoted("https://lastfm.freetls.fastly.net/i/u/avatar"))) return a;
    return address(page.quoted("https://lastfm.freetls.fastly.net/i/u/ar0/"));
}

ArtistImages::ArtistImages(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor)
    : http_(std::move(http)), executor_(std::move(executor)) {}

void ArtistImages::find(const std::string& artist, ApiDone<Image> done) {
    if (artist.empty()) {
        done({});
        return;
    }
    const std::string key = text::lower(artist);
    if (const Image* known = found_.get(key)) {
        const ApiReply<Image> reply{*known, {}};    // `done` may ask for another one
        done(reply);
        return;
    }

    HttpRequest request;
    request.url = kPageUrl + url::encode(artist, url::Allowed::Path);
    request.headers.emplace_back("User-Agent", kPageUserAgent);
    request.idleTimeout = kPageTimeout;
    request.totalTimeout = Millis(60000);
    auto deliver = life_.guard([this, key, done = std::move(done)](const ApiReply<Image>& reply) {
        // A failure may be over next time
        if (!reply.error) found_.put(key, reply.value);
        done(reply);
    });
    http_->send(std::move(request), {}, [executor = executor_, deliver = std::move(deliver)](Result<HttpResponse> result) mutable {
        ApiReply<Image> reply;
        if (!result) {
            reply.error = networkError(result.error());
        } else {
            const Bytes& body = result.value().body;
            const auto html = decodedText({reinterpret_cast<const char*>(body.data()), body.size()});
            if (html) reply.value = artistImageIn(*html);
        }
        executor->postMain([deliver = std::move(deliver), reply = std::move(reply)]() mutable { deliver(reply); });
    });
}

JL_COMPONENT_END
