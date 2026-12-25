#pragma once
#include "common/tests/Fakes.h"
#include <map>
// The services by name: "lastfm", "id", "links", "release" and "album" at MusicBrainz, "wikidata", "wikipedia", "commons", "fanarttv", "audiodb", "deezer".
struct FakeServices {
    std::map<std::string, jl::Result<jl::HttpResponse>> replies;   // without one: 404
    int answered = 0;                                              // requests that weren't cancelled before their answer
    std::shared_ptr<jl::FakeHttp> http = std::make_shared<jl::FakeHttp>([this](const jl::HttpRequest& r) {
        ++answered;
        const auto found = replies.find(nameOf(r));
        return found == replies.end() ? jl::Result<jl::HttpResponse>(jl::HttpResponse{.status = 404}) : found->second;
    });

    void says(const std::string& name, std::string_view body, int status = 200) { replies.insert_or_assign(name, jl::FakeHttp::text(status, body)); }
    void fails(const std::string& name) { replies.insert_or_assign(name, jl::Error{jl::ErrorKind::Unreachable, 0, "no luck"}); }
    // What was asked so far, in order.
    std::string asked() const {
        std::string out;
        for (const auto& r : http->requests()) out += (out.empty() ? "" : " ") + nameOf(r);
        return out;
    }
    static std::string nameOf(const jl::HttpRequest& r) {
        const std::pair<const char*, const char*> names[] = {{"audioscrobbler", "lastfm"}, {"url-rels", "links"}, {"ws/2/release/", "release"}, {"ws/2/release?", "album"}, {"musicbrainz", "id"}, {"wikidata.org", "wikidata"}, {"commons.wikimedia", "commons"},
                                                             {"wikipedia", "wikipedia"}, {"fanart.tv", "fanarttv"}, {"theaudiodb", "audiodb"}, {"deezer", "deezer"}};
        for (const auto& [part, name] : names) if (r.url.find(part) != r.url.npos) return name;
        return r.url;
    }
};
