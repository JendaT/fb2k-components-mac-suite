#include "common/tests/Check.h"
#include "remote/PlayerApi.h"
#include "remote/tests/FakePlayer.h"
#include <fstream>
#include <iterator>
#include <map>

using namespace jl::remote;
using jl::Json;

namespace {

Json fixture(const char* name) {
    std::ifstream file(std::string(JL_FIXTURES) + "/" + name, std::ios::binary);
    const std::string text((std::istreambuf_iterator<char>(file)), {});
    auto parsed = jl::parseJson(text);
    CHECK(parsed);
    return parsed ? parsed.value() : Json::array();
}

const std::map<std::string, Route> kNames = {
    {"state", Route::State}, {"play_pause", Route::PlayPause}, {"play", Route::Play}, {"pause", Route::Pause},
    {"stop", Route::Stop}, {"next", Route::Next}, {"previous", Route::Previous}, {"volume", Route::Volume},
    {"mute", Route::Mute}, {"seek", Route::Seek}, {"playlists", Route::Playlists},
    {"playlist_items", Route::PlaylistItems}, {"play_item", Route::PlayItem},
};

Json strings(const std::vector<std::string>& from) {
    Json out = Json::array();
    for (const std::string& s : from) out.push(Json::string(s));
    return out;
}

Response ask(FakePlayer& player, Route route, const std::string& query = {}) {
    Request request;
    request.query = query;
    return execute(route, request, player);
}

} // namespace

// Replies and player calls recorded from the Objective-C++ code that this replaced.
TEST(recordedReplies) {
    const Json scenes = fixture("replies.json");
    std::size_t requests = 0;
    for (const Json& scene : *scenes.asArray()) {
        for (const Json& recorded : *scene.find("requests")->asArray()) {
            ++requests;
            FakePlayer player(*scene.find("player"));
            const Response r = ask(player, kNames.at(recorded.stringOr("route")), recorded.stringOr("query"));

            const std::string what = scene.stringOr("name") + ": " + recorded.stringOr("route") + "?" + recorded.stringOr("query") + " ";
            const Json& body = *recorded.find("body");
            std::vector<std::string> headers;
            for (const auto& [name, value] : r.headers) headers.push_back(name + ": " + value);

            CHECK_EQ(what + std::to_string(r.status), what + std::to_string(recorded.intOr("status", 0)));
            CHECK_EQ(what + r.contentType, what + recorded.stringOr("type"));
            CHECK_EQ(what + writeJson(strings(headers)), what + writeJson(*recorded.find("headers")));
            CHECK_EQ(what + writeJson(strings(player.calls)), what + writeJson(*recorded.find("calls")));
            if (body.asString()) {
                CHECK_EQ(what + r.body, what + *body.asString());
            } else {
                const auto parsed = jl::parseJson(r.body);
                CHECK(parsed && parsed.value() == body);
                if (!parsed || !(parsed.value() == body)) CHECK_EQ(what + r.body, what + writeJson(body));
            }
        }
    }
    CHECK_EQ(requests, 74);
}

TEST(numbersAreShort) {
    FakePlayer player(Json::object());
    const auto volume = [&player](double db) {
        player.setVolume(db);
        const std::string body = ask(player, Route::State).body;
        const std::size_t from = body.find("\"volumeDb\":") + 11;
        return body.substr(from, body.find(',', from) - from);
    };
    CHECK_EQ(volume(-0.92), "-0.92");
    CHECK_EQ(volume(-12.5), "-12.5");
    CHECK_EQ(volume(-100), "-100");
    CHECK_EQ(volume(-0.125), "-0.12");     // A tie goes to the even digit
    CHECK_EQ(volume(-0.375), "-0.38");
    CHECK_EQ(volume(-0.001), "0");
}

TEST(aTrackBehindTheRowIsNeeded) {
    // The key of nothing would be the hash of an empty path.
    FakePlayer player(jl::parseJson(R"({"playlists": [{"items": [{"title": "gone"}]}]})").value());
    const Response r = ask(player, Route::PlayItem, "playlist=0&item=0&key=" + formatItemKey(itemKey("", 0)));
    CHECK_EQ(r.status, 409);
    CHECK(player.calls.empty());
}

TEST(replyTexts) {
    CHECK_EQ(replyText("Druh\xC3\xA1"), "Druh\xC3\xA1");
    CHECK_EQ(replyText("\xEF\xBB\xBF" "abc"), "abc");
    CHECK_EQ(replyText("a\xEF\xBB\xBF" "b"), "a\xEF\xBB\xBF" "b");
    CHECK_EQ(replyText("\xA9 2020"), "\xEF\xBF\xBD 2020");
    CHECK_EQ(replyText("\xC3\xA9 \xA9"), "\xC3\xA9 \xEF\xBF\xBD");   // 0xA9 inside a character stays
    CHECK_EQ(replyText("x\xA8"), "");
    CHECK_EQ(replyText("\xED\xA0\x80"), "");
    CHECK_EQ(replyText("\xC3"), "");
    CHECK_EQ(replyText(""), "");
}

TEST(errorTexts) {
    const Response r = errorResponse(503);
    CHECK_EQ(r.status, 503);
    CHECK_EQ(r.body, "Service Unavailable");
    CHECK_EQ(r.contentType, "text/plain; charset=utf-8");
    CHECK(r.headers.empty());
    CHECK_EQ(textResponse(409, "playlist changed").body, "playlist changed");
}
